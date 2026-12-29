-- 用户层
-- 约定, 1. 按下空格进入的命令模式为跳转模式;
-- 2. 包裹在{}中的内容有特殊含义或特定称谓,即代替中文中""的作用, 如{空格}代表一个空格字符,
-- 3. 对于按下空格后待输入的两个参数按顺序记为{参数1}{参数2}



-- ~/.config/nvim/lua/space_jump.lua
-- ␣(空格)：空格跳转 —— 从 small_alter.lua 独立出来的模块
-- 注册映射：␣ / b / [N]<CR> / G / gg / L / H / J / K / n / N；/ 搜索高亮（extmark）；CmdlineChanged 实时预览 autocmd

-- ===== ␣(空格)：空格跳转 =====
--   ␣   ：空格跳转；直接输入 1-2 个非空白字符（不包 '）
--         · 1 或 2 个字符：实时跳到页内离光标最近的匹配字段（不压 jumplist）
--         · 一行仅有 <=2 个非空白字符时不参与任何匹配（首参数 '.' 及单参空格的标签匹配除外）
--         · ';' 通配所有特殊非空白字符（! @ # $ % ^ & * ( ) - _ = + { } [ ] ; : ' " , . / ? \ < >）
--         · 空格和其他字符的跳转逻辑一致：空格按字面空格参与匹配（如 `{空格}{f}` 匹配“空格+f”，跳到空格处；`{;}{空格}` = 通配符+空格）
--         · 只有一个参数且为空格：匹配「空格 + 1~2 个非空白字符 + 空格」中的这些字符；匹配字段高亮并盖跳转标签（最近匹配不盖标签，光标已在此）；这些字段不参与其它任何参数形式的匹配
--         · `;;` 匹配连续 >=2 个 DOT_CHARS 整体
--         · 第一参数为 '.'：立即在页内每行行末（行尾空白之前）盖跳转标签（无空白字符的行不贴；标签先去 ';' 的单字符，用完后追加 ';'+这些单字符，如 ;a ;b ... ;1 ;! ...）；其后追加任何参数均忽略
--         · 收尾（进入标签阶段）条件：恰好 2 个字符，或只有一个参数且为空格 ——
--           页内匹配字段以 Search 高亮，在除最近匹配（光标所在）外的每个匹配字段后的
--           一个字符上用标签覆盖（a-z → A-Z → 0-9 → 标点，不含 ] 和 }；粉色底黑字）；
--           按标签跳到对应字段，按非标签键取消并回到原位（<CR> 确认最近匹配），Esc/C-c 取消
--         · 1 个字符且无空格：不显示标签和高亮，按 <CR> 确认（无自动确认）
--   回车（<CR>）= 确认并收尾；空格不再作确认键（只作匹配字符/单参空格特殊匹配）
--   输入走 vim.fn.input()；实时高亮/跳转挂 CmdlineChanged
--   输入框收尾：<Esc>/<C-c> 一步退到普通模式（放弃选区）
--   ␣ / [N]<CR> / G / gg 跳完把起点压入跳转栈（n/N 可往返）
--   b   ：可视行模式 + 空格跳转（先 V 选中当前行，再走 ␣ 流程；跳完选区仍保留）
--   L/H   ：字段前后跳转（当前页内，跨行，页首尾回绕遵循 wrapscan）；J/K：纵向字段跳转（当前页内，可回绕）
local map = vim.keymap.set
local META = '[%.%*%[%]\\%^%$~/]'

-- ␣ 输入框里 ';' 的通配字符：所有特殊非空白字符（空格按字面字符处理）
local DOT_CHARS = {
  '!', '@', '#', '$', '%', '^', '&', '*', '(', ')', '-', '_', '=',
  '+', '{', '}', '[', ']', ';', ':', "'", '"', ',', '.', '/', '?',
  '\\', '<', '>', '`', '~', '|'
}
local DOT_WILDCARD = (function()
  local out = {}
  for _, c in ipairs(DOT_CHARS) do
    if c == ']' or c == '\\' or c == '^' or c == '-' or c == '[' then
      out[#out + 1] = '\\' .. c
    else
      out[#out + 1] = c
    end
  end
  return '[' .. table.concat(out) .. ']'
end)()
local DOT_RUN = DOT_WILDCARD .. '\\{2,}'   -- 连续 >=2 个 DOT_CHARS 视作一个整体
-- 只有一个参数且为空格时：匹配「空格 + 1~2 个非空白字符 + 空格」中的这些字符
-- 这些字段只归该模式；其它参数形式在 matchstrpos_line() 中会被过滤掉
local SPACE_CH_PAT = ' \\zs\\S\\S\\?\\ze '

-- 匹配过滤：
--   · 一行仅有 <=2 个非空白字符时不参与任何匹配；
--   （首参数 '.' 的行末标签例外，直接走 draw_line_labels；
--     只有一个参数且为空格的特殊匹配 SPACE_CH_PAT 同样例外）
--   · SPACE_CH_PAT 匹配到的字段（被空格包住的 1~2 个非空白字符，如「 ab 」中的 ab）
--     只允许“参数1为空格”的特殊模式匹配；其它任何参数（普通模式、快跳、H/J/K/L 续跳等）
--     命中这些字段时一律跳过。
local function line_has_enough_nonws(text)
  local stripped = text:gsub('%s', '')
  if #stripped <= 2 then return false end
  if stripped:find('[\128-\255]') then
    return vim.fn.strchars(stripped) > 2
  end
  return true
end

-- text 中所有被空格包住的 1~2 个非空白字段的字节区间 { {s, e}, ... }
local function space_field_ranges(text)
  if not text:find(' ', 1, true) then return {} end
  local out, from = {}, 0
  while from <= #text do
    local m = vim.fn.matchstrpos(text, SPACE_CH_PAT, from)
    if m[2] < 0 then break end
    out[#out + 1] = { m[2], m[3] }
    from = math.max(m[3], m[2] + 1)
  end
  return out
end

local function overlaps_space_field(s, e, ranges)
  for _, r in ipairs(ranges) do
    if s < r[2] and r[1] < e then return true end
  end
  return false
end

local function matchstrpos_line(text, pat, from)
  if pat == SPACE_CH_PAT then
    return vim.fn.matchstrpos(text, pat, from or 0)
  end
  if not line_has_enough_nonws(text) then
    return { '', -1, -1 }
  end
  local pos = from or 0
  local reserved
  while pos <= #text do
    local m = vim.fn.matchstrpos(text, pat, pos)
    if m[2] < 0 then return m end
    if m[3] <= m[2] then return m end     -- 零宽匹配：原样返回
    if not reserved then reserved = space_field_ranges(text) end
    if not overlaps_space_field(m[2], m[3], reserved) then
      return m
    end
    pos = math.max(m[3], m[2] + 1)
  end
  return { '', -1, -1 }
end

local M = {}   -- 对外暴露的调试接口（require 时返回）

-- ===== 全局配置（外部可覆盖；在 options.lua / init.lua 里设置）=====
_G.SPACE_JUMP_HL_MS = 150
_G.SPACE_JUMP_HL_MS = tonumber(_G.SPACE_JUMP_HL_MS) or 150

-- 字面量文本 → Vim 正则（元字符转义；\X → 字面 X）
-- 智能大小写（smartcase）：pattern 里没有大写字母 → 前缀 \c（忽略大小写）；
-- 含大写字母 → 前缀 \C（严格）。必须显式写进正则，因为 matchstrpos()/matchadd()
-- 只认 'ignorecase'、不认 'smartcase'（实测 ic+scs 下 matchstrpos('foo','Foo')
-- 仍命中，于是 'Foo' 会误匹配小写文本）。
-- 注：%u 只认 ASCII，非 ASCII 大写按「无大写」处理（即忽略大小写）。
local function to_vimpat(s)
  local out, i = {}, 1
  while i <= #s do
    local c = s:sub(i, i)
    if c == '\\' and i < #s then
      local n = s:sub(i + 1, i + 1)
      out[#out + 1] = n:find(META) and ('\\' .. n) or n
      i = i + 2
    else
      out[#out + 1] = c:find(META) and ('\\' .. c) or c
      i = i + 1
    end
  end
  local pat = table.concat(out)
  if pat == '' then return pat end
  return (s:find('%u') and '\\C' or '\\c') .. pat
end

-- 与 to_vimpat 相同，但未转义的 ';' 通配 DOT_WILDCARD（所有特殊非空白字符；'.' 按字面量转义）
local function to_vimpat_dot(s)
  local out, i = {}, 1
  while i <= #s do
    local c = s:sub(i, i)
    if c == '\\' and i < #s then
      local n = s:sub(i + 1, i + 1)
      out[#out + 1] = n:find(META) and ('\\' .. n) or n
      i = i + 2
    elseif c == ';' then
      out[#out + 1] = DOT_WILDCARD
      i = i + 1
    else
      out[#out + 1] = c:find(META) and ('\\' .. c) or c
      i = i + 1
    end
  end
  local pat = table.concat(out)
  if pat == '' then return pat end
  return (s:find('%u') and '\\C' or '\\c') .. pat
end


-- text 行内，col 所在匹配的字节区间 [s, e)（不在任何匹配上返回 nil）
local function match_in_text(text, pat, col)
  local from = 0
  while from <= #text do
    local m = matchstrpos_line(text, pat, from)
    if m[2] < 0 then return nil end
    if col >= m[2] and col < m[3] then return m[2], m[3] end
    if m[2] > col then return nil end
    from = math.max(m[3], m[2] + 1)
  end
end

-- 光标所在匹配的字节区间 [s, e)
local function match_at_cursor(pat)
  return match_in_text(vim.api.nvim_get_current_line(), pat,
    vim.api.nvim_win_get_cursor(0)[2])
end

-- 页内离参照点 ref 最近的匹配：{行, 列0基} 或 nil
-- top/bot 缺省用实时可见行（w0..w$）；空格跳转会传入「按 ␣ 时」的固定页范围，
-- 保证只在那一页里匹配（不受预览跳转引起的滚动影响）。
-- ref 落在某匹配里时优先跳到别的匹配；本页只有这一个才停在它上面
local function nearest_in_page(pat, ref, top, bot)
  ref = ref or vim.api.nvim_win_get_cursor(0)
  top = top or vim.fn.line('w0')
  bot = bot or vim.fn.line('w$')
  local best, best_d, ref_hit
  for r = top, bot do
    local line = vim.api.nvim_buf_get_lines(0, r - 1, r, false)[1] or ''
    local from = 0
    while from <= #line do
      local ok, m = pcall(matchstrpos_line, line, pat, from)
      if not ok or m[2] < 0 then break end
      local inside = (r == ref[1] and ref[2] >= m[2] and ref[2] < m[3])
      if inside then
        ref_hit = { r, m[2] }
      else
        local d = math.abs(r - ref[1]) * 1000000 + math.abs(m[2] - ref[2])
        if not best_d or d < best_d then best, best_d = { r, m[2] }, d end
      end
      from = math.max(m[3], m[2] + 1)
    end
  end
  return best or ref_hit
end

-- 字段高亮：对齐搜索模式风，Search 高亮组，默认 100ms（_G.SPACE_JUMP_HL_MS）后自动清除
local hl_ns = vim.api.nvim_create_namespace('JumpLineHL')
local hl_gen = 0
local hl_active = false
local sync_till_maps   -- 定义于 t/T 区域：高亮模式安装 nowait t/T，退出时移除
local sync_replace_hl  -- 定义于 t/T 区域：替换内容高亮随高亮模式显隐
local function hl_flash(buf, ranges)   -- ranges: {行(1基), 起始列, 结束列}[]
  if not ranges or #ranges == 0 then return end
  hl_gen = hl_gen + 1
  local gen = hl_gen
  hl_active = true
  if sync_till_maps then sync_till_maps() end
  if sync_replace_hl then sync_replace_hl() end
  vim.api.nvim_buf_clear_namespace(buf, hl_ns, 0, -1)
  for _, r in ipairs(ranges) do
    vim.api.nvim_buf_add_highlight(buf, hl_ns, 'Search', r[1] - 1, r[2], r[3])
  end
  vim.defer_fn(function()
    if gen == hl_gen then          -- 旧一次的延迟清除不误清新一次的高亮
      pcall(vim.api.nvim_buf_clear_namespace, buf, hl_ns, 0, -1)
      hl_active = false
      if sync_till_maps then sync_till_maps() end
      if sync_replace_hl then sync_replace_hl() end
    end
  end, tonumber(_G.SPACE_JUMP_HL_MS) or 100)
end

-- H/L：只高亮当前行的字段
local function hl_line_matches(line, ranges)   -- ranges: {s, e}[]
  local buf = vim.api.nvim_get_current_buf()
  local out = {}
  for _, r in ipairs(ranges) do
    out[#out + 1] = { line, r[1], r[2] }
  end
  hl_flash(buf, out)
end

-- J/K：高亮当前页（w0..w$）的全部字段
local function hl_page_matches(pat)
  local buf = vim.api.nvim_get_current_buf()
  local out = {}
  for r = vim.fn.line('w0'), vim.fn.line('w$') do
    local text = vim.api.nvim_buf_get_lines(0, r - 1, r, false)[1] or ''
    local from = 0
    while from <= #text do
      local ok, m = pcall(matchstrpos_line, text, pat, from)
      if not ok or m[2] < 0 then break end
      out[#out + 1] = { r, m[2], m[3] }
      from = math.max(m[3], m[2] + 1)
    end
  end
  hl_flash(buf, out)
end

-- 收集 text 里 pat 的全部匹配区间 {起始列, 结束列}（0 基字节，右开）
-- 行内 L/H（search_next_line）与快跳（quick_jump）共用
local function scan_line(text, pat)
  local out, from = {}, 0
  while from <= #text do
    local ok, m = pcall(matchstrpos_line, text, pat, from)
    if not ok or m[2] < 0 then break end
    out[#out + 1] = { m[2], m[3] }
    from = math.max(m[3], m[2] + 1)
  end
  return out
end

-- 单行文本 text 内：从 col 出发沿 dir 找下一个匹配的起始列（0 基）。
-- 回绕遵循 wrapscan；无匹配返回 nil。H/L 与命令框里的 h/l 共用。
local function next_col_in_line(text, pat, col, dir)
  local ranges = scan_line(text, pat)            -- [start, end) 字节区间
  local cols = {}
  for i, r in ipairs(ranges) do cols[i] = r[1] end
  if #cols == 0 then return nil end

  local s, e = match_in_text(text, pat, col)
  local anchor
  if s then
    anchor = (dir > 0) and e or (s - 1)
  else
    anchor = (dir > 0) and (col + 1) or (col - 1)
  end

  local target
  if dir > 0 then
    for _, c in ipairs(cols) do
      if c >= anchor then target = c break end
    end
    if not target and vim.o.wrapscan then target = cols[1] end
  else
    for i = #cols, 1, -1 do
      if cols[i] <= anchor then target = cols[i] break end
    end
    if not target and vim.o.wrapscan then target = cols[#cols] end
  end
  return target
end

-- H / L：当前行内字段顺序移动（行内左右，只在当前行回绕；遵循 wrapscan）
local function search_next_line(dir, pat)
  local cur = vim.api.nvim_win_get_cursor(0)
  local row, col = cur[1], cur[2]

  local text = vim.api.nvim_get_current_line()
  local cols = {}
  for i, r in ipairs(scan_line(text, pat)) do cols[i] = r[1] end
  local s, e = match_in_text(text, pat, col)
  local anchor
  if s then
    anchor = (dir > 0) and e or (s - 1)
  else
    anchor = (dir > 0) and (col + 1) or (col - 1)
  end

  local target
  if dir > 0 then
    for _, c in ipairs(cols) do
      if c >= anchor then target = c; break end
    end
  else
    for i = #cols, 1, -1 do
      if cols[i] <= anchor then target = cols[i]; break end
    end
  end
  -- 行内回绕（遵循 wrapscan）
  if not target and vim.o.wrapscan and #cols > 0 then
    target = (dir > 0) and cols[1] or cols[#cols]
  end
  if target then
    vim.api.nvim_win_set_cursor(0, { row, target })
    hl_line_matches(row, scan_line(text, pat))
    return true
  end
  return false
end

-- ── 实时预览 ────────────────────────────────────────────────
local last_pat = nil
local S = nil

-- 新搜索高亮（/ 触发的 extmark 高亮方式）状态，供 hl_enabled() 判定高亮模式
local search_hl_active = false
local search_hl_pat = nil
local search_hl_q = nil          -- 当前搜索查询（包裹查询时记录 kind/ch，供 t/T 按范围替换）
local handle_wrapper_till       -- 前向声明：包裹范围高亮模式下的 t/T 替换（定义在搜索高亮区）

-- ── 跳转历史栈（n / N 往返）──────────────────────────────────
-- 每个 tabpage 共享一份历史栈：同一 tab 内的多个窗口之间 n/N 可以往返
-- （记录含起点窗口 id；跳回时先切回该窗口）。新 tab 首次访问为空。
-- 只记录「跳转起点」，不记录落点；每条记录为 {buffer, 行(1 基), 列(0 基), win=窗口id, mark=extmark id}。
-- 位置用 extmark 锚定在原文上：跳转后若文本增删（如在跳转落点处追加字符），
-- 起点会随原文一起移动，n/N 回到的是原来的相对位置而不是旧的绝对行列。
--   back：更早方向（N 取栈顶）    fwd：更新方向（n 取栈顶）
-- 每次跳转把起点压入 back 并清空 fwd；N 从 back 弹到 fwd，n 从 fwd 弹回 back。
-- 边界（栈空 / 走到底）一律空操作，不触发原生 n/N。
local JMAX = 200
local stacks = {}       -- tabpage -> { back = {...}, fwd = {...}, log = {...} }
local pending_visual = {}   -- winid -> { pos = {buf,row,col,win,mark}, src = ... }

-- 位置锚点命名空间：栈里的位置都用 extmark 记录，文本编辑时自动跟着移动
local pos_ns = vim.api.nvim_create_namespace('SpaceJumpPos')

-- 把 {buf,row,col} 变成带 extmark 的位置；right_gravity 让「在光标处插入」
-- （如 i 插入到当前字符前）时标记仍留在原字符上
local function make_pos(buf, row, col, win)
  local pos = { buf, row, col, win = win or vim.api.nvim_get_current_win() }
  if vim.api.nvim_buf_is_valid(buf) then
    local ok, id = pcall(vim.api.nvim_buf_set_extmark, buf, pos_ns, row - 1, col, {
      right_gravity = true,
      strict = false,
    })
    if ok then pos.mark = id end
  end
  return pos
end

-- 外部传入/新建的裸位置补上 extmark；已经是带 mark 的位置则原样返回
local function ensure_pos(p)
  if p.mark then
    if not p.win then p.win = vim.api.nvim_get_current_win() end
    return p
  end
  return make_pos(p[1], p[2], p[3], p.win)
end

-- 丢弃位置的 extmark（条目弹出/清空时调用，避免残留）
local function drop_pos(p)
  if p and p.mark then
    pcall(vim.api.nvim_buf_del_extmark, p[1], pos_ns, p.mark)
    p.mark = nil
  end
end

-- 取位置的当前实际 {buf,row,col}：extmark 有效时用它的最新位置（随文本编辑更新），
-- 否则回退到记录时的绝对行列（如缓冲区已被删除）
local function resolve_pos(p)
  if p.mark and vim.api.nvim_buf_is_valid(p[1]) then
    local ok, m = pcall(vim.api.nvim_buf_get_extmark_by_id, p[1], pos_ns, p.mark, {})
    if ok and m and m[1] then
      return { p[1], m[1] + 1, m[2] }
    end
  end
  return { p[1], p[2], p[3] }
end

-- 丢弃一整个位置列表（清空 fwd/关窗口时清理 extmark）
local function drop_all(list)
  for _, p in ipairs(list) do drop_pos(p) end
end

-- 取当前 tab 的栈（同 tab 的所有窗口共享）；首次访问该 tab 时创建空栈
local function get_stack()
  local tab = vim.api.nvim_get_current_tabpage()
  local st = stacks[tab]
  if not st then
    st = { back = {}, fwd = {}, log = {} }
    stacks[tab] = st
  end
  return st
end

local stack_group = vim.api.nvim_create_augroup('SpaceJumpStackIsolation', { clear = true })

-- 窗口关闭时只清理挂起的 visual 起点（窗口历史仍保留在 tab 共享栈里）
vim.api.nvim_create_autocmd('WinClosed', {
  group = stack_group,
  callback = function(args)
    local win = tonumber(args.match)
    if win then
      local p = pending_visual[win]
      if p then drop_pos(p.pos) end
      pending_visual[win] = nil
    end
  end,
  desc = 'space_jump: 关闭窗口时清理挂起的 visual 起点',
})

-- tab 关闭时丢弃它的共享栈，避免 tabpage handle 失效后泄漏
vim.api.nvim_create_autocmd('TabClosed', {
  group = stack_group,
  callback = function()
    for tab, st in pairs(stacks) do
      if not vim.api.nvim_tabpage_is_valid(tab) then
        drop_all(st.back)
        drop_all(st.fwd)
        stacks[tab] = nil
      end
    end
  end,
  desc = 'space_jump: 关闭 tab 时清理该 tab 的跳转栈',
})

local function cur_pos()
  local win = vim.api.nvim_get_current_win()
  local c = vim.api.nvim_win_get_cursor(0)
  return { vim.api.nvim_get_current_buf(), c[1], c[2], win = win }
end

-- 比较两个位置：按解析后的当前位置比较（extmark 会随文本编辑变化；不同窗口视为不同位置）
local function same_pos(a, b)
  if not a or not b then return false end
  if (a.win or 0) ~= (b.win or 0) then return false end
  local ra, rb = resolve_pos(a), resolve_pos(b)
  return ra[1] == rb[1] and ra[2] == rb[2] and ra[3] == rb[3]
end

-- 记录最近压栈事件（当前窗口）：{ {src=操作名, pos=位置}, ... }
local function log_push(src, pos)
  local log = get_stack().log
  log[#log + 1] = { src = src, pos = pos }
  if #log > 50 then table.remove(log, 1) end
end

-- 压入当前窗口的回退栈（与栈顶相同则不重复）；返回是否真的入栈
local function push_back(pos, src)
  pos = ensure_pos(pos)
  local back = get_stack().back
  if #back > 0 and same_pos(back[#back], pos) then
    drop_pos(pos)
    return false
  end
  back[#back + 1] = pos
  if #back > JMAX then drop_pos(table.remove(back, 1)) end
  if src then log_push(src, pos) end
  return true
end

-- 清空前进分支（丢弃条目的 extmark）
local function clear_fwd(st)
  drop_all(st.fwd)
  st.fwd = {}
end

-- 一次跳转：把起点压入 back，落点不入栈；新跳转丢弃前进分支。
-- 起点与当前光标相同（本次没有真正移动）时不压栈。
local function record_jump(origin, src)
  if not origin then return end
  if not origin.win then origin.win = vim.api.nvim_get_current_win() end
  if same_pos(origin, cur_pos()) then return end
  push_back(origin, src)
  clear_fwd(get_stack())
end

-- 进入 visual 模式时先挂起起点：只有真正离开起点（光标 != 起点）时才压入 back。
-- 这样 b→V 后选中对象再 Esc（Esc 会回到进入 visual 时的位置）不会留下
-- 「起点 == 落点」的脏记录，避免之后移动后按 N 误跳回起点。
local function flush_visual_entry(win)
  win = win or vim.api.nvim_get_current_win()
  local p = pending_visual[win]
  if not p then return end
  pending_visual[win] = nil
  if same_pos(p.pos, cur_pos()) then
    drop_pos(p.pos)
    return
  end
  if push_back(p.pos, p.src) then
    clear_fwd(get_stack())
  end
end

-- 供 Esc 等「回到起点」的收尾逻辑调用：直接丢弃挂起的 visual 起点，不压栈
function M.discard_visual_entry(win)
  win = win or vim.api.nvim_get_current_win()
  local p = pending_visual[win]
  if p then drop_pos(p.pos) end
  pending_visual[win] = nil
end

-- 原生动作（G / gg）也记栈：执行前取起点，执行后再交给 record_jump 压入 back
-- （没真正移动时由 record_jump 判定：不压栈，也不清 fwd）。
-- keys 原样交还原生语义（带 v:count 则拼回计数前缀），落点与原生完全一致；
-- 'n' 不复映射（避免再次命中 G / g 映射），'x' 立即执行，执行完才能读到落点。
local function native_jump(keys, src)
  local origin = cur_pos()
  local cnt    = vim.v.count
  local seq    = (cnt > 0 and tostring(cnt) or '') .. keys
  vim.api.nvim_feedkeys(seq, 'nx', false)
  record_jump(origin, src or keys)
end

-- 跳到某位置（可跨 buffer / 跨窗口；窗口已关闭则退回当前窗口；条目失效返回 false）
local function goto_hist(pos)
  local p = resolve_pos(pos)                       -- 取 extmark 的当前实际位置
  local buf, row0, col0 = p[1], p[2], p[3]
  if not vim.api.nvim_buf_is_valid(buf) then return false end

  -- 先切回记录时的窗口（win_gotoid 可跨 tab）；窗口已关闭则保持当前窗口
  local win = pos.win
  if win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_get_current_win() ~= win then
    pcall(vim.fn.win_gotoid, win)
  end

  if vim.api.nvim_get_current_buf() ~= buf then
    if not pcall(vim.api.nvim_win_set_buf, 0, buf) then return false end
  end
  local row = math.max(1, math.min(row0, vim.api.nvim_buf_line_count(buf)))
  local text = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
  local col = math.max(0, math.min(col0, #text > 0 and #text - 1 or 0))
  pcall(vim.api.nvim_win_set_cursor, 0, { row, col })
  return true
end

-- dir = -1 更早(N) / +1 更新(n)；该方向没有可用记录时什么也不做
local function hist_goto(dir)
  flush_visual_entry()
  local st = get_stack()
  local src = (dir < 0) and st.back or st.fwd
  while #src > 0 do
    local target = src[#src]
    local cur = cur_pos()
    local moved = not same_pos(cur, target)
    if goto_hist(target) then
      src[#src] = nil                            -- 弹出
      if moved then                              -- 起点 == 落点：不压入对侧栈
        local dst = (dir < 0) and st.fwd or st.back
        dst[#dst + 1] = make_pos(cur[1], cur[2], cur[3], cur.win)
        if #dst > JMAX then drop_pos(table.remove(dst, 1)) end
      end
      drop_pos(target)
      return
    end
    src[#src] = nil                              -- 丢弃失效条目
    drop_pos(target)
  end
end

-- ── 调试：查看当前跳转栈 ──────────────────────────────────
local function fmt_pos(p)
  local r = resolve_pos(p)
  return string.format('%d:%d', r[2], r[3])
end

local function fmt_stack(t)
  local out = {}
  for i, p in ipairs(t) do out[i] = fmt_pos(p) end
  return '[' .. table.concat(out, ' ') .. ']'
end

-- 返回当前 tab 的栈（同 tab 窗口共享）：{ back = {...}, fwd = {...} }
function M.jump_stack()
  local st = get_stack()
  return { back = st.back, fwd = st.fwd }
end

-- 供外部模块（如 keymaps.lua 的 gj/gk）记录跳转起点。
-- origin 由调用方在移动前用 M.cursor_pos() 取，移动后再调用本函数。
function M.cursor_pos()
  return cur_pos()
end

function M.record_origin(origin, src)
  record_jump(origin, src or '其它跳转')
end

-- 供纯 visual 模式入口（如 keymaps.lua 的 b → V）记录起点：
-- 先挂起，等真正离开起点或离开 visual 时再按「起点 != 落点」决定是否压栈。
function M.record_visual_entry(src)
  local win = vim.api.nvim_get_current_win()
  flush_visual_entry(win)
  local c = cur_pos()
  pending_visual[win] = { pos = make_pos(c[1], c[2], c[3], win), src = src or 'visual' }
end

-- 离开 visual 时结算挂起的 visual 起点（位置相同则不压栈）
local function is_visual_mode(m)
  return m == 'v' or m == 'V' or m == '\22'
end

vim.api.nvim_create_autocmd('ModeChanged', {
  group = vim.api.nvim_create_augroup('SpaceJumpVisualEntry', { clear = true }),
  callback = function(args)
    local old, new = args.match:match('^(.-):(.*)$')
    if not old or not new then return end
    if is_visual_mode(old) and not is_visual_mode(new) then
      flush_visual_entry(vim.api.nvim_get_current_win())
    end
  end,
  desc = 'space_jump: 离开 visual 时结算挂起的 visual 起点（位置相同则不压栈）',
})

-- 打印当前栈 + 会压栈的操作清单
function M.print_stack()
  local st = get_stack()
  local function fmt_log()
    if #st.log == 0 then return '(无)' end
    local out = {}
    for _, e in ipairs(st.log) do
      out[#out + 1] = e.src .. ' ' .. fmt_pos(e.pos)
    end
    return table.concat(out, ' | ')
  end
  local lines = {
    'tab/窗口    : ' .. vim.fn.tabpagenr() .. ' / ' .. tostring(vim.api.nvim_get_current_win()),
    'back(N 更早): ' .. fmt_stack(st.back),
    'fwd (n 更新): ' .. fmt_stack(st.fwd),
    '最近压栈    : ' .. fmt_log(),
    '压栈操作    : ␣ 跳转 / [N]<CR> / G / gg / fk·fj  （起点≠光标时压入）',
  }
  for _, l in ipairs(lines) do
    vim.api.nvim_echo({ { l, 'Normal' } }, true, {})
  end
end

vim.api.nvim_create_user_command('SpaceJumpStack', function()
  M.print_stack()
end, { desc = '打印 space_jump 跳转栈（back/fwd）' })







-- 纵向字段跳转的纯计算（J/K 核心）：从 pos[1] 行沿 dir 在当前页 [top, bot] 内
-- 找第一个含匹配的行，落在与该字段列最接近的匹配上（可回绕）。
-- edge=true 时按行内从左到右（行首→行尾）的顺序选：dir>0 取该行第一个匹配，
-- dir<0 取该行最后一个匹配（t/T 覆盖粘贴用，不依赖当前光标列）。
-- pos 为 {行, 列(匹配起始)}；返回终点 {行, 列}。
local function vertical_target(pos, dir, pat, top, bot, edge)
  local base_col = pos[2]
  local n = bot - top + 1
  local row = pos[1] + dir
  for _ = 1, n do
    if row > bot then row = top end           -- 越出页底 → 回绕到页顶
    if row < top then row = bot end           -- 越出页顶 → 回绕到页底
    local text = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
    local matches = scan_line(text, pat)
    local best
    if #matches > 0 then
      if edge then
        best = (dir > 0) and matches[1][1] or matches[#matches][1]
      else
        local best_d
        for _, m in ipairs(matches) do
          local d = math.abs(m[1] - base_col)
          if not best_d or d < best_d then best, best_d = m[1], d end
        end
      end
    end
    if best then return { row, best } end
    row = row + dir
  end
  return nil
end



-- 在 input() 期间收尾：用 timer 喂 <CR>。
-- 必须给一点延时（0ms 不行）：input() 要等当前按键处理完、进入等待读键后，
-- 喂的 <CR> 才会被当成回车接受；0ms 时会被当无效输入（实测延迟 ≥8ms 才生效）。
-- one_shot=true 时把 S.label_armed 当一次性标志（2 字符立即收尾用，只收一次）
local function schedule_confirm(st, one_shot)
  vim.fn.timer_start(20, function()
    if S == st and st.input_active then
      if one_shot then
        if not st.label_armed then return end
        st.label_armed = false
      end
      vim.api.nvim_feedkeys(
        vim.api.nvim_replace_termcodes('<CR>', true, false, true), 'n', false)
    end
  end)
end

-- ── 标签（空格跳转：␣ + 2 字符时在缓冲区里盖标签）────────────
-- 标签序列：a-z（26）→ A-Z（26）→ 0-9（10）→ ASCII 标点（不含 ] 和 }），共 92 个
local label_ns = vim.api.nvim_create_namespace('SpaceJumpLabel')
vim.api.nvim_set_hl(0, 'SpaceJumpLabel', { bg = '#FF69B4', fg = '#000000', bold = true })
local LABELS = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'
  .. ";,./'\\-=["
  .. '!@#$%^&*()_+{|:"<>?'

-- 行末标签：单字符标签中去掉 ';'；用完后追加 ';'+这些单字符（;a ;b ... ;1 ;! ...）
local LINE_LABELS = (LABELS:gsub(';', ''))

-- 第 i 个行末标签（1 基）
local function nth_label(i)
  local n = #LINE_LABELS
  if i <= n then return LINE_LABELS:sub(i, i) end
  local j = i - n - 1
  if j < 0 or j >= n then return nil end
  return ';' .. LINE_LABELS:sub(j + 1, j + 1)
end

-- 清掉当前缓冲区的标签/高亮
local function clear_labels()
  if vim.api.nvim_buf_is_valid(0) then
    pcall(vim.api.nvim_buf_clear_namespace, 0, label_ns, 0, -1)
  end
end

-- 画标签：返回 { 标签字符 → {行, 起始列} }；skip 为「最近匹配」{行, 列}，不盖标签
-- top/bot 缺省用实时可见行；空格跳转传入「按 ␣ 时」的固定页范围
local function draw_labels(pat, skip, top, bot)
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_clear_namespace(buf, label_ns, 0, -1)
  top = top or vim.fn.line('w0')
  bot = bot or vim.fn.line('w$')
  local matches = {}                                    -- {行, 起始, 结束, 行长}
  local starts  = {}                                    -- 行 → {匹配起始列 = true}
  for r = top, bot do
    local text = vim.api.nvim_buf_get_lines(0, r - 1, r, false)[1] or ''
    for _, m in ipairs(scan_line(text, pat)) do
      matches[#matches + 1] = { r, m[1], m[2], #text }
      starts[r] = starts[r] or {}
      starts[r][m[1]] = true
    end
  end
  for _, m in ipairs(matches) do                        -- 高亮全部匹配字段（含最近的）
    local hl = (skip and m[1] == skip[1] and m[2] == skip[2]) and 'CurSearch' or 'Search'
    vim.api.nvim_buf_add_highlight(buf, label_ns, hl, m[1] - 1, m[2], m[3])
  end
  local labels = {}
  local cnt = 0                                          -- 已盖标签数（不能对字符串键表用 #）
  for _, m in ipairs(matches) do
    if not (skip and m[1] == skip[1] and m[2] == skip[2]) then
      if cnt < #LABELS then                             -- 标签序列 a-z → A-Z → 0-9 → 标点
        local ch = LABELS:sub(cnt + 1, cnt + 1)
        cnt = cnt + 1
        local overlaps = starts[m[1]] and starts[m[1]][m[3]]
        if m[3] < m[4] and not overlaps then
          -- 字段后有字符：覆盖它（字段后第 1 个字符处）
          vim.api.nvim_buf_set_extmark(buf, label_ns, m[1] - 1, m[3], {
            virt_text = { { ch, 'SpaceJumpLabel' } },
            virt_text_pos = 'overlay',
            hl_mode = 'combine',
          })
        else
          -- 字段在行尾，或紧挨着下一个匹配字段：inline 插入标签，不覆盖后续字段
          vim.api.nvim_buf_set_extmark(buf, label_ns, m[1] - 1, m[3], {
            virt_text = { { ch, 'SpaceJumpLabel' } },
            virt_text_pos = 'inline',
          })
        end
        labels[ch] = m
      end
    end
  end
  return labels
end

-- 标签阶段（2 字符自动收尾、cmdline 关闭后）：画标签，用 getcharstr 等一个键。
-- 返回 'jump' / 'confirm'（<CR> 确认最近匹配） / 'noop' / 'cancel' / nil
local function label_stage(pat)
  local skip = (S and S.base) or nil
  local labels = draw_labels(pat, skip, S and S.page_top, S and S.page_bot)
  -- 光标保持隐藏（在 preview 里已隐藏）：整个标签选择期间不显示光标，
  -- 也就没有“闪到提示行”的问题；跳完/取消后在 command() 里恢复。
  -- 用非清屏的 redraw 把标签画出来即可。
  pcall(vim.cmd, 'redraw')
  if next(labels) == nil then                           -- 没有可跳标签：不阻塞等键
    clear_labels()
    return nil
  end
  local c = vim.fn.getcharstr()
  clear_labels()
  if c == '\27' or c == '\3' then return 'cancel' end
  if c == '\r' or c == '\n' then return 'confirm' end  -- <CR>：确认最近匹配（预览已在目标上）
  local tgt = labels[c]
  if tgt then
    vim.api.nvim_win_set_cursor(0, { tgt[1], tgt[2] })
    return 'jump'
  end
  return 'noop'                                         -- 非标签字符：由 command() 取消并回到原位
end

-- 行末标签：在有非空白字符的行上盖标签（排除空行/纯空白行）；
--   行末（行尾空白之前），inline 插在字符后。
-- 标签先用去掉 ';' 的现有单字符标签，用完后用 ';'+这些单字符（;a ;b ... ;1 ;! ...）。
-- 返回 { 标签字符串 → {行, 目标列} }
local function draw_line_labels(top, bot)
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_clear_namespace(buf, label_ns, 0, -1)
  top = top or vim.fn.line('w0')
  bot = bot or vim.fn.line('w$')
  local pat = '\\S\\ze\\s*$'
  local labels, cnt = {}, 0
  for r = top, bot do
    local text = vim.api.nvim_buf_get_lines(buf, r - 1, r, false)[1] or ''
    local m = vim.fn.matchstrpos(text, pat)
    if m[2] >= 0 then                                -- 没有非空白字符的行不贴标签
      local ch = nth_label(cnt + 1)
      if not ch then break end                       -- 标签用尽
      cnt = cnt + 1
      local target_col = m[2]                        -- 行末:最后非空白字符
      local label_col = m[3]                       -- 其后的位置（行尾空白之前）
      vim.api.nvim_buf_set_extmark(buf, label_ns, r - 1, label_col, {
        virt_text = { { ch, 'SpaceJumpLabel' } },
        virt_text_pos = 'inline',
      })
      labels[ch] = { r, target_col }
    end
  end
  return labels
end

-- 行末标签阶段（第一参数为 '.'）：画标签并等待标签键。
-- 单字符标签直接匹配；双字符标签为 ';'+单字符（如 ;a），首键 ';' 不是单标签，按下后等第二键。
-- 返回 'jump' / 'noop' / 'cancel' / nil
local function line_stage()
  local labels = draw_line_labels(S and S.page_top, S and S.page_bot)
  pcall(vim.cmd, 'redraw')
  if next(labels) == nil then
    clear_labels()
    return nil
  end
  local c = vim.fn.getcharstr()
  if c == '\27' or c == '\3' then
    clear_labels()
    return 'cancel'
  end
  local chosen = c
  if not labels[c] then
    -- 首键不是单标签：看是否为双字符标签前缀（';'）
    local has_prefix = false
    for k in pairs(labels) do
      if #k > 1 and k:sub(1, 1) == c then has_prefix = true; break end
    end
    if has_prefix then
      local c2 = vim.fn.getcharstr()
      if c2 == '\27' or c2 == '\3' then
        clear_labels()
        return 'cancel'
      end
      chosen = c .. c2
    end
  end
  clear_labels()
  local tgt = labels[chosen]
  if tgt then
    vim.api.nvim_win_set_cursor(0, { tgt[1], tgt[2] })
    return 'jump'
  end
  return 'noop'
end

-- 实时预览高亮（跳转模式输入期间）：只画过滤后的匹配，不用原生 hlsearch
-- （原生 hlsearch 无法排除 SPACE_CH_PAT 专属字段）
local preview_hl_ns = vim.api.nvim_create_namespace('SpaceJumpPreviewHL')

local function clear_preview_hl(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_clear_namespace, buf, preview_hl_ns, 0, -1)
  end
end

local function paint_preview_hl(pat, top, bot, current)
  local buf = vim.api.nvim_get_current_buf()
  clear_preview_hl(buf)
  if not pat or pat == '' then return end
  top = top or vim.fn.line('w0')
  bot = bot or vim.fn.line('w$')
  for r = top, bot do
    local text = vim.api.nvim_buf_get_lines(buf, r - 1, r, false)[1] or ''
    for _, m in ipairs(scan_line(text, pat)) do
      local hl = (current and current[1] == r and current[2] == m[1])
        and 'CurSearch' or 'Search'
      vim.api.nvim_buf_add_highlight(buf, preview_hl_ns, hl, r - 1, m[1], m[2])
    end
  end
end

-- 把 @/、预览高亮、光标更新到当前输入；返回 (模式, 用于提示的 pattern)
-- 空格跳转：直接输入 1-2 个非空白字符（不包 '）：
--   · 1 个字符（无空格）：实时跳到最近匹配，不画标签、显示高亮；
--   · 恰好 2 个字符，或输入里带了空格参数：实时跳到最近匹配，并自动收尾
--     （<CR>，cmdline 光标消失），然后 label_stage() 画标签并用 getcharstr 等标签键；
--   · ';' 通配所有特殊非空白字符；空格按字面空格参与匹配（如 `{空格}{f}` 匹配“空格+f”，目标为空格处）：
--     `; ` 解析为通配符后跟字面空格；`;;` 匹配连续 >=2 个 DOT_CHARS 整体；
--   · 只有一个参数且为空格：匹配「空格 + 1~2 个非空白字符 + 空格」中的这些字符，高亮；光标跳到最近匹配，最近匹配不分配跳转标签，其余匹配盖标签；
--   · 第一参数为 '.'：行末跳转（有非空白字符的行末盖标签；去 ';' 单标签用完后用 ';'+单标签组合；忽略其后追加字符）；
--   · Esc = 取消。
local function preview(raw)
  if not S then return end
  -- ★ 第一参数为 '.'（行末）：行末跳转；其后追加任何字符均无效
  local c1 = raw:sub(1, 1)
  if c1 == '.' then
    clear_preview_hl()
    if not S.line_edge then
      S.line_edge = 'end'
      vim.o.hlsearch = false
      vim.fn.setreg('/', S.old_pat); vim.cmd('nohlsearch')
      vim.api.nvim_win_set_cursor(0, S.origin)
      S.found = true
      S.base, S.base_pat = nil, nil
      if not S.label_armed then
        S.label_armed = true
        vim.o.guicursor = ''
        schedule_confirm(S, true)
      end
    end
    return 'jump', ''
  end
  -- ★ 只有一个参数且为空格：匹配「空格 + 1~2 个非空白字符 + 空格」中的非空白字符，高亮该字段
  --   光标已跳到最近匹配，最近匹配不再分配跳转标签
  if raw == ' ' then
    local pat = SPACE_CH_PAT
    vim.fn.setreg('/', pat)
    vim.o.hlsearch = false
    vim.cmd('nohlsearch')
    local t
    if S.base and S.base_pat == pat then
      t = S.base
    else
      t = nearest_in_page(pat, S.origin, S.page_top, S.page_bot)
      S.base, S.base_pat = t, pat
    end
    S.found = t ~= nil
    paint_preview_hl(pat, S.page_top, S.page_bot, t)
    if not t then
      vim.api.nvim_win_set_cursor(0, S.origin)
      return 'jump', pat
    end
    vim.api.nvim_win_set_cursor(0, t)
    if not S.label_armed then
      S.label_armed = true
      vim.o.guicursor = ''
      schedule_confirm(S, true)
    end
    return 'jump', pat
  end

  local n = vim.fn.strchars(raw)
  if n == 0 then                                 -- 空输入：还原
    vim.o.hlsearch = false
    vim.fn.setreg('/', S.old_pat); vim.cmd('nohlsearch')
    clear_preview_hl()
    vim.api.nvim_win_set_cursor(0, S.origin); S.found = false
    return 'jump', ''
  end

  local ptext = (n <= 2) and raw or vim.fn.strcharpart(raw, 0, 2)  -- 只取前 1-2 个字符
  local pat
  if ptext == ';;' then
    pat = DOT_RUN                                -- ★ 连续 >=2 个 DOT_CHARS 整体匹配（如 <<、>(")))）
  else
    pat = to_vimpat_dot(ptext)                   -- ★ 字面量转义；空格、';' 按字符处理
  end
  vim.fn.setreg('/', pat)
  local complete = vim.fn.strchars(ptext) >= 2
  local lead_space = raw:sub(1, 1) == ' '
  -- 参数1为空格（且不止一个参数）：不显示高亮；其余输入显示高亮
  vim.o.hlsearch = false
  vim.cmd('nohlsearch')
  if lead_space then
    clear_preview_hl()
  end
  -- 基准 = 离 origin 最近的匹配，只在「按 ␣ 时」的固定页范围内，不随滚动漂移
  -- 缓存键用完整 pat（含锚点），避免 `}` 与 `} ` 误共用基准
  local t
  if S.base and S.base_pat == pat then
    t = S.base
  else
    t = nearest_in_page(pat, S.origin, S.page_top, S.page_bot)
    S.base, S.base_pat = t, pat
  end
  S.found = t ~= nil
  if not lead_space then
    paint_preview_hl(pat, S.page_top, S.page_bot, t)
  end
  if not t then
    vim.api.nvim_win_set_cursor(0, S.origin)
    return 'jump', pat
  end
  vim.api.nvim_win_set_cursor(0, t)              -- ★ 实时跳到最近匹配

  -- ★ 收尾条件：恰好 2 个字符（多出来的字符忽略）
  --   避免打字中途多一个杂字符（如终端送来的 ^D）把已武装的收尾又取消；
  --   只有退到 <2 字符且无锚点才复位。
  if complete and not S.label_armed then
    S.label_armed = true
    vim.o.guicursor = ''                            -- 收尾前隐藏光标，避免闪到提示行
    schedule_confirm(S, true)
  elseif not complete then
    S.label_armed = false
    if S.old_gc then vim.o.guicursor = S.old_gc end -- 退回 <2 字符：恢复光标
  end
  return 'jump', pat
end

-- ── 可视模式工具 ─────────────────────────────────────────────
local ESC = vim.api.nvim_replace_termcodes('<Esc>', true, false, true)

local function in_visual()
  return vim.fn.mode():match('^[vV\22]') ~= nil
end

-- ── 输入框收尾键 ────────────────────────────────────────────
-- input() 按 Esc 时返回的是「已输入文本」而不是空串，单看返回值分不清
-- 「Esc 取消」和「回车确认」。在 input() 期间挂一个 on_key 监听，记下最后
-- 一个收尾键，取消时据此决定退出层级：
--   Esc / C-c → 一键退到普通模式（放弃选区）
local prompt_key_ns = vim.api.nvim_create_namespace('SpaceJumpPromptKey')

local function input_with_cancel(prompt)
  local cancel = nil
  vim.on_key(function(key)
    local k = vim.fn.keytrans(key)
    if k == '<Esc>' or k == '<C-C>' then
      cancel = 'normal'
    else
      cancel = nil                     -- 又按了别的键：之前的取消意图作废
    end
  end, prompt_key_ns)
  local ok, raw = pcall(vim.fn.input, { prompt = prompt, default = '' })
  vim.on_key(nil, prompt_key_ns)                        -- 无论如何都撤掉监听
  if not ok then return '', nil end
  return raw, cancel
end

-- ── 可视选区「替身」高亮 ───────────────────────────────────
-- input() 期间 nvim 处于命令行模式，真正的可视高亮必然消失。这里用命名空间
-- 把「锚点 → 当前光标」的选区画回来：pattern 为空时就是原选区，边输入边随
-- 预览光标实时伸缩；命令结束后清掉，再交给真正的可视模式(gv)恢复。
local sel_ns = vim.api.nvim_create_namespace('SpaceJumpVisualSel')

local function clear_sel(sel)
  if not sel then return end
  if vim.api.nvim_buf_is_valid(sel.buf) then
    pcall(vim.api.nvim_buf_clear_namespace, sel.buf, sel_ns, 0, -1)
  end
end

local function paint_sel(sel)
  if not sel then return end
  clear_sel(sel)
  if not vim.api.nvim_buf_is_valid(sel.buf) then return end
  if vim.api.nvim_get_current_buf() ~= sel.buf then return end

  local buf = sel.buf
  local a   = sel.anchor                          -- 锚点 {row, col0}
  local t   = vim.api.nvim_win_get_cursor(0)      -- 游标端（移动端）

  local function paint_line(r, c1, c2)            -- c2 == -1 → 到行尾
    local line = vim.api.nvim_buf_get_lines(buf, r - 1, r, false)[1]
    if not line or #line == 0 then return end
    local len = #line
    if c1 >= len then return end
    if c2 == -1 or c2 > len then c2 = len end
    if c2 <= c1 then return end
    pcall(vim.api.nvim_buf_add_highlight, buf, sel_ns, 'Visual', r - 1, c1,
      c2 >= len and -1 or c2)
  end

  if sel.mode == 'V' then                         -- 行可视：整行
    local r1, r2 = math.min(a[1], t[1]), math.max(a[1], t[1])
    for r = r1, r2 do paint_line(r, 0, -1) end
    return
  end

  if sel.mode == '\22' then                      -- 块可视：矩形（按列夹取）
    local r1, r2 = math.min(a[1], t[1]), math.max(a[1], t[1])
    local c1, c2 = math.min(a[2], t[2]), math.max(a[2], t[2])
    for r = r1, r2 do paint_line(r, c1, c2 + 1) end
    return
  end

  -- 字符可视：首行从锚点列起、末行到游标列止、中间整行
  local s_row, s_col, e_row, e_col = a[1], a[2], t[1], t[2]
  if s_row > e_row or (s_row == e_row and s_col > e_col) then
    s_row, s_col, e_row, e_col = e_row, e_col, s_row, s_col
  end
  for r = s_row, e_row do
    paint_line(r, (r == s_row) and s_col or 0,
                  (r == e_row) and (e_col + 1) or -1)
  end
end


vim.api.nvim_create_autocmd('CmdlineChanged', {
  group = vim.api.nvim_create_augroup('UserSearchPreview', { clear = true }),
  callback = function()
    if not S then return end
    preview(vim.fn.getcmdline())                        -- 边打边预览（实时跳到最近匹配）
    paint_sel(S.sel)                                    -- ★ 选区替身高亮随光标实时重画
    -- 不再同步 :redraw：那时命令行光标可能还没落位，强刷整屏会把终端光标
    -- 先放到旧位置再被命令行拉回，视觉上「跳一下」。推迟到本轮事件之后，
    -- 等命令行光标稳定了再刷新主窗格高亮。
    vim.schedule(function()
      if S then pcall(vim.cmd, 'redraw') end
    end)
  end,
})

-- ── 命令入口 ────────────────────────────────────────────
--   prompt : 提示符（'jump: '）
--   空格跳转流程：
--     ␣ → command()：直接输入 1-2 个非空白字符（不包 '）；
--     1 个字符（无空格）：实时跳到最近匹配，不画标签、不显示高亮；按 <CR> 确认；
--     第一参数为 '.'：立即在页内每行行末（行尾空白之前）盖标签（无空白字符的行不贴；去 ';' 单标签用完后用 ';'+单标签组合），其后追加任何参数均忽略；
--     空格和其他字符逻辑一致：按字面空格匹配（如 `}` + 空格 匹配 `} `，`{空格}{f}` 匹配“空格+f”，目标为空格处）；
--     只有一个参数且为空格：匹配「空格 + 1~2 个非空白字符 + 空格」中的这些字符，高亮并盖标签；
--     ';' 通配所有特殊非空白字符；完整输入时立即收尾（<CR>，cmdline 光标消失）；
--     `; ` 解析为通配符后跟字面空格；`;;` 匹配连续 >=2 个 DOT_CHARS 整体；
--     恰好 2 个字符（无空格）：实时跳到最近匹配，然后自动收尾（<CR>），
--       进入 label_stage()：页内其余匹配处盖标签（a-z→A-Z→0-9→标点，粉底黑字），
--       按标签跳到对应字段，<CR> 确认最近匹配，其他非标签字符取消并回到原位，Esc/C-c 取消；
--     空格不再作确认键，<CR> 才是确认。
local function command(prompt, opts)
  opts = opts or {}
  local origin_win = vim.api.nvim_get_current_win()
  local origin  = vim.api.nvim_win_get_cursor(0)
  local jump_origin = opts.jump_origin or {
    vim.api.nvim_get_current_buf(), origin[1], origin[2], win = origin_win,
  }
  if not jump_origin.win then jump_origin.win = origin_win end
  local jump_src = opts.src or '␣跳转'
  local view    = vim.fn.winsaveview()
  local old_pat = vim.fn.getreg('/')
  local old_hl  = vim.o.hlsearch
  local old_sm  = vim.o.shortmess

  -- ★ 可视模式: input() 不能在可视态下跑。
  --   nvim 在 input() 期间会自己退出/恢复可视, 这个恢复是「半截」的:
  --   屏幕上已回到 normal, 但下一次按键仍按可视模式映射解析
  --   (keymaps.lua 的 `v → V` 就会把 v 变成可视行模式)。
  --   做法: 进 input() 前先退出可视(gv 状态由 nvim 记住), input() 在 normal 态跑;
  --   结束后用 gv 恢复选区, 再把光标落到跳转目标。
  local was_visual   = in_visual()

  -- ★ 选区替身：先记锚点/类型，退出可视后由 paint_sel() 接管高亮
  --   （否则 input() 一进来可视高亮就没了）
  local sel = nil
  if was_visual then
    local p = vim.fn.getpos('v')
    local anchor = (p[2] > 0) and { p[2], math.max(p[3] - 1, 0) } or { origin[1], origin[2] }
    vim.api.nvim_feedkeys(ESC, 'nx', false)
    sel = { buf = vim.api.nvim_get_current_buf(),
            mode = vim.fn.visualmode(), anchor = anchor }
    paint_sel(sel)
  end

  -- 统一收尾: 恢复选区(+ 可选落到目标)
  local function finish(target)
    clear_preview_hl()
    clear_sel(sel)
    if not was_visual then return end
    local gv = vim.api.nvim_replace_termcodes('gv', true, false, true)
    vim.api.nvim_feedkeys(gv, 'nx', false)             -- 原样恢复上次选区(锚点/方向/类型)
    if not in_visual() then
      -- 兜底: gv 失效(中途有清掉 reselect 的命令)时按 '< / '> 重建, 区域一致
      local vs = vim.fn.visualmode()
      local s  = vim.fn.getpos("'<")
      if s[2] > 0 then
        local key = vs == 'V' and 'V' or (vs == '\22' and '\22' or 'v')
        vim.api.nvim_win_set_cursor(0, { s[2], vs == 'V' and 0 or math.max(s[3] - 1, 0) })
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), 'nx', false)
      end
    end
    if target and in_visual() then
      pcall(vim.api.nvim_win_set_cursor, 0, target)    -- 光标落到目标, 选区随之扩展
    end
  end

  -- 跨窗口跳转异常退出：回到进入跳转模式前的原窗口/原位置
  local function back_to_jump_origin()
    local ow = jump_origin.win
    if ow and ow ~= vim.api.nvim_get_current_win() and vim.api.nvim_win_is_valid(ow) then
      pcall(goto_hist, jump_origin)
    end
  end

  local st = { origin = origin, old_pat = old_pat, found = false, sel = sel,
               label_armed = false, old_gc = vim.o.guicursor,
               page_top = vim.fn.line('w0'), page_bot = vim.fn.line('w$') }  -- ★ 固定页范围
  S = st
  vim.o.shortmess = old_sm .. 's'
  vim.o.hlsearch  = true

  -- 不预填 '：pattern 直接跟在提示符后输入
  st.input_active = true
  local raw, cancel = input_with_cancel(prompt)
  st.input_active = false
  S = nil
  vim.o.shortmess = old_sm

  -- ★ Esc / C-c 收尾：放弃选区，退回普通模式（光标回到按 ␣ 前的位置）
  if cancel then
    vim.o.guicursor = st.old_gc                       -- 恢复光标（防上面隐藏过）
    vim.fn.setreg('/', old_pat); vim.o.hlsearch = old_hl
    vim.cmd('nohlsearch'); vim.fn.winrestview(view)
    clear_preview_hl()
    clear_sel(sel)
    pcall(vim.api.nvim_win_set_cursor, 0, origin)       -- 回到进入命令前的位置
    back_to_jump_origin()
    return
  end

  -- ★ 第一参数为 '.'（行末）：在有非空白字符的行末盖标签并跳转（标签不够时用 ';'+单标签组合）；其后追加任何参数均忽略
  local edge = (raw:sub(1, 1) == '.') and 'end' or nil
  if edge then
    clear_preview_hl()
    vim.o.hlsearch = false
    vim.cmd('nohlsearch')
    S = st
    local label_result = line_stage()
    S = nil
    vim.o.guicursor = st.old_gc
    vim.fn.setreg('/', old_pat); vim.o.hlsearch = old_hl
    vim.cmd('nohlsearch')
    if label_result ~= 'jump' then
      vim.fn.winrestview(view)
      finish(nil)
      back_to_jump_origin()
      pcall(vim.cmd, 'redraw')
      return
    end
    finish(vim.api.nvim_win_get_cursor(0))
    record_jump(jump_origin, jump_src)
    pcall(vim.cmd, 'redraw')
    return
  end

  local space_only = (raw == ' ')
  if raw == '' then                                     -- 回车但没填内容：还原
    vim.o.guicursor = st.old_gc
    vim.fn.setreg('/', old_pat); vim.o.hlsearch = old_hl
    vim.cmd('nohlsearch'); vim.fn.winrestview(view)
    finish(nil)
    back_to_jump_origin()
    return
  end
  -- 参数为前 1-2 个字符（空格同样作为参数字符）
  local ptext2 = (vim.fn.strchars(raw) <= 2) and raw or vim.fn.strcharpart(raw, 0, 2)
  if not space_only then
    vim.fn.histadd('/', ptext2)
  end

  S = st
  local _, pat = preview(raw)                           -- 定位到最近匹配（含锚点）
  S = nil

  if pat == '' then
    vim.o.guicursor = st.old_gc
    vim.fn.setreg('/', old_pat); vim.o.hlsearch = old_hl
    vim.cmd('nohlsearch'); vim.fn.winrestview(view)
    finish(nil)
    back_to_jump_origin()
    return
  end

  if not st.found then                                  -- 没找到就报警，不移动
    vim.notify('Pattern not found: ' .. ptext2 .. '.', vim.log.levels.WARN)
    vim.o.guicursor = st.old_gc
    vim.fn.setreg('/', old_pat); vim.o.hlsearch = old_hl
    vim.cmd('nohlsearch'); vim.fn.winrestview(view)
    finish(vim.api.nvim_win_get_cursor(0))
    back_to_jump_origin()
    return
  end

  -- ★ 标签阶段：只有一个参数且为空格，或恰好 2 个字符 → 画标签并用 getcharstr 等一个键
  if space_only or vim.fn.strchars(ptext2) == 2 then
    S = st
    local label_result = label_stage(pat)
    S = nil
    if label_result == 'cancel' or label_result == 'noop' then  -- Esc/C-c/非标签键：取消整次跳转，回原位
      vim.o.guicursor = st.old_gc
      vim.fn.setreg('/', old_pat); vim.o.hlsearch = old_hl
      vim.cmd('nohlsearch'); vim.fn.winrestview(view)
      finish(nil)
      back_to_jump_origin()
      pcall(vim.cmd, 'redraw')
      return
    end
  end

  -- 收尾：光标已落在最近匹配（或标签目标）；压入 @/ + last_pat，跳转模式不留高亮
  vim.o.guicursor = st.old_gc                            -- 确保光标恢复
  last_pat = pat                                        -- 字段跳转的 pattern
  vim.fn.setreg('/', pat)                               -- 压入搜索栈（/ 寄存器）
  vim.o.hlsearch = old_hl
  vim.cmd('nohlsearch')
  finish(vim.api.nvim_win_get_cursor(0))
  -- ★ 跳转成功：把起点（按 ␣ 时的位置）压入跳转栈，n/N 可往返
  record_jump(jump_origin, jump_src)
  pcall(vim.cmd, 'redraw')
end

-- 在当前 tab 的相邻窗口进入跳转模式：wincmd h/l 只切换目标窗口（该窗口内光标不动）
-- 原窗口位置作为跳转起点压栈，n/N 可在窗口间往返。
local function jump_adjacent_window(dir)
  local old_win = vim.api.nvim_get_current_win()
  local cur = vim.api.nvim_win_get_cursor(0)
  local jump_origin = { vim.api.nvim_get_current_buf(), cur[1], cur[2], win = old_win }
  vim.cmd(dir < 0 and 'wincmd h' or 'wincmd l')
  local new_win = vim.api.nvim_get_current_win()
  if new_win == old_win then
    vim.notify((dir < 0 and 'No left' or 'No right') .. ' window', vim.log.levels.WARN)
    return
  end
  command('jump: ', {
    jump_origin = jump_origin,
    src = (dir < 0 and '␣左窗跳转' or '␣右窗跳转'),
  })
end

vim.keymap.set('n', ', ', function() jump_adjacent_window(-1) end,
  { desc = '在左侧窗口进行空格跳转（只在左窗匹配，n/N 可跨窗口返回）' })
vim.keymap.set('n', '. ', function() jump_adjacent_window(1) end,
  { desc = '在右侧窗口进行空格跳转（只在右窗匹配，n/N 可跨窗口返回）' })

-- 映射
vim.keymap.set({ 'n', 'v' }, ' ', function() command('jump: ') end,
  { desc = "空格跳转：输入 1-2 个非空白字符实时跳到最近匹配，';' 通配所有特殊非空白字符；2 字符或带空格参数自动收尾（<CR>，cmdline 关闭）并在其余匹配处盖标签（a-z→A-Z→0-9→标点，粉底黑字；相邻匹配处插入标签不覆盖），按标签跳到对应字段，<CR> 确认最近匹配，其他非标签字符取消并回到原位；首参数 '.'=行末跳转（每行行末盖标签，无空白字符的行不贴，去 ';' 单标签用完后用 ';'+单标签组合，忽略后续输入）；空格和其他字符逻辑一致按字面匹配；只有一个参数且为空格时匹配「空格+1~2个非空白字符+空格」中的这些字符并盖标签，<CR>=确认，Esc=取消" })

-- ══════════════════════════════════════════════════════════════════════
-- 快跳：[数字]<CR>（限当前页）
-- ══════════════════════════════════════════════════════════════════════
--   · `[数字]<CR>`：数字可连按多位，按 <CR> 确认后跳到【当前页】(w0..w$)
--     离光标最近的那处，与 ␣ 命令的跳转模式同范围。
--   · 落点规则与 ␣ 命令的跳转模式一致：取离光标最近的一处（光标所在
--     那处跳过），跳完 flash 高亮全部匹配，pattern 写入 @/（H/L 可续跳）；
--     不压 jumplist；跳转起点压入跳转栈（与 ␣ 命令一致，n/N 可往返）。
local QUICK = {
  -- 数字触发 [N]<CR> 时，除数字外可并入 pattern 的特殊字符（可自行增删）。'.' 若作 mapleader 也不影响：
  -- 这里是阻塞读键，不经过映射解析。
  -- 注意：本表不注册单键映射，只在数字触发的收集器里匹配，故不会覆盖这些键本身。
  chars = { '!', '@', '#', '$', '%', '^', '&', '*', '(', ')', '-', '_', '=',
            '+', '{', '}', '[', ']', ';', ':', "'", '"', ',', '.', '/', '?',
            '\\', '<', '>', ' ' },
  digits = true,      -- 数字 0-9 仍可触发 [N]<CR>（同时保留 [N]j / [N]G 等原生计数）
  -- nil = 一直等到下一个键（零延迟，但单独按特殊字符会等）
  -- 数字 = 该毫秒数内没有下一个键就自动放弃快跳、按原生执行
  timeout = nil,
}

local quick_set = {}
for _, c in ipairs(QUICK.chars) do quick_set[c] = true end

-- 快跳输入的两字符别名（与 keymaps.lua 的按键约定一致，仅用于数字触发的收集）：
--   ,, → <    ,< → <<    .. → >    .> → >>
-- 前置键 , / . 后面的那个键虽然不在触发集里，也可以吃进 pattern。
local ALIAS = {
  [','] = { [','] = '<', ['<'] = '<<' },
  ['.'] = { ['.'] = '>', ['>'] = '>>' },
}

-- 原始按键序列 → 真正的 pattern 文本（最后落单的 , / . 按字面保留）
local function quick_text(keys)
  local out, i = {}, 1
  while i <= #keys do
    local alias = ALIAS[keys[i]] and ALIAS[keys[i]][keys[i + 1] or '']
    if alias then
      out[#out + 1] = alias
      i = i + 2
    else
      out[#out + 1] = keys[i]
      i = i + 1
    end
  end
  return table.concat(out)
end

-- 能并入 pattern 的键：特殊字符 / 数字（#c==1 排除功能键与多字节字符）/ 前缀后的 < >
local function quick_key(c, prev)
  if #c ~= 1 then return false end
  if quick_set[c] then return true end
  if prev and ALIAS[prev] and ALIAS[prev][c] then return true end
  return QUICK.digits and c:match('^%d$') ~= nil
end

-- 当前模式里是否存在「以 seq 开头且比 seq 更长」的映射。
-- 有则整段交回映射系统，保留 leader / [ ] 前缀映射的语义；
-- 本模块自己的映射都是单键，不会被 #lhs > #seq 命中。
local function quick_has_map(seq)
  local mode = (vim.fn.mode():sub(1, 1) == 'n') and 'n' or 'v'
  for _, km in ipairs(vim.api.nvim_get_keymap(mode)) do
    if #km.lhs > #seq and km.lhs:sub(1, #seq) == seq then return true end
  end
  return false
end

-- 放弃快跳：把已收集字符 + 触发放弃的键按原顺序交还 Vim。
-- feedkeys 的 'i' 是「插到按键队列最前」，所以后喂的会排在前面。
local function quick_replay(prefix, key)
  if key == '' then
    vim.api.nvim_feedkeys(prefix, 'ni', false)              -- 超时/无后续键：纯原生
  elseif quick_has_map(prefix .. key) then
    vim.api.nvim_feedkeys(prefix .. key, 'i', false)        -- 整段走映射（leader 等）
  else
    vim.api.nvim_feedkeys(key, 'i', false)                  -- 后续键：仍走映射
    vim.api.nvim_feedkeys(prefix, 'ni', false)              -- 已收集字符：按原生执行
  end
end

-- 本行内离 col 最近的一处匹配起始列（跳过光标所在的那一处）
local function quick_target(ranges, col)
  local best, best_d
  for _, r in ipairs(ranges) do
    if col < r[1] or col >= r[2] then
      local d = math.abs(r[1] - col)
      if not best_d or d < best_d then best, best_d = r[1], d end
    end
  end
  return best
end

-- 执行快跳：字面量 → 正则 → 本行最近匹配 → 高亮 + 记栈
local function quick_jump(text)
  local pat = to_vimpat(text)
  if pat == '' then return end
  local origin = cur_pos()
  local row, col = origin[2], origin[3]
  local cur_line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
  local ranges = scan_line(cur_line, pat)
  if #ranges == 0 then
    vim.api.nvim_echo({ { 'no "' .. text .. '" on line', 'WarningMsg' } }, true, {})
    return
  end
  local t = quick_target(ranges, col)
  if t then
    vim.api.nvim_win_set_cursor(0, { row, t })
    record_jump(origin, '行快跳')                 -- ★ 跳完记起点（未真正移动时不压栈）
    last_pat = pat                               -- H/L 可接着这个 pattern 续跳
    vim.fn.setreg('/', pat)
    vim.cmd('nohlsearch')                        -- 跳转模式不留高亮（同 ␣ 命令）
  end
  hl_line_matches(row, ranges)                   -- flash 本行全部匹配（100ms）
end

-- 执行页内快跳（[数字]<CR> 用）：范围与 ␣ 命令一致（w0..w$，离光标最近）
local function quick_jump_page(text)
  local pat = to_vimpat(text)
  if pat == '' then return end
  local origin = cur_pos()                        -- ★ 记起点（与 ␣ 命令一致，n/N 可返回）
  local t = nearest_in_page(pat)
  if not t then
    vim.api.nvim_echo({ { 'no "' .. text .. '" on page', 'WarningMsg' } }, true, {})
    return
  end
  vim.api.nvim_win_set_cursor(0, t)
  record_jump(origin, '[N]<CR>跳转')              -- ★ 跳完记起点（未真正移动时不压栈）
  last_pat = pat                               -- H/L 可接着这个 pattern 续跳
  vim.fn.setreg('/', pat)
  vim.cmd('nohlsearch')                        -- 跳转模式不留高亮（同 ␣ 命令）
  hl_page_matches(pat)                         -- flash 本页全部匹配（100ms）
end

-- gg：原生「首行 / 第 [count] 行」，跳完把起点压入跳转栈（n/N 可往返）
--   （旧 g[ch] 特殊字符快跳已移除，g 序列交还原生或由其它模块映射）
vim.keymap.set({ 'n', 'v' }, 'gg', function() native_jump('gg', 'gg') end,
  { desc = '原生 gg 跳转（首行 / [count] 行），起点压入跳转栈（n/N 可往返）' })

-- G：原生「跳到末行 / 第 [count] 行」，跳完把起点压入跳转栈（n/N 可往返）
--   gg / G 都不改变原生行为（jumplist / 折叠 / 计数 / 可视模式选区扩展全部照旧）。
vim.keymap.set({ 'n', 'x' }, 'G', function() native_jump('G', 'G') end,
  { desc = '原生 G 跳转（末行 / [count] 行），起点压入跳转栈（n/N 可往返）' })

local quick_busy = false

local function quick_echo(keys)
  -- 显示翻译后的 pattern（,, 显示为 <，,< 显示为 <<），让按键与目标字段对得上
  vim.api.nvim_echo({ { ' <CR>', 'Special' }, { quick_text(keys), 'WarningMsg' } }, false, {})
  pcall(vim.cmd, 'redraw')
  -- redraw 之后终端光标往往被留在消息行（屏幕底行），看起来像“光标跳走了”。
  -- 再单独刷一次光标：消息仍留在底行，caret 回到缓冲区里的真实位置。
  pcall(vim.api.nvim__redraw, { cursor = true, flush = true })
end

-- 触发键已消耗在 first 里；之后阻塞读键，直到 <CR>(确认) / Esc(取消) / 其它键(放弃)
-- scope: 'page'（数字触发，页内 w0..w$）/ 其它（g 触发，本行）
local function quick_collect(first, scope)
  if quick_busy then return end                  -- 防重入：回放的键又命中本映射时只放过一层
  quick_busy = true
  local keys = { first }
  local ok, text, why, aux = pcall(function()
    quick_echo(keys)
    while true do
      local c
      if QUICK.timeout then c = vim.fn.getcharstr(QUICK.timeout) else c = vim.fn.getcharstr() end
      if c == '' then return nil, 'replay', '' end      -- 超时：放弃快跳
      if c == '\27' or c == '\3' then
        return nil, 'abort', 'normal'                 -- Esc / C-c：取消快跳
      end
      if c == '\r' or c == '\n' then return quick_text(keys), 'ok' end
      if quick_key(c, keys[#keys]) then
        keys[#keys + 1] = c
        quick_echo(keys)                         -- 连续输入：实时显示 pattern
      else
        return nil, 'replay', c                  -- 不是 pattern 字符：放弃快跳
      end
    end
  end)
  quick_busy = false
  vim.api.nvim_echo({ { '' } }, false, {})        -- 清掉输入提示
  if not ok then return end                      -- 被中断：当作取消
  if why == 'ok' then
    if text and text ~= '' then
      if scope == 'page' then quick_jump_page(text) else quick_jump(text) end
    end
  elseif why == 'replay' then
    quick_replay(table.concat(keys), aux)
  elseif why == 'abort' and in_visual() then
    -- 还原原生 <Esc>：退出可视模式，光标留在原位
    vim.api.nvim_feedkeys(ESC, 'nx', false)
  end
end

local function quick_map(c, scope)
  vim.keymap.set({ 'n', 'v' }, c, function() quick_collect(c, scope) end,
    { desc = '快跳：' .. c .. '<CR> 跳到本' .. (scope == 'page' and '页' or '行') .. '最近的 ' .. c })
end

-- 快跳只保留数字触发 [N]<CR>
if QUICK.digits then
  for d = 0, 9 do quick_map(tostring(d), 'page') end
end

-- 对外：想绑到别的键时直接调 M.quick_jump('==') / M.quick_jump_page('1')
M.quick_jump = quick_jump
M.quick_jump_page = quick_jump_page

-- 启动自检：快跳触发键必须仍是本模块自己的 n 模式映射。
-- 被后续模块（keymaps.lua / lsp 等）覆盖时，n 模式快跳会静默失效，
-- 只有 v 模式还能用 —— 这种「半个模式坏掉」极难自己发现，所以 VimEnter 报一次。
local function check_quick_maps()
  local lost = {}
  if QUICK.digits then
    for d = 0, 9 do
      local m = vim.fn.maparg(tostring(d), 'n', false, true)
      if type(m) ~= 'table' or not (m.desc or ''):find('^快跳：') then
        lost[#lost + 1] = tostring(d)
      end
    end
  end
  if #lost > 0 then
    vim.notify('[space_jump] 快跳键在 n 模式下被其它映射覆盖：' .. table.concat(lost, ' '),
      vim.log.levels.WARN)
  end
end

vim.api.nvim_create_autocmd('VimEnter', { once = true, callback = check_quick_maps })
M.check_quick_maps = check_quick_maps

-- 当前用于字段跳转的 pattern：优先 @/，空则回退 last_pat
local function current_pat()
  local pat = vim.fn.getreg('/')
  if pat == '' and last_pat then
    pat = last_pat
    vim.fn.setreg('/', pat)
  end
  return pat ~= '' and pat or nil
end

-- 高亮是否开启：新 extmark 搜索高亮（/ 触发）或原生 hlsearch
local function hl_enabled()
  if search_hl_active and search_hl_pat and current_pat() == search_hl_pat then
    return true
  end
  local vhl = vim.v.hlsearch
  if not (vhl == 1 or vhl == true) then return false end
  return current_pat() ~= nil
end

-- 高亮模式：有可用 pattern，且原生 hlsearch 亮着或 space_jump 的 flash 高亮正在显示
local function is_highlight_mode()
  return hl_active or hl_enabled()
end

-- H / L：字段顺序跳转（只在当前行内左右移动、行内回绕）
local function jump_dir(dir)
  local pat = current_pat()
  if not pat then return false end
  return search_next_line(dir, pat)
end

-- J / K：纵向字段跳转，当前页范围（w0..w$）。沿方向找第一个含匹配的行，
-- 落在与当前字段列最接近的匹配上（优先同列）。核心计算见 vertical_target()。
local function jump_vertical(dir, pat, edge)
  local cur = vim.api.nvim_win_get_cursor(0)
  local s = match_at_cursor(pat)
  if s then cur = { cur[1], s } end          -- 光标在匹配上：以其起始列对齐
  local top, bot = vim.fn.line('w0'), vim.fn.line('w$')
  local target = vertical_target(cur, dir, pat, top, bot, edge)
  if target then
    vim.api.nvim_win_set_cursor(0, target)
    local text = vim.api.nvim_buf_get_lines(0, target[1] - 1, target[1], false)[1] or ''
    hl_line_matches(target[1], scan_line(text, pat))  -- ★ 只高亮跳转后当前行全部字段（100ms）
    return true
  end
  return false
end

local function jump_vert(dir)
  local pat = current_pat()
  if not pat then return false end
  return jump_vertical(dir, pat)
end

vim.keymap.set({ 'n', 'v' }, 'L', function() jump_dir(1) end,
  { desc = '下一字段跳转（当前行内向右，行内回绕）' })
vim.keymap.set({ 'n', 'v' }, 'H', function() jump_dir(-1) end,
  { desc = '上一字段跳转（当前行内向左，行内回绕）' })
vim.keymap.set({ 'n', 'v' }, 'J', function() jump_vert(1) end,
  { desc = '向下纵向字段跳转（当前页，可回绕）' })
vim.keymap.set({ 'n', 'v' }, 'K', function() jump_vert(-1) end,
  { desc = '向上纵向字段跳转（当前页，可回绕）' })

-- 原生 t / T（高亮模式以外时回退）
local function native_till(key)
  local ch = vim.fn.getcharstr()
  if ch == '' or ch == '\27' or ch == '\3' then return end
  local count = vim.v.count
  if count <= 0 then count = 1 end
  local cur = vim.api.nvim_win_get_cursor(0)
  local row, col = cur[1], cur[2]
  local line = vim.api.nvim_get_current_line()
  if line == '' or #ch == 0 then return end
  local cursor_i = col + 1          -- 光标字符 1-based 字节下标
  if key == 't' then
    local search_i = cursor_i + 1
    local found_i
    for _ = 1, count do
      local idx = line:find(ch, search_i, true)
      if not idx then return end
      found_i = idx
      search_i = idx + #ch
    end
    local target_i = math.max(found_i - 1, 1)
    vim.api.nvim_win_set_cursor(0, { row, target_i - 1 })
  else
    local limit = cursor_i - 1
    local found_i
    for _ = 1, count do
      local idx
      for j = limit, 1, -1 do
        if line:sub(j, j + #ch - 1) == ch then idx = j; break end
      end
      if not idx then return end
      found_i = idx
      limit = idx - 1
    end
    local target_i = found_i + #ch
    vim.api.nvim_win_set_cursor(0, { row, target_i - 1 })
  end
end

-- 替换内容高亮：底色 #3d59a1，字体 #1abc9c
-- 锚点记录替换范围；显示/隐藏随高亮模式；覆盖字段(寄存器内容)变更时清空旧记录。
local replace_ns = vim.api.nvim_create_namespace('SpaceJumpReplace')
local replace_anchor_ns = vim.api.nvim_create_namespace('SpaceJumpReplaceAnchor')
vim.api.nvim_set_hl(0, 'SpaceJumpReplace', { bg = '#3d59a1', fg = '#1abc9c' })
local replace_key

local function clear_replace_all()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) then
      pcall(vim.api.nvim_buf_clear_namespace, buf, replace_anchor_ns, 0, -1)
      pcall(vim.api.nvim_buf_clear_namespace, buf, replace_ns, 0, -1)
    end
  end
end

sync_replace_hl = function()
  local show = hl_enabled()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) then
      pcall(vim.api.nvim_buf_clear_namespace, buf, replace_ns, 0, -1)
      if show then
        local anchors = vim.api.nvim_buf_get_extmarks(buf, replace_anchor_ns, 0, -1, { details = true })
        for _, a in ipairs(anchors) do
          local d = a[4] or {}
          local r, c = a[2], a[3]
          local er, ec = d.end_row, d.end_col
          if er and ec and (er > r or ec > c) then
            pcall(vim.api.nvim_buf_set_extmark, buf, replace_ns, r, c, {
              end_row = er, end_col = ec,
              hl_group = 'SpaceJumpReplace',
              priority = 5000,
            })
          end
        end
      end
    end
  end
end

local function record_replaced_range(row, start_col, lines)
  local buf = vim.api.nvim_get_current_buf()
  local r = row - 1
  local er = r + (#lines - 1)
  local ec = (#lines == 1) and (start_col + #lines[1]) or #lines[#lines]
  if er > r or ec > start_col then
    pcall(vim.api.nvim_buf_set_extmark, buf, replace_anchor_ns, r, start_col, {
      end_row = er, end_col = ec,
    })
  end
  sync_replace_hl()
end

-- 高亮模式下 t / T：若当前在高亮字段上先覆盖当前；否则先尝试行内 L/H，再纵向 J/K，然后覆盖
local function overwrite_till(key)
  if not is_highlight_mode() then
    if sync_till_maps then sync_till_maps() end
    native_till(key)
    return
  end
  -- 包裹范围查询（/ + {ch} 或 o{ch}）：替换整个 in/out 范围，而不是只替换包裹字符
  if handle_wrapper_till and handle_wrapper_till(key) then return end
  local pat = current_pat()
  if not pat then return end

  local cur = vim.api.nvim_win_get_cursor(0)
  local row, col = cur[1], cur[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
  local s, e = match_in_text(line, pat, col)

  if not s then
    local ok
    if key == 't' then
      ok = jump_dir(1)
      if not ok then ok = jump_vertical(1, pat, true) end
    else
      ok = jump_dir(-1)
      if not ok then ok = jump_vertical(-1, pat, true) end
    end
    if not ok then return end
    cur = vim.api.nvim_win_get_cursor(0)
    row, col = cur[1], cur[2]
    line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
    s, e = match_in_text(line, pat, col)
    if not s then return end
  end

  if not vim.bo.modifiable then return end
  local reg = vim.fn.getreg('"')
  if reg == '' then return end

  if replace_key ~= reg then
    clear_replace_all()
    replace_key = reg
  end

  local pos = vim.api.nvim_win_get_cursor(0)
  local lines = vim.split(reg, '\n', { plain = true })
  if #lines > 1 and lines[#lines] == '' then table.remove(lines) end
  vim.api.nvim_buf_set_text(0, row - 1, s, row - 1, e, lines)

  local maxrow = vim.api.nvim_buf_line_count(0)
  local prow = math.min(pos[1], maxrow)
  local nl = vim.api.nvim_buf_get_lines(0, prow - 1, prow, false)[1] or ''
  vim.api.nvim_win_set_cursor(0, { prow, math.min(pos[2], math.max(#nl - 1, 0)) })

  local changed = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
  hl_line_matches(row, scan_line(changed, pat))
  record_replaced_range(row, s, lines)
end

-- 高亮模式与普通 n 模式隔离：仅高亮时安装 nowait 的 t/T 映射；退出高亮时删除，
-- 恢复普通模式原生 t 及 big_alter 的 t* 组合映射，并把 paste.lua 的 T 粘贴映射还原。
local till_maps_active = false
local TILL_DESC_T = '高亮模式：跳到下一高亮字段并用剪切板内容覆盖（先 L 后 J）'
local TILL_DESC_T_PREV = '高亮模式：跳到上一高亮字段并用剪切板内容覆盖（先 H 后 K）'
local saved_T_map   -- 进入高亮前普通模式 T 的映射（通常为 paste.lua 的粘贴），退出时恢复

sync_till_maps = function()
  local active = is_highlight_mode()
  if active == till_maps_active then return end
  till_maps_active = active
  if active then
    vim.keymap.set('n', 't', function() overwrite_till('t') end,
      { nowait = true, desc = TILL_DESC_T })
    local mt = vim.fn.maparg('T', 'n', false, true)
    saved_T_map = (type(mt) == 'table' and next(mt) ~= nil) and mt or nil
    vim.keymap.set('n', 'T', function() overwrite_till('T') end,
      { nowait = true, desc = TILL_DESC_T_PREV })
  else
    local mt = vim.fn.maparg('t', 'n', false, true)
    if type(mt) == 'table' and mt.desc == TILL_DESC_T then
      pcall(vim.keymap.del, 'n', 't')
    end
    local mT = vim.fn.maparg('T', 'n', false, true)
    if type(mT) == 'table' and mT.desc == TILL_DESC_T_PREV then
      pcall(vim.keymap.del, 'n', 'T')
    end
    if saved_T_map then
      pcall(vim.fn.mapset, 'n', false, saved_T_map)
      saved_T_map = nil
    end
  end
end

local function sync_hl_ui()
  if sync_till_maps then sync_till_maps() end
  if sync_replace_hl then sync_replace_hl() end
end

-- 高亮状态变化：同步 t/T 映射与替换内容高亮显隐
vim.api.nvim_create_autocmd('User', {
  pattern = 'SpaceJumpHlChange',
  callback = sync_hl_ui,
})
vim.api.nvim_create_autocmd('OptionSet', {
  pattern = 'hlsearch',
  callback = sync_hl_ui,
})
vim.api.nvim_create_autocmd({ 'CursorMoved', 'BufEnter', 'WinEnter', 'SafeState' }, {
  callback = sync_hl_ui,
})
vim.api.nvim_create_autocmd('CmdlineLeave', {
  callback = function()
    vim.schedule(sync_hl_ui)
  end,
})
vim.api.nvim_create_autocmd('VimEnter', {
  once = true,
  callback = function()
    till_maps_active = false
    sync_hl_ui()
  end,
})
sync_till_maps()
sync_replace_hl()

-- ===== n / N：跳转历史栈 =====
--   'N' ：跳到更早的起点记录（类似 <C-o>）
--   'n' ：跳到更新的记录（类似 <C-i>）
--   ␣ 命令框 <CR>/空格 确认跳转、[N]<CR> 都只把“起点”压入 back
--   每次跳转清空 fwd；N/n 在 back/fwd 间弹栈，栈空/到底时为空操作（禁用原生 n/N）
--   每个 tabpage 共享一份栈：同 tab 的多个窗口之间 n/N 可往返（记录含窗口 id）

vim.keymap.set({ 'n', 'v' }, 'N', function() hist_goto(-1) end,
  { desc = '跳到更早的跳转记录（边界为空操作）' })
vim.keymap.set({ 'n', 'v' }, 'n', function() hist_goto(1) end,
  { desc = '跳到更新的跳转记录（边界为空操作）' })




-- 通知外部（如 lualine）高亮状态可能变化
local function emit_hl_change()
  pcall(vim.api.nvim_exec_autocmds, 'User', { pattern = 'SpaceJumpHlChange' })
end

-- ===========================================================================
-- / ：字面量搜索 / 包裹范围高亮（新 extmark 高亮方式）
--   · 不覆盖原生 /，而是挂 CmdlineEnter/Changed/Leave 监听原生命令行：
--     CmdlineLeave 里用 setcmdline() 把输入转成字面量 pattern（或包裹字符），
--     原生搜索只负责写 @/ 搜索栈，随后恢复光标 / 视图（只高亮、不移动光标）；
--     高亮本身完全由 extmark（Search 组）接管，不再依赖原生 hlsearch。
--   · 参数约定（WRAP_CHARS 见 big_alter.lua:18）：
--       {ch}  ∈ WRAP_CHARS  → 高亮所有配对 in 范围（不含包裹符）
--       o{ch}（如 o(、o{） → 高亮所有配对 out 范围（含包裹符）
--       其它                → 按字面量匹配高亮
-- ===========================================================================
local search_hl_ns = vim.api.nvim_create_namespace('SpaceJumpSearchHL')
local search_hl_buf = nil
local search_hl_last_query = nil
local search_hl_session = nil

local DEFAULT_WRAP_CHARS = { '"', "'", '[', '{', '(', '<', '`' }
local QUOTE_CHARS = { ['"'] = true, ["'"] = true, ['`'] = true }
local BRACKET_CLOSE = { ['('] = ')', ['['] = ']', ['{'] = '}', ['<'] = '>' }

local function wrap_chars()
  return _G.WRAP_CHARS or DEFAULT_WRAP_CHARS
end

local function wrap_char_set()
  local set = {}
  for _, c in ipairs(wrap_chars()) do set[c] = true end
  return set
end

-- 把当前缓冲区里 ch 的所有配对转换成区间 {起始行0, 起始列0, 结束行0, 结束列0(右开)}
-- outer=false → in 范围（不含包裹符）；outer=true → out 范围（含包裹符）
local function wrapper_ranges(buf, ch, outer)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local out = {}
  local function add(orow, ocol, crow, ccol)
    local sr, sc, er, ec
    if outer then
      sr, sc, er, ec = orow, ocol, crow, ccol + 1
    else
      sr, sc, er, ec = orow, ocol + 1, crow, ccol
    end
    if not (sr == er and sc >= ec) then
      out[#out + 1] = { sr, sc, er, ec }
    end
  end

  if QUOTE_CHARS[ch] then
    for r, line in ipairs(lines) do
      local open
      for i = 1, #line do
        if line:sub(i, i) == ch then
          local bs, j = 0, i - 1
          while j >= 1 and line:sub(j, j) == '\\' do bs = bs + 1; j = j - 1 end
          if bs % 2 == 0 then
            if open then
              add(r - 1, open - 1, r - 1, i - 1)
              open = nil
            else
              open = i
            end
          end
        end
      end
    end
    return out
  end

  local close = BRACKET_CLOSE[ch]
  if not close then return out end

  -- 尖括号只在像模板实参 / 类型实参时配对，避免把比较运算 a < b 当成包裹
  local function angle_open_at(line, i)
    local prev = (i > 1) and line:sub(i - 1, i - 1) or ''
    local nxt  = line:sub(i + 1, i + 1)
    return prev:match('[%w_>]') ~= nil and nxt ~= '=' and nxt ~= '<'
  end
  local function angle_close_at(line, i)
    local prev = (i > 1) and line:sub(i - 1, i - 1) or ''
    local nxt  = line:sub(i + 1, i + 1)
    return prev:match('[%w_>%*&%)%]<]') ~= nil and nxt ~= '='
  end

  local stack = {}
  for r, line in ipairs(lines) do
    for i = 1, #line do
      local c = line:sub(i, i)
      if c == ch then
        if ch ~= '<' or angle_open_at(line, i) then
          stack[#stack + 1] = { r - 1, i - 1 }
        end
      elseif c == close then
        if ch ~= '<' or angle_close_at(line, i) then
          local o = table.remove(stack)
          if o then add(o[1], o[2], r - 1, i - 1) end
        end
      end
    end
  end
  return out
end

-- 按字面量 pattern 扫描整个缓冲区的所有匹配区间
local function literal_ranges(buf, pat)
  local out = {}
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for r, text in ipairs(lines) do
    local from = 0
    while from <= #text do
      local ok, m = pcall(vim.fn.matchstrpos, text, pat, from)
      if not ok or m[2] < 0 then break end
      if m[3] > m[2] then
        out[#out + 1] = { r - 1, m[2], r - 1, m[3] }
      end
      from = math.max(m[3], m[2] + 1)
    end
  end
  return out
end

-- 解析命令行原始输入
local function parse_search_query(raw)
  if raw == '' then return nil end
  local set = wrap_char_set()
  if #raw == 1 and set[raw] then
    return { kind = 'in', ch = raw, pat = to_vimpat(raw), raw = raw }
  end
  if #raw == 2 and raw:sub(1, 1) == 'o' and set[raw:sub(2, 2)] then
    local ch = raw:sub(2, 2)
    return { kind = 'out', ch = ch, pat = to_vimpat(ch), raw = raw }
  end
  return { kind = 'normal', pat = to_vimpat(raw), raw = raw }
end

local function query_ranges(buf, q)
  if q.kind == 'normal' then
    return literal_ranges(buf, q.pat)
  end
  return wrapper_ranges(buf, q.ch, q.kind == 'out')
end

local function clear_search_ns()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) then
      pcall(vim.api.nvim_buf_clear_namespace, b, search_hl_ns, 0, -1)
    end
  end
end

local function paint_search_ranges(buf, ranges)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  clear_search_ns()
  for _, r in ipairs(ranges) do
    pcall(vim.api.nvim_buf_set_extmark, buf, search_hl_ns, r[1], r[2], {
      end_row = r[3],
      end_col = r[4],
      hl_group = 'Search',
      priority = 200,
      strict = false,
    })
  end
end

local function sync_search_hl_ui()
  emit_hl_change()
  if sync_till_maps then sync_till_maps() end
  if sync_replace_hl then sync_replace_hl() end
end

-- 应用一次搜索查询：字面量/包裹范围 → extmark 高亮（并接管高亮模式状态）
local function apply_search_hl(buf, raw, q)
  q = q or parse_search_query(raw)
  if not q then return end
  paint_search_ranges(buf, query_ranges(buf, q))
  search_hl_active = true
  search_hl_pat = q.pat
  search_hl_q = q
  search_hl_buf = buf
  search_hl_last_query = raw
  last_pat = q.pat
  pcall(vim.cmd, 'nohlsearch')      -- 原生 hlsearch 不再负责显示
  sync_search_hl_ui()
  pcall(vim.cmd, 'redraw')
end

local function search_hl_clear()
  if not search_hl_active and not search_hl_pat then return end
  clear_search_ns()
  search_hl_active = false
  search_hl_pat = nil
  search_hl_q = nil
  search_hl_buf = nil
  pcall(vim.cmd, 'nohlsearch')
  sync_search_hl_ui()
  pcall(vim.cmd, 'redraw')
end
_G.search_hl_clear = search_hl_clear

-- ===== 包裹范围高亮（/ + {ch} 或 / + o{ch}）下的 t/T 替换 =====
-- 高亮模式中 t/T 默认按正则 pattern 找当前字段；包裹查询的“字段”是 in/out 区间
-- （可能跨行、嵌套），这里改用 query_ranges() 取范围，替换整个 in/out 范围。
local function search_range_lt(a, b)
  if a[1] ~= b[1] then return a[1] < b[1] end
  return a[2] < b[2]
end

local function search_range_contains(r, row, col)
  local sr, sc, er, ec = r[1], r[2], r[3], r[4]
  if row < sr or row > er then return false end
  if row == sr and col < sc then return false end
  if row == er and col >= ec then return false end
  return true
end

local function search_range_span(r)
  return (r[3] - r[1]) * 1000000000 + (r[4] - r[2])
end

-- 光标所在范围（嵌套时取最内层）；不在范围上时按方向取下一个/上一个范围（t 向后，T 向前）
local function search_wrapper_target(ranges, row0, col0, backward)
  local best, best_span
  for _, r in ipairs(ranges) do
    if search_range_contains(r, row0, col0) then
      local span = search_range_span(r)
      if not best or span < best_span then
        best, best_span = r, span
      end
    end
  end
  if best then return best end

  local target
  for _, r in ipairs(ranges) do
    local after = r[1] > row0 or (r[1] == row0 and r[2] > col0)
    local before = r[1] < row0 or (r[1] == row0 and r[2] < col0)
    if backward then
      if before and (not target or search_range_lt(target, r)) then target = r end
    else
      if after and (not target or search_range_lt(r, target)) then target = r end
    end
  end
  if target then return target end

  if vim.o.wrapscan then
    for _, r in ipairs(ranges) do
      if backward then
        if not target or search_range_lt(target, r) then target = r end
      else
        if not target or search_range_lt(r, target) then target = r end
      end
    end
  end
  return target
end

local function search_goto_range_start(r)
  local line = vim.api.nvim_buf_get_lines(0, r[1], r[1] + 1, false)[1] or ''
  local col = math.min(r[2], math.max(#line - 1, 0))
  vim.api.nvim_win_set_cursor(0, { r[1] + 1, col })
end

handle_wrapper_till = function(key)
  if not (search_hl_active and search_hl_q) then return false end
  if search_hl_q.kind == 'normal' then return false end
  if not hl_enabled() then return false end

  local buf = vim.api.nvim_get_current_buf()
  local ranges = query_ranges(buf, search_hl_q)
  if #ranges == 0 then return true end

  local cur = vim.api.nvim_win_get_cursor(0)
  local row0, col0 = cur[1] - 1, cur[2]
  local target = search_wrapper_target(ranges, row0, col0, key == 'T')
  if not target then return true end

  if not vim.bo.modifiable then return true end
  local reg = vim.fn.getreg('"')
  if reg == '' then return true end

  if not search_range_contains(target, row0, col0) then
    search_goto_range_start(target)
  end

  if replace_key ~= reg then
    clear_replace_all()
    replace_key = reg
  end

  local pos = vim.api.nvim_win_get_cursor(0)
  local lines = vim.split(reg, '\n', { plain = true })
  if #lines > 1 and lines[#lines] == '' then table.remove(lines) end

  local sr, sc, er, ec = target[1], target[2], target[3], target[4]
  vim.api.nvim_buf_set_text(buf, sr, sc, er, ec, lines)

  local maxrow = vim.api.nvim_buf_line_count(buf)
  local prow = math.min(pos[1], maxrow)
  local nl = vim.api.nvim_buf_get_lines(buf, prow - 1, prow, false)[1] or ''
  vim.api.nvim_win_set_cursor(0, { prow, math.min(pos[2], math.max(#nl - 1, 0)) })

  search_hl_buf = buf
  paint_search_ranges(buf, query_ranges(buf, search_hl_q))
  record_replaced_range(sr + 1, sc, lines)
  sync_search_hl_ui()
  pcall(vim.cmd, 'redraw')
  return true
end

-- 恢复进入 / 命令行前的搜索高亮（Esc / C-c 取消时用）
local function restore_prev_search(sess)
  if sess and sess.prev_active and sess.prev_query then
    local buf = vim.api.nvim_get_current_buf()
    local q = parse_search_query(sess.prev_query)
    if q then
      apply_search_hl(buf, sess.prev_query, q)
      return
    end
  end
  clear_search_ns()
  search_hl_active = false
  search_hl_pat = nil
  search_hl_q = nil
  search_hl_buf = nil
  sync_search_hl_ui()
  pcall(vim.cmd, 'redraw')
end

-- 撤销原生 / 搜索造成的光标 / 视图移动：/ 只负责高亮与写入 @/，光标留在原处
local function restore_search_view(sess)
  if not sess or not sess.view then return end
  if not vim.api.nvim_win_is_valid(sess.win) then return end
  if vim.api.nvim_get_current_win() ~= sess.win then return end
  if vim.api.nvim_get_current_buf() ~= sess.buf then return end
  pcall(vim.fn.winrestview, sess.view)
end

local search_cmd_group = vim.api.nvim_create_augroup('SpaceJumpSlashSearch', { clear = true })

vim.api.nvim_create_autocmd('CmdlineEnter', {
  group = search_cmd_group,
  callback = function()
    if vim.fn.getcmdtype() ~= '/' then return end
    search_hl_session = {
      buf = vim.api.nvim_get_current_buf(),
      win = vim.api.nvim_get_current_win(),
      view = vim.fn.winsaveview(),      -- / 只高亮、不移动光标：记下搜索前视图，稍后恢复
      prev_active = search_hl_active,
      prev_query = search_hl_last_query,
      prev_incsearch = vim.o.incsearch,
    }
    -- 原生 incsearch 会按原始正则（如 . 通配）预览并移动光标；这里关掉，
    -- 输入期间的预览统一由上面的 extmark（字面量 / 包裹范围）负责。
    vim.o.incsearch = false
  end,
})

vim.api.nvim_create_autocmd('CmdlineChanged', {
  group = search_cmd_group,
  callback = function()
    if vim.fn.getcmdtype() ~= '/' or not search_hl_session then return end
    local raw = vim.fn.getcmdline()
    local buf = vim.api.nvim_get_current_buf()
    local q = parse_search_query(raw)
    if not q then
      clear_search_ns()
      pcall(vim.cmd, 'redraw')
      return
    end
    paint_search_ranges(buf, query_ranges(buf, q))
    vim.schedule(function() pcall(vim.cmd, 'redraw') end)
  end,
})

vim.api.nvim_create_autocmd('CmdlineLeave', {
  group = search_cmd_group,
  callback = function()
    if vim.fn.getcmdtype() ~= '/' then return end
    local sess = search_hl_session
    search_hl_session = nil
    if not sess then return end
    if sess.prev_incsearch ~= nil then vim.o.incsearch = sess.prev_incsearch end

    if vim.v.event.abort or (vim.v.char ~= '\r' and vim.v.char ~= '\n') then
      restore_prev_search(sess)
      return
    end

    local raw = vim.fn.getcmdline()
    if raw == '' then
      local last = search_hl_last_query
      local lq = last and parse_search_query(last)
      if lq and vim.fn.getreg('/') == lq.pat then
        raw = last
      else
        -- 没有可复用的本模块查询：交还原生 / 重复上次搜索；清掉旧 extmark
        clear_search_ns()
        search_hl_active = false
        search_hl_pat = nil
        search_hl_q = nil
        search_hl_buf = nil
        sync_search_hl_ui()
        pcall(vim.cmd, 'redraw')
        -- 原生搜索完成后恢复光标/视图（只高亮、不移动光标）
        vim.schedule(function()
          restore_search_view(sess)
          pcall(vim.cmd, 'redraw')
        end)
        return
      end
    end

    local q = parse_search_query(raw)
    if not q then return end

    -- 修改原生 / 执行的 pattern：字面量转义 + smartcase；包裹参数搜对应包裹字符
    vim.fn.setcmdline(q.pat)

    local buf = sess.buf
    paint_search_ranges(buf, query_ranges(buf, q))
    search_hl_last_query = raw

    -- 原生搜索完成后再接管高亮：隐藏原生 hlsearch，用 extmark 显示
    vim.schedule(function()
      if not vim.api.nvim_buf_is_valid(buf) then return end
      restore_search_view(sess)        -- 只高亮：撤销原生搜索造成的光标 / 视图移动
      apply_search_hl(buf, raw, q)
    end)
  end,
})

-- ===== <leader>h：点亮搜索栈高亮 =====
--   若最近一次 / 搜索使用新的 extmark 高亮方式，则重新应用它；
--   否则回退到原生 hlsearch 点亮 @/（不覆盖 @/）。
local function hl_on()
  if search_hl_last_query then
    local cur = vim.fn.getreg('/')
    local q = parse_search_query(search_hl_last_query)
    if q and (cur == '' or cur == q.pat) then
      local buf = vim.api.nvim_get_current_buf()
      vim.fn.setreg('/', q.pat)
      paint_search_ranges(buf, query_ranges(buf, q))
      search_hl_active = true
      search_hl_pat = q.pat
      search_hl_q = q
      search_hl_buf = buf
      last_pat = q.pat
      pcall(vim.cmd, 'nohlsearch')
      sync_search_hl_ui()
      pcall(vim.cmd, 'redraw')
      return
    end
  end
  if vim.fn.getreg('/') == '' then return end   -- 搜索栈为空：无高亮可开
  vim.o.hlsearch = true                         -- 复用 command() L249：进入命令模式即点亮
  vim.v.hlsearch = 1                            -- 强制点亮（:nohlsearch 之后也能恢复）
  vim.cmd('redraw')                             -- 选项/变量变更不触发重绘：立即刷新
  emit_hl_change()
  if sync_till_maps then sync_till_maps() end
  if sync_replace_hl then sync_replace_hl() end
end

vim.keymap.set({ 'n', 'v' }, '<leader>h', hl_on,
  { desc = '点亮搜索栈高亮（/ 的 extmark 高亮或原生 @/ pattern）' })





-- v: 进入 visual（字符）模式并进入跳转模式
map('n', 'v', 'v ', { remap = true, desc = '进入 visual 并进入跳转模式' })

-- b: 进入 visual-line 模式并进入跳转模式
--   · n 模式下按 `b`：先选中当前行，再直接进入 ␣ 跳转流程；
--     跳完用 gv 恢复选区、光标落到跳转目标，所以「锚点行 → 落点」整段保持选中，
--     可直接 d / c / y 等操作。
--   · 不用 'V ' 字符串 RHS：字符串需要 remap 才能让 ␣ 命中可视模式的 ␣ 映射，
--     而 remap 会把 RHS 里的 V 也交给 normal 模式映射（paste.lua 把 n 模式的 V 绑成了粘贴）。
--     这里直接 normal! V 进入可视行模式，再直接调 command()，两头都绕开映射解析。
--   · 不支持计数（3.b）：数字键已被 [N]<CR> 页内快跳的收集器截走，计数走不到这里。
map('n', '<leader>v', function()
  vim.cmd('normal! V')                        -- 直接进可视行模式（不动光标）
  command('jump: ')
end, { desc = '进入 visual-line 模式并进入空格跳转（跳完选区保留：锚点行→落点）' })

-- ===== lualine：高亮开启时的 page / file 匹配字段数 =====
local hl_count_file, hl_count_page   -- 最近一次 { key = ..., n = ... }

local function count_matches_in_range(buf, pat, top, bot)
  if top > bot then return 0 end
  local count = 0
  local lines = vim.api.nvim_buf_get_lines(buf, top - 1, bot, false)
  for _, text in ipairs(lines) do
    local from = 0
    while from <= #text do
      local ok, m = pcall(matchstrpos_line, text, pat, from)
      if not ok or m[2] < 0 then break end
      count = count + 1
      from = math.max(m[3], m[2] + 1)
    end
  end
  return count
end

-- 把当前高亮 pattern 转成展示用的字段文本（如 \cint -> int）
local function display_field(pat)
  if type(pat) ~= 'string' or pat == '' then return '' end
  if pat == SPACE_CH_PAT then return '␣X␣/␣XX␣' end
  local s = pat
  if s:sub(1, 2) == '\\c' or s:sub(1, 2) == '\\C' then s = s:sub(3) end
  if s == DOT_RUN then return ';;' end
  if s == DOT_WILDCARD then return ';' end
  local meta = '.*[]\\^$~/'
  s = s:gsub('\\(.)', function(c)
    if meta:find(c, 1, true) then return c end
    return '\\' .. c
  end)
  return s
end

-- 返回 page_count, file_count, field；未开启高亮时返回 nil
function M.highlight_counts()
  if not hl_enabled() then return nil end
  local pat = current_pat()
  if not pat then return nil end

  local buf = vim.api.nvim_get_current_buf()
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local last = vim.api.nvim_buf_line_count(buf)
  local top = vim.fn.line('w0')
  local bot = math.min(vim.fn.line('w$'), last)

  local file_key = table.concat({ buf, tick, pat }, '\1')
  local file_count
  if hl_count_file and hl_count_file.key == file_key then
    file_count = hl_count_file.n
  else
    file_count = count_matches_in_range(buf, pat, 1, last)
    hl_count_file = { key = file_key, n = file_count }
  end

  local page_key = file_key .. '\1' .. top .. '\1' .. bot
  local page_count
  if hl_count_page and hl_count_page.key == page_key then
    page_count = hl_count_page.n
  else
    page_count = count_matches_in_range(buf, pat, top, bot)
    hl_count_page = { key = page_key, n = page_count }
  end

  return page_count, file_count, display_field(pat)
end

return M





-- ══════════════════════════════════════════════════════════════════════
-- 工具工作原理与功能说明
-- ══════════════════════════════════════════════════════════════════════
-- 这是一个「空格驱动的字段跳转（空格跳转）」模块，注册的映射有：
--   ␣(空格) / b / [N]<CR> / G / gg / L / H / J / K / n / N；n 模式 / 搜索高亮（extmark）
--
-- ── 核心概念 ──────────────────────────────────────────────
-- · 字段：由当前 pattern 在文本中匹配到的一段区间。用户输入一律先经
--   to_vimpat() 做字面量转义（元字符加反斜杠、\X 还原为字面 X）并按 smartcase
--   加 \c / \C 前缀（全小写忽略大小写，含大写严格匹配），保证按字面匹配而不是当
--   正则用。
-- · pattern 存储：统一写入 @/ 寄存器（搜索栈），并同步登记到模块内
--   last_pat 变量；即使 @/ 被其他操作覆盖，L/H/J/K 仍能按 last_pat 续跳。
-- · 匹配区间一律用字节坐标 [start, end)（0 基列），与 Vim 光标列一致，
--   避免中文等多字节字符的字节/字符索引错位。
-- · 高亮统一复用 Search 高亮组，视觉上与原生搜索一致；字段高亮 100ms
--   后自动清除（hl_flash 用代际计数防止旧延迟误清新高亮）。
--
-- ── 各映射工作原理 ────────────────────────────────────
-- 1) ␣(空格) → command()：空格跳转（直接输入 1-2 个非空白字符，不包 '）
--    · 输入期间挂 CmdlineChanged 实时预览（preview()）：
--      · 1 或 2 个字符 → 跳转模式：只在「按 ␣ 时」的固定页范围（S.page_top/page_bot，
--        即当时的 w0..w$）内实时跳到离光标最近的匹配，不压 jumplist、光标落位；
--        只在本页匹配，不会全局匹配；
--      · 按空格 → 确认：立刻跳到最近匹配并收尾（空格另作处理，不进入 pattern）。
--    · 恰好 2 个字符：preview() 立即收尾（自动按 <CR>，cmdline 光标消失），
--      进入 label_stage()：页内其余匹配处盖标签（a-z→A-Z→0-9→标点，粉色底黑字）：
--      字段后有字符则覆盖它；字段在行尾（如 `};`）则 inline 紧贴行尾（均在字段后第 1 个位置）；
--      按标签字符 → 跳到对应字段；<CR> → 确认最近匹配；其他非标签字符 → 取消并回到原位；
--      Esc/C-c → 取消整次跳转（还原）。最近匹配无需标签：光标已在上面。
--    · 1 个字符：不画标签、不显示高亮。
--    · 实时高亮的原理：setreg('/', pat) + hlsearch=true 之后必须显式
--      redraw（schedule 延到命令行光标稳定后再刷），否则屏幕不刷新。
--    · 收尾：光标停在 preview 的落点（最近匹配或标签目标）；跳转起点
--      （按 ␣ 时的位置）压入跳转栈（n/N 可往返），跳转模式结束不留高亮
--      （nohlsearch）；Esc/空输入则还原 @/、hlsearch 与视图；
--      Esc 放弃选区退回普通模式。
--
-- 2) L / H → jump_dir() → search_next_line()：当前页内字段顺序跳转
--    · 先在当前行内按方向找下一/上一匹配；行内没有则跨行，取下方/上方
--      第一个含匹配的行（L 取该行首字段，H 取该行末字段）；页首尾回绕
--      遵循 wrapscan；不穿透当前页（w0..w$）。
--    · 跳转后 hl_line_matches() 高亮目标行全部匹配（100ms 自动清除）。
--
-- 3) J / K → jump_vert() → jump_vertical()：当前页内纵向字段跳转
--    · 范围 w0..w$：沿方向逐行找第一个含匹配的行，落在与当前
--      字段列最接近的匹配上（光标在匹配上时以其起始列对齐）；越出
--      页顶/页底回绕到另一侧，一圈（页内行数 n 次）内必覆盖全部。
--    · 跳转后 hl_line_matches() 高亮目标行全部匹配（100ms 自动清除）。
--
-- 4b) [N]<CR> → quick_collect() → quick_jump_page()：页内快跳（限当前页）
--    · 触发：在 n/v 模式按 `数字`（可连按多位）再按 <CR> 确认 ——
--      `1<CR>` 跳到本页（w0..w$）离光标最近的 `1`，范围与 ␣ 跳转模式一致。
--    · 输入期用阻塞 getcharstr 逐键收集，<CR> 确认、Esc/C-c 取消；若按下
--      不可收集的键，则把已收集字符 + 该键原样交还 Vim（feedkeys 前置插入
--      保序），若该序列是 leader / [ ] 等前缀映射则整段走映射，保证原生
--      语义（含 [N]j / [N]G 的计数）不被破坏。
--    · `,` `.` 是前缀（`<` `>` 本身不触发快跳）：,,→< ,<→<< ..→> .>→>>。
--    · 落点用 nearest_in_page()（与 ␣ 跳转模式同一套语义），跳完
--      hl_page_matches() flash 本页全部匹配，pattern 写入 @/ + last_pat；
--      跳转起点压入跳转栈（n/N 可返回）。
--    · 触发键归属：数字若被后加载的单键映射覆盖，n 模式会静默失效。
--      VimEnter 自检会 notify 出来，也可手动 :lua require('space_jump').check_quick_maps()。
--
-- 4c) G / gg → native_jump()：原生跳转也记栈
--    · G（n/x 模式）：原生「末行 / 第 [count] 行」；gg（n/v 模式）：原生「首行 /
--      第 [count] 行」。落点、折叠、计数、jumplist、可视模式选区扩展全部
--      保持原生，只在光标真的移动后把起点压入跳转栈（与 ␣ 跳转共用同一套
--      n/N 往返栈）。
--    · gg 是单独的 n/v 模式映射（直接调 native_jump('gg')），G 是 n/x 模式映射，
--      两者落点与压栈行为一致。
--    · 计数从 v:count 拼回原生序列（如 20G / 20gg），所以带计数的跳转
--      也按原生落点落位并被记栈。
--
-- 4d) b → normal! V + command()：可视行模式 + 空格跳转
--    · n 模式下按 `b`：先用 normal! V 选中当前行，再直接调
--      command() 跑 ␣ 跳转流程，跳完用 gv 恢复选区、光标落到跳转目标，
--      所以「锚点行 → 落点」整段保持选中，可直接 d / c / y / > 等操作。
--    · 用 normal! V + 直接调 command() 是为了绕开映射解析：paste.lua 把 n
--      模式的 V 绑成了粘贴，字符串 RHS 'V ' 一 remap 就会变成粘贴。
--    · 不支持计数：数字键已被 4b) 的页内快跳收集器截走。
--
-- 5) n / N：跳转历史栈（替代原来的单 prev 两点往返）
--    · 只记「起点」不记落点，记录为 {buffer, 行, 列, 窗口 id}；back 栈供 N 更早，
--      fwd 栈供 n 更新。新跳转丢弃 fwd 前进分支（与 <C-o><C-i> 一致）。
--    · 每个 tabpage 共享一份栈：同一 tab 内多个窗口之间 n/N 可往返；
--      跳转时先切回记录所在窗口再恢复 buffer/光标；窗口已关闭则退回当前窗口。
--      新 tab 首次访问为空；tab 关闭时其栈被清理。
--    · 例：依次 1→3→4→6 后 back = [1,3,4]；N 依次回到 4、3、1（同时把
--      6、4、3 压入 fwd），到底后 N 空操作；n 再沿 3、4、6 前进。
--    · 边界（栈空 / 走到底）一律空操作，不触发原生 n/N。
--    · ␣ 跳转、[N]<CR> 快跳、fk / fj 函数/类跳转、原生 G / gg 都会记录起点；起点与当前
--      光标相同（没有真正移动）时不压栈。
--    · 调试：:SpaceJumpStack 打印当前窗口的 back/fwd 栈与最近压栈事件（操作名 + 位置）。
--
-- 7) <leader>h → hl_on()：点亮搜索栈高亮
--    · 若最近一次 / 搜索使用新的 extmark 高亮，则重新应用它（并恢复 @/）；
--      否则回退原生 hlsearch：设 hlsearch=true + v:hlsearch=1 + redraw，
--      把 @/ 里已有的 pattern 高亮出来；只点亮、不覆盖 @/。
--
-- 8) n 模式 / → 字面量搜索 / 包裹范围高亮（新 extmark 高亮方式）
--    · 不覆盖原生 /；监听 CmdlineEnter/Changed/Leave：输入期间实时用 extmark
--      （Search 组）预览，CmdlineLeave 用 setcmdline() 把输入转成字面量 pattern
--      （to_vimpat 转义 + smartcase），原生搜索只负责写 @/，随后恢复光标 / 视图
--      （只高亮、不移动光标）；完成后 nohlsearch 抑制原生高亮，高亮完全由
--      extmark 接管；Esc 取消恢复之前的高亮。
--    · 参数约定（WRAP_CHARS 见 big_alter.lua:18，全为左侧包裹字符）：
--        {ch}（如 ( / { / "）→ 高亮所有配对 in 范围（不含包裹符）
--        o{ch}（如 o( / o{）    → 高亮所有配对 out 范围（含包裹符）
--        其它                    → 按字面量匹配高亮整个当前文件
--
-- ── 关键设计点 ──────────────────────────────────────────────
-- · 字段跳转不压 jumplist：只用 nvim_win_set_cursor 移动，适合在数据块
--   里快速扫字段而不污染 Ctrl-O 历史。
-- · 所有屏幕更新都配显式 redraw：setreg/hlsearch 等变更本身不触发重绘。
-- · 高亮统一用 Search 组，与原生搜索视觉一致；临时高亮 100ms 后自清。
-- · L/H/J/K 与 [N]<CR> 在 n、v 模式下共用同一套映射，可视模式下同样可用。
