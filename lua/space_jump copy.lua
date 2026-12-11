-- ~/.config/nvim/lua/space_jump.lua
-- ␣(空格)：跳转 / 搜索 —— 从 small_alter.lua 独立出来的模块
-- 注册映射：␣ / g[ch] / [N]␣ / L / H / J / K / n / N / gg / G / [N]j / [N]k / [N]l；CmdlineChanged 实时预览 autocmd

-- ===== ␣(空格)：跳转 / 搜索 =====
--   ␣   ：跳转/搜索模式；输入框预填一个 '，光标停在 ' 之后
--         · 'pattern'          页内跳到离光标最近的匹配（不压 jumplist）
--         · 'pattern' s        搜索模式：字面量匹配 + 全局高亮，不动光标（等价原 /）
--         · 'pattern' [N]j/[N]k/[N]l → 先跳到最近匹配，再向下/向上 N 行 / 跳到绝对第 N 行
--                               （数字必须显式给出）；敲全参数即实时跳转；目标行须仍含
--                               该字段，否则参数无效（警告且不移动）
--         · 'pattern' h/j/k/l... → 从最近匹配起按普通模式 H/J/K/L 的字段跳转逐字符
--                               重放，可连写（如 jjkk）；每敲一个字符即实时跳转。moves 放在末尾
--         · v 模式 'pattern' r/c/rr/f/x/d [h/j/k/l...] → 先跳到匹配（再按末尾 moves 逐字段
--                               移动、选区扩展），再对选区：替换/复制/重写/查找/剪切/删除
--         · v 模式 'pattern' [ { ( < " ' [h/j/k/l...] → 包裹选区（成对包裹字符）
--         · v 模式 'pattern' <包裹字符> <字段> [h/j/k/l...] → 包裹并前插字段
--                               （例 'foo' ( get → get(foo)；字段可含空格，moves 写在最末）
--   仅匹配单引号内的 pattern（参数隔离），引号后可跟 s 搜索参数、[N]j/k/l 行跳转参数、
--   末尾 h/j/k/l 字段移动串（v 模式操作参数写在最前）
--   输入走 vim.fn.input()；实时高亮/跳转挂 CmdlineChanged
--   输入框收尾：<Esc>/<C-c> 一步退到普通模式（放弃选区）；<S-Esc> 只退到可视模式（保留选区）
--   ␣ / g[ch] / [N]␣ 跳完不压跳转栈（n/N 只管 [N]j/[N]k/[N]l、gg/G、gj/gk 这类移动）
--   L/H   ：左右字段跳转（限当前行）；J/K：纵向字段跳转（限当前页，可回绕）
--           命令框内可用小写 h/j/k/l 直接复现这组跳转
local map = vim.keymap.set
local META = '[%.%*%[%]\\%^%$~/]'

local M = {}   -- 对外暴露的调试接口（require 时返回）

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

-- text 行内，col 所在匹配的字节区间 [s, e)（不在任何匹配上返回 nil）
local function match_in_text(text, pat, col)
  local from = 0
  while from <= #text do
    local m = vim.fn.matchstrpos(text, pat, from)
    if m[2] < 0 then return nil end
    if col >= m[2] and col < m[3] then return m[2], m[3] end
    if m[2] > col then return nil end
    from = m[2] + 1
  end
end

-- 光标所在匹配的字节区间 [s, e)
local function match_at_cursor(pat)
  return match_in_text(vim.api.nvim_get_current_line(), pat,
    vim.api.nvim_win_get_cursor(0)[2])
end

-- 页内离参照点 ref 最近的匹配：{行, 列0基} 或 nil
-- ref 落在某匹配里时优先跳到别的匹配；本页只有这一个才停在它上面
local function nearest_in_page(pat, ref)
  ref = ref or vim.api.nvim_win_get_cursor(0)
  local best, best_d, ref_hit
  for r = vim.fn.line('w0'), vim.fn.line('w$') do
    local line = vim.api.nvim_buf_get_lines(0, r - 1, r, false)[1] or ''
    local from = 0
    while from <= #line do
      local ok, m = pcall(vim.fn.matchstrpos, line, pat, from)
      if not ok or m[2] < 0 then break end
      local inside = (r == ref[1] and ref[2] >= m[2] and ref[2] < m[3])
      if inside then
        ref_hit = { r, m[2] }
      else
        local d = math.abs(r - ref[1]) * 1000000 + math.abs(m[2] - ref[2])
        if not best_d or d < best_d then best, best_d = { r, m[2] }, d end
      end
      from = m[2] + 1
    end
  end
  return best or ref_hit
end

-- 字段高亮：对齐搜索模式风，Search 高亮组，100ms 后自动清除
local hl_ns = vim.api.nvim_create_namespace('JumpLineHL')
local hl_gen = 0
local function hl_flash(buf, ranges)   -- ranges: {行(1基), 起始列, 结束列}[]
  if not ranges or #ranges == 0 then return end
  hl_gen = hl_gen + 1
  local gen = hl_gen
  vim.api.nvim_buf_clear_namespace(buf, hl_ns, 0, -1)
  for _, r in ipairs(ranges) do
    vim.api.nvim_buf_add_highlight(buf, hl_ns, 'Search', r[1] - 1, r[2], r[3])
  end
  vim.defer_fn(function()
    if gen == hl_gen then          -- 旧一次的延迟清除不误清新一次的高亮
      pcall(vim.api.nvim_buf_clear_namespace, buf, hl_ns, 0, -1)
    end
  end, 100)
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
      local ok, m = pcall(vim.fn.matchstrpos, text, pat, from)
      if not ok or m[2] < 0 then break end
      out[#out + 1] = { r, m[2], m[3] }
      from = m[2] + 1
    end
  end
  hl_flash(buf, out)
end

-- 收集 text 里 pat 的全部匹配区间 {起始列, 结束列}（0 基字节，右开）
-- 行内 L/H（search_next_line）与快跳（quick_jump）共用
local function scan_line(text, pat)
  local out, from = {}, 0
  while from <= #text do
    local ok, m = pcall(vim.fn.matchstrpos, text, pat, from)
    if not ok or m[2] < 0 then break end
    out[#out + 1] = { m[2], m[3] }
    from = m[2] + 1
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

-- 行内 L/H：在当前行内循环匹配（跳转模式）；回绕遵循 wrapscan
local function search_next_line(dir, pat)
  local cur = vim.api.nvim_win_get_cursor(0)
  local line = cur[1]
  local text = vim.api.nvim_buf_get_lines(0, line - 1, line, false)[1] or ''
  local target = next_col_in_line(text, pat, cur[2], dir)
  if not target then return false end
  vim.api.nvim_win_set_cursor(0, { line, target })
  hl_line_matches(line, scan_line(text, pat))   -- ★ 高亮本行匹配到的字段（100ms）
  return true
end

-- ── 实时预览 ────────────────────────────────────────────────
local last_pat = nil
local S = nil

-- ── 跳转历史栈（n / N 往返）──────────────────────────────────
-- 只记录「跳转起点」，不记录落点；每条记录为 {buffer, 行(1 基), 列(0 基)}。
--   back：更早方向（N 取栈顶）    fwd：更新方向（n 取栈顶）
-- 每次跳转把起点压入 back 并清空 fwd；N 从 back 弹到 fwd，n 从 fwd 弹回 back。
-- 边界（栈空 / 走到底）一律空操作，不触发原生 n/N。
local back, fwd = {}, {}
local JMAX = 200

local function cur_pos()
  local c = vim.api.nvim_win_get_cursor(0)
  return { vim.api.nvim_get_current_buf(), c[1], c[2] }
end

local function same_pos(a, b)
  return a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
end

-- 压入回退栈（与栈顶相同则不重复）
local push_log = {}      -- 最近压栈事件：{ {src=操作名, pos=位置}, ... }

local function log_push(src, pos)
  push_log[#push_log + 1] = { src = src, pos = pos }
  if #push_log > 50 then table.remove(push_log, 1) end
end

-- 压入回退栈（与栈顶相同则不重复）；返回是否真的入栈
local function push_back(pos, src)
  if #back > 0 and same_pos(back[#back], pos) then return false end
  back[#back + 1] = pos
  if #back > JMAX then table.remove(back, 1) end
  if src then log_push(src, pos) end
  return true
end

-- 一次跳转：把起点压入 back，落点不入栈；新跳转丢弃前进分支。
-- 起点与当前光标相同（本次没有真正移动）时不压栈。
local function record_jump(origin, src)
  if not origin or same_pos(origin, cur_pos()) then return end
  push_back(origin, src)
  fwd = {}
end

-- 跳到某位置（可跨 buffer；条目失效则返回 false，无副作用）
local function goto_hist(pos)
  if not vim.api.nvim_buf_is_valid(pos[1]) then return false end
  if vim.api.nvim_get_current_buf() ~= pos[1] then
    if not pcall(vim.api.nvim_win_set_buf, 0, pos[1]) then return false end
  end
  local row = math.max(1, math.min(pos[2], vim.api.nvim_buf_line_count(pos[1])))
  local text = vim.api.nvim_buf_get_lines(pos[1], row - 1, row, false)[1] or ''
  local col = math.max(0, math.min(pos[3], #text > 0 and #text - 1 or 0))
  pcall(vim.api.nvim_win_set_cursor, 0, { row, col })
  return true
end

-- dir = -1 更早(N) / +1 更新(n)；该方向没有可用记录时什么也不做
local function hist_goto(dir)
  local src = (dir < 0) and back or fwd
  while #src > 0 do
    local target = src[#src]
    local cur = cur_pos()
    if goto_hist(target) then
      src[#src] = nil                            -- 弹出
      local dst = (dir < 0) and fwd or back
      dst[#dst + 1] = cur
      if #dst > JMAX then table.remove(dst, 1) end
      return
    end
    src[#src] = nil                              -- 丢弃失效条目
  end
end

-- ── 调试：查看当前跳转栈 ──────────────────────────────────
local function fmt_pos(p)
  return string.format('%d:%d', p[2], p[3])
end

local function fmt_stack(t)
  local out = {}
  for i, p in ipairs(t) do out[i] = fmt_pos(p) end
  return '[' .. table.concat(out, ' ') .. ']'
end

-- 返回当前栈：{ back = {...}, fwd = {...} }
function M.jump_stack()
  return { back = back, fwd = fwd }
end

-- 供外部模块（如 keymaps.lua 的 gj/gk）记录跳转起点。
-- origin 由调用方在移动前用 M.cursor_pos() 取，移动后再调用本函数。
function M.cursor_pos()
  return cur_pos()
end

function M.record_origin(origin, src)
  record_jump(origin, src or '其它跳转')
end

-- 打印当前栈 + 会压栈的操作清单
function M.print_stack()
  local function fmt_log()
    if #push_log == 0 then return '(无)' end
    local out = {}
    for _, e in ipairs(push_log) do
      out[#out + 1] = e.src .. ' ' .. fmt_pos(e.pos)
    end
    return table.concat(out, ' | ')
  end
  local lines = {
    'back(N 更早): ' .. fmt_stack(back),
    'fwd (n 更新): ' .. fmt_stack(fwd),
    '最近压栈    : ' .. fmt_log(),
    '压栈操作    : [N]j [N]k [N]l | gg G | gj gk  （n/v 均可，起点≠光标时压入；␣ / g[ch] / [N]␣ 永不压栈）',
  }
  for _, l in ipairs(lines) do
    vim.api.nvim_echo({ { l, 'Normal' } }, true, {})
  end
end

vim.api.nvim_create_user_command('SpaceJumpStack', function()
  M.print_stack()
end, { desc = '打印 space_jump 跳转栈（back/fwd）' })

local function wrap_flag()
  return vim.o.wrapscan and 'w' or 'W'
end
-- 正则能否编译（打字中途会出现 `.*\{` 这类半截正则）
local function pat_ok(pat)
  return pat ~= '' and (pcall(vim.regex, pat))
end

-- ── 'pattern' 后的纵向行跳转参数：[N]j / [N]k / [N]l ──────
--   j：从当前行向下 N 行（与原生 j 同向）；k：向上 N 行；l：跳到绝对第 N 行
--   N 必须显式给出：无数字的裸 j/k/l 让位给字段移动串（见 parse_move）。
--   返回 (字母, N) 或 nil。
--   注意：base 行是 preview() 把光标移到「最近的 pattern 匹配」之后的行。
local function parse_line_jump(suffix)
  local digits, letter = (suffix or ''):match('^%s*(%d+)%s*([jkl])%s*$')
  if not letter then return nil end
  local n = tonumber(digits)
  if letter == 'l' and n < 1 then return nil end
  return letter, n
end

-- 引号后的参数按空白切分（如 "c jj" → { "c", "jj" }）
local function suffix_tokens(suffix)
  local t = {}
  for w in (suffix or ''):gmatch('%S+') do t[#t + 1] = w end
  return t
end

-- h/j/k/l 字段移动串（等价普通模式 H/J/K/L），可连写（如 jjkk）
local MOVE_CH = { h = true, j = true, k = true, l = true }
local function is_move(s)
  if not s or s == '' then return false end
  for i = 1, #s do
    if not MOVE_CH[s:sub(i, i)] then return false end
  end
  return true
end

-- 从参数串里取移动串：只认末尾参数（操作参数在前，moves 放在末尾才生效）
local function parse_move(tokens)
  local last = tokens[#tokens]
  if last and is_move(last) then return last end
  return nil
end

-- ── 操作参数（仅可视模式）────────────────────────────────────
--   OP_SIMPLE：对选区做替换/复制/重写/查找/剪切/删除（0 个附加参数）
--   WRAP_PAIRS：包裹字符，左字符 → 右字符（未登记的两边用同一个）
--   包裹字符后可跟一个可选字段（取到 moves 之前，可含空格）：
--     如 `'foo' ( get` → get(foo)；不跟字段 → 只包裹
local OP_SIMPLE = {
  r = '替换', c = '复制', rr = '覆盖', f = '查找', x = '剪切', d = '删除',
}
local WRAP_PAIRS = {
  ['('] = ')', ['['] = ']', ['{'] = '}', ['<'] = '>',
  ['"'] = '"', ["'"] = "'",
}
local WRAP_NAME = {
  ['('] = '圆括号包裹', ['['] = '方括号包裹', ['{'] = '花括号包裹',
  ['<'] = '尖括号包裹', ['"'] = '双引号包裹', ["'"] = '单引号包裹',
}
local WRAP_FIELD_NAME = '包裹并前插字段'

-- 解析从 tokens[i] 开始、到 tokens[j] 为止的操作参数。返回：
--   { kind = 'r'|'c'|'rr'|'f'|'x'|'d', label }                  简单操作
--   { kind = 'wrap', open, close, prefix, label }               包裹
--     prefix 为包裹字符之后、moves 之前的全部 token（拼回一个字段），空串表示只包裹
--   nil                                                         不是操作参数
local function parse_op_args(tokens, i, j)
  local t = tokens[i]
  if not t then return nil end
  j = j or #tokens
  if OP_SIMPLE[t] then return { kind = t, label = OP_SIMPLE[t] } end
  if WRAP_PAIRS[t] then
    local prefix = table.concat(tokens, ' ', i + 1, j)    -- 包裹字符之后、moves 之前全是字段（可空）
    return {
      kind   = 'wrap',
      open   = t,
      close  = WRAP_PAIRS[t],
      prefix = prefix,
      label  = prefix ~= '' and WRAP_FIELD_NAME or WRAP_NAME[t],
    }
  end
  return nil
end

-- 后缀是否已是一段「完整」的参数（用于挑收尾引号；打字中途的半截参数不算）
local function suffix_complete(sfx)
  local t = suffix_tokens(sfx)
  if #t == 0 then return true end
  if is_move(t[#t]) then return true end                -- moves 在末尾：其前为操作参数/字段
  if #t == 1 then                                       -- 单个参数
    if t[1] == 's' then return true end                 -- 搜索模式
    if parse_line_jump(t[1]) then return true end       -- [N]j/[N]k/[N]l
    if OP_SIMPLE[t[1]] then return true end             -- 简单操作（moves 可省略）
    if WRAP_PAIRS[t[1]] then return true end            -- 包裹字符（字段可选）
    return false
  end
  if WRAP_PAIRS[t[1]] then return true end              -- 包裹字符后的字段：任意 token 都算完整
  return false
end

-- 拆分输入：'pattern' 与后缀。
--   pattern 里可以含 '，参数里也可以含 '（如 ( ' x 字段），所以收尾引号不能简单取
--   贪婪结果：从左往右找第一个「后缀能完整解析」的 ' 作收尾；都解析不了才退回
--   最后一个 '（收尾引号还没打出来时，把 ' 之后整段当 pattern）。
local function split_raw(raw)
  if raw:sub(1, 1) ~= "'" then return '', '' end
  local fallback, from = nil, 2
  while true do
    local q = raw:find("'", from, true)
    if not q then break end
    fallback = q
    local sfx = raw:sub(q + 1)
    if suffix_complete(sfx) then
      return raw:sub(2, q - 1), (sfx:gsub('^%s+', ''))
    end
    from = q + 1
  end
  if fallback then
    return raw:sub(2, fallback - 1), (raw:sub(fallback + 1):gsub('^%s+', ''))
  end
  return raw:sub(2), ''                                -- 收尾引号还没打出来
end

-- 单行内离 col 最近的匹配起始列（0 基字节）；无匹配返回 nil
local function nearest_match_col(line, pat, col)
  local best, best_d
  for _, r in ipairs(scan_line(line, pat)) do
    local d = math.abs(r[1] - col)
    if not best_d or d < best_d then best, best_d = r[1], d end
  end
  return best
end

-- 纵向字段跳转的纯计算（J/K 核心）：从 pos[1] 行沿 dir 在页 [top, bot] 内
-- 找第一个含匹配的行，落在与该字段列最接近的匹配上（可回绕）。
-- pos 为 {行, 列(匹配起始)}；返回终点 {行, 列}, 途经的匹配区间 ranges。
local function vertical_target(pos, dir, pat, top, bot)
  local base_col = pos[2]
  local n = bot - top + 1                     -- 页内行数，一圈内覆盖全部
  local ranges = {}
  local row = pos[1] + dir
  for _ = 1, n do
    if row > bot then row = top end           -- 越出页底 → 回绕到页顶
    if row < top then row = bot end           -- 越出页顶 → 回绕到页底
    local text = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
    local best, best_d
    for _, m in ipairs(scan_line(text, pat)) do
      ranges[#ranges + 1] = { row, m[1], m[2] }
      local d = math.abs(m[1] - base_col)
      if not best_d or d < best_d then best, best_d = m[1], d end
    end
    if best then return { row, best }, ranges end
    row = row + dir
  end
  return nil, ranges
end

-- 重放一串字段移动字符（h/j/k/l ↔ 普通模式 H/J/K/L），返回终点 {行, 列}
local function apply_moves(base, moves, pat, top, bot)
  local pos = { base[1], base[2] }
  for i = 1, #moves do
    local ch = moves:sub(i, i)
    local np
    if ch == 'h' or ch == 'l' then             -- 左右：限当前行内循环
      local text = vim.api.nvim_buf_get_lines(0, pos[1] - 1, pos[1], false)[1] or ''
      local col = next_col_in_line(text, pat, pos[2], ch == 'l' and 1 or -1)
      if col then np = { pos[1], col } end
    else                                      -- 上下：限当前页，可回绕
      np = vertical_target(pos, ch == 'j' and 1 or -1, pat, top, bot)
    end
    if np then pos = np end                   -- 该方向无可跳字段：原地不动
  end
  return pos
end

-- 把 @/、hlsearch、光标更新到当前输入；返回 (模式, 用于提示的 pattern)
local function preview(raw)
  if not S then return end

  --------------------------------------------------------------------
  -- ' ：仅匹配单引号内的 pattern；引号后 s 为搜索模式
  --------------------------------------------------------------------
  -- 拆分： 'pattern' 后缀   —— 单引号内的才是 pattern，引号后的才是参数
  -- 收尾引号由 split_raw() 按「后缀能否完整解析」挑选，pattern 与参数都能含 '
  local pattern, suffix = split_raw(raw)

  -- s 后缀 → 搜索模式（等价原 /：字面量匹配 + 全局高亮，不动光标）
  if suffix:match('^s%s*$') then
    local pat = to_vimpat(pattern)
    if pat == '' then
      vim.fn.setreg('/', S.old_pat); vim.cmd('nohlsearch')
      vim.api.nvim_win_set_cursor(0, S.origin); S.found = false
      return 'hl', ''
    end
    vim.fn.setreg('/', pat)
    vim.o.hlsearch = true
    vim.api.nvim_win_set_cursor(0, S.origin)
    S.found = vim.fn.search(pat, 'n' .. wrap_flag()) ~= 0
    return 'hl', pat
  end

  -- 形式： 'pattern' → 页内跳到最近；不压 jumplist
  local pat = to_vimpat(pattern)                        -- ★ 字面量转义
  if pat == '' then
    vim.fn.setreg('/', S.old_pat); vim.cmd('nohlsearch')
    vim.api.nvim_win_set_cursor(0, S.origin); S.found = false
    return 'jump', ''
  end
  vim.fn.setreg('/', pat)
  vim.o.hlsearch = true
  -- 基准 = 离 origin 最近的匹配。实时跳转会把窗口滚走，w0/w$ 随之变化，
  -- 再算 nearest_in_page 会漂移；同一 pattern 下缓存基准与页范围以保证稳定。
  local t
  if S.base and S.base_pat == pattern then
    t = S.base
  else
    local top, bot = vim.fn.line('w0'), vim.fn.line('w$')
    t = nearest_in_page(pat, S.origin)
    S.base, S.base_pat = t, pattern
    S.page_top, S.page_bot = top, bot
  end
  S.found = t ~= nil
  if not t then
    vim.api.nvim_win_set_cursor(0, S.origin)
    return 'jump', pat
  end

  local tokens = suffix_tokens(suffix)
  local final  = t

  -- ★ 'pattern' h/j/k/l...：从基准匹配出发，逐字符重放 H/J/K/L 字段跳转。
  --   每敲一个字符 CmdlineChanged 都会重跑本函数；从缓存的基准与页范围重放，
  --   与光标当前落点无关，因此不会像相对跳转那样漂移。
  local moves = parse_move(tokens)
  if moves then
    final = apply_moves(t, moves, pat, S.page_top or vim.fn.line('w0'),
                        S.page_bot or vim.fn.line('w$'))
  else
    -- ★ 输入完整 [N]j/[N]k/[N]l 后实时跳到目标行（目标行须仍含该字段，否则不动）
    local letter, n = parse_line_jump(tokens[1])
    if letter then
      local row
      if letter == 'l' then
        row = n
      elseif letter == 'j' then
        row = t[1] + n
      else
        row = t[1] - n
      end
      local last = vim.api.nvim_buf_line_count(0)
      local col
      if row >= 1 and row <= last then
        local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
        col = nearest_match_col(line, pat, t[2])
      end
      if col then final = { row, col } end
    end
  end
  vim.api.nvim_win_set_cursor(0, final)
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
--   S-Esc     → 只退出输入框，回到可视模式（保留选区）
local prompt_key_ns = vim.api.nvim_create_namespace('SpaceJumpPromptKey')

local function input_with_cancel(prompt)
  local cancel = nil
  vim.on_key(function(key)
    local k = vim.fn.keytrans(key)
    if k == '<Esc>' or k == '<C-C>' then
      cancel = 'normal'
    elseif k == '<S-Esc>' then
      cancel = 'level'
    else
      cancel = nil                     -- 又按了别的键：之前的取消意图作废
    end
  end, prompt_key_ns)
  local ok, raw = pcall(vim.fn.input, { prompt = prompt, default = "'" })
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
    preview(vim.fn.getcmdline())                        -- 边打边预览
    paint_sel(S.sel)                                    -- ★ 选区替身高亮随光标实时重画
    -- 不再同步 :redraw：那时命令行光标可能还没落位，强刷整屏会把终端光标
    -- 先放到旧位置再被命令行拉回，视觉上「跳一下」。推迟到本轮事件之后，
    -- 等命令行光标稳定了再刷新主窗格高亮。
    vim.schedule(function()
      if S then pcall(vim.cmd, 'redraw') end
    end)
  end,
})

-- ── 可视模式：'pattern' 后接操作 ─────────────────────────
--   可视模式下，␣ 先按 pattern 把光标跳到最近的匹配（选区从原锚点扩展到
--   该处），再对「这个可视选区」执行操作。例：`return to_string`，光标在
--   首个 r 上按 v 进入可视，输入 'to_' d → 光标跳到 t，删除选区 `return t`,
--   得到 `o_string`。
--     'pat' r  → 替换：删除选区后进入插入模式（删到行尾时用 a 追加，不左偏）
--     'pat' c  → 复制：选区进无名寄存器，光标不动（等价 v 模式复制）
--     'pat' rr → 重写：删除选区后用无名寄存器内容覆盖（区间精确替换，行尾安全）
--     'pat' f  → 查找：用选区文本做 Telescope 当前文件搜索
--     'pat' x  → 剪切：选区进无名寄存器（等价 v 模式 d）
--     'pat' d  → 删除：选区丢弃到黑洞寄存器（等价 v 模式 "_d）
--     'pat' [  → 包裹：选区外套成对包裹字符，[ ] { } ( ) < > " ' 通用；
--                字符/块选区在首尾各插一次，行选区包裹符各占一行（{ 拼回上一行）
--     'pat' [ <字段> → 包裹并前插字段：字段 + 左包裹符 + 选区 + 右包裹符
--                （例 'foo' ( get → get(foo)；字段可含空格，写在最后）
--   首个参数可紧贴收尾引号（'foo'[ 与 'foo' [ 等价），后续参数仍用空白分隔。
--   参数仅在可视模式生效；普通模式下 'pat' 仍是跳转、'pat' s 仍是搜索，
--   避免把 d/x 之类的字母误当参数而误删。
--   解析见 parse_op_args（上方）；执行见 apply_char_op / apply_sel_op / apply_wrap_op。

-- 取字符区间 [sr,sc] .. [er,ec_end)（ec_end 为字节列，不含）的文本（可能跨行）
local function range_text(sr, sc, er, ec_end)
  local lines = vim.api.nvim_buf_get_text(0, sr - 1, sc, er - 1, ec_end, {})
  return table.concat(lines, '\n')
end

-- 把光标夹到合法列
local function set_start_cursor(row, col)
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
  pcall(vim.api.nvim_win_set_cursor, 0, { row, math.min(col, math.max(#line - 1, 0)) })
end

-- col0 处字符的结束列（0 基字节，不含）：看首字节判断 UTF-8 长度
local function end_col_of_char(line, col0)
  local b = line:byte(col0 + 1)          -- 光标字符的首字节（1 基）
  local n = 1
  if b then
    if b >= 0xF0 then n = 4
    elseif b >= 0xE0 then n = 3
    elseif b >= 0xC0 then n = 2 end
  end
  return math.min(col0 + n, #line)
end

-- 按 'clipboard' 把文本写进系统剪贴板。原生 y/d 会自己同步，但 setreg('"')
-- 只写内部寄存器：unnamedplus 下 p 读 +，于是复制/剪切内容"消失"。
-- 另外个别环境的 provider 对原生 yank 也会静默失败，这里统一补一道。
local function sync_clipboard(text, regtype)
  for w in (vim.o.clipboard or ''):gmatch('[^,]+') do
    local reg = (w == 'unnamedplus' and '+') or (w == 'unnamed' and '*') or nil
    if reg then pcall(vim.fn.setreg, reg, text, regtype) end
  end
end

-- 字符选区（v）上的操作：用 anchor + 目标直接算区间，nvim_buf_set_text 精确替换。
-- 不走 normal! "_dP —— 那样删到行尾时光标会被夹到最后一个字符，P 会插到它前面，
-- 导致 abcdefg; + Result 变成 abcResultd。返回 true 表示已处理。
local function apply_char_op(op, anchor, target)
  local sr, sc, er, ec = anchor[1], anchor[2], target[1], target[2]
  if sr > er or (sr == er and sc > ec) then
    sr, sc, er, ec = er, ec, sr, sc
  end

  -- 末字符可能占多个字节：把结束列扩到该字符的字节末尾（不含）
  local eline = vim.api.nvim_buf_get_lines(0, er - 1, er, false)[1] or ''
  local ec_end = end_col_of_char(eline, ec)

  if op == 'c' then                                   -- 复制：区间文本 → 无名寄存器
    local text = range_text(sr, sc, er, ec_end)
    vim.fn.setreg('"', text, 'v')
    sync_clipboard(text, 'v')
    return true
  end

  if op == 'f' then                                   -- 查找：区间文本 → Telescope
    local text = range_text(sr, sc, er, ec_end)
    text = text:gsub('%s+', ' '):gsub('^%s+', ''):gsub('%s+$', '')
    if text == '' then return false end
    local ok, err = pcall(function()
      require('telescope.builtin').current_buffer_fuzzy_find({ default_text = text })
    end)
    if not ok then vim.notify('Telescope 不可用：' .. tostring(err), vim.log.levels.WARN) end
    return true
  end

  if not vim.bo.modifiable then return false end
  local buf = 0

  if op == 'rr' then                                  -- 重写：区间替换为无名寄存器内容
    local clip = vim.fn.getreg('"')
    if clip == '' then
      vim.notify('无名寄存器为空，无法覆盖', vim.log.levels.WARN)
      return false
    end
    local repl = vim.split(clip, '\n', { plain = true })
    if #repl > 1 and repl[#repl] == '' then table.remove(repl) end
    vim.api.nvim_buf_set_text(buf, sr - 1, sc, er - 1, ec_end, repl)
    local lrow = (#repl == 1) and (sr - 1) or (sr - 1 + #repl - 1)
    local lcol = (#repl == 1) and (sc + #repl[1] - 1) or (#repl[#repl] - 1)
    pcall(vim.api.nvim_win_set_cursor, 0, { lrow + 1, math.max(lcol, 0) })
    return true
  end

  if op == 'x' then                                   -- 剪切：区间文本 → 无名寄存器
    local text = range_text(sr, sc, er, ec_end)
    vim.fn.setreg('"', text, 'v')
    -- 删除寄存器与原生 d 对齐：单行进小删除 -，多行进 1
    vim.fn.setreg((text:find('\n', 1, true) and '1') or '-', text, 'v')
    sync_clipboard(text, 'v')
  end
  vim.api.nvim_buf_set_text(buf, sr - 1, sc, er - 1, ec_end, {})   -- d / x / r 先删除
  if op == 'r' then                                   -- 替换：删后进入插入模式
    local line = vim.api.nvim_buf_get_lines(buf, sr - 1, sr, false)[1] or ''
    if sc >= #line then                               -- 删到行尾：追加（a 语义）
      pcall(vim.api.nvim_win_set_cursor, 0, { sr, math.max(#line - 1, 0) })
      vim.cmd('startinsert!')
    else
      pcall(vim.api.nvim_win_set_cursor, 0, { sr, sc })
      vim.cmd('startinsert')
    end
  else
    set_start_cursor(sr, sc)
  end
  return true
end

-- 对「当前可视选区」执行 op（调用前须已处于可视模式）。返回 true 表示已处理。
-- 仅用于行选区(V) / 块选区，字符选区(v)走 apply_char_op。
local function apply_sel_op(op)
  if op == 'c' then                                   -- 复制：选区进无名寄存器
    local pos = vim.api.nvim_win_get_cursor(0)
    vim.cmd('normal! y')
    sync_clipboard(vim.fn.getreg('"'), vim.fn.getregtype('"'):sub(1, 1))
    pcall(vim.api.nvim_win_set_cursor, 0, pos)          -- 复制后光标回到原处
    return true
  end

  if op == 'f' then                                   -- 查找：选区文本 → Telescope
    local old, oldt = vim.fn.getreg('z'), vim.fn.getregtype('z')
    vim.cmd('normal! "zy')                              -- 借 z 寄存器取选区（顺带退出可视）
    local text = vim.fn.getreg('z')
    vim.fn.setreg('z', old, oldt)
    text = text:gsub('%s+', ' '):gsub('^%s+', ''):gsub('%s+$', '')
    if text == '' then return false end
    local ok, err = pcall(function()
      require('telescope.builtin').current_buffer_fuzzy_find({ default_text = text })
    end)
    if not ok then vim.notify('Telescope 不可用：' .. tostring(err), vim.log.levels.WARN) end
    return true
  end

  if not vim.bo.modifiable then return false end

  if op == 'd' then
    vim.cmd('normal! "_d')                              -- 黑洞删除选区
  elseif op == 'x' then
    vim.cmd('normal! d')                                -- 剪切选区到无名寄存器
    sync_clipboard(vim.fn.getreg('"'), vim.fn.getregtype('"'):sub(1, 1))
  elseif op == 'rr' then
    if vim.fn.getreg('"') == '' then
      vim.notify('无名寄存器为空，无法覆盖', vim.log.levels.WARN)
      return false
    end
    vim.cmd('normal! "_dP')                             -- 选区丢黑洞 + P 覆盖
  elseif op == 'r' then
    vim.cmd('normal! "_d')                              -- 删选区（黑洞），随后进入插入
    vim.cmd('startinsert')
  end
  return true
end

-- 包裹选区。sel = { mode = 'v'|'V'|'\22', anchor = {行,列0} }，target 为跳转后光标。
--   prefix 为空：只包裹。字符/块选区首尾各插一次；行选区包裹符各占一行，
--               缩进跟随首行；`{` 单独成行时拼回上一行（同 keymaps 的 s{）；
--               块选区逐行首尾各插一次。
--   prefix 非空：包裹并前插字段 —— 字段 + 左符 + 选区 + 右符（同 keymaps 的 si_visual；
--               行/块选区只按首尾内联，不逐行、不单独成行）。
-- 返回 true 表示已处理。
local function apply_wrap_op(op, sel, target)
  if not vim.bo.modifiable then return false end
  local buf  = 0
  local mode = (sel and sel.mode) or 'v'
  local a    = (sel and sel.anchor) or target
  local field     = op.prefix or ''
  local open_txt  = field .. op.open
  local close_txt = op.close
  local cur_row, cur_col = target[1], target[2]

  -- 行选区 + 纯包裹（无字段）：包裹符各占一行
  if mode == 'V' and field == '' then
    local r1 = math.min(a[1], cur_row)
    local r2 = math.max(a[1], cur_row)
    local indent = (vim.api.nvim_buf_get_lines(buf, r1 - 1, r1, false)[1] or ''):match('^%s*') or ''
    local old_indent = #indent

    vim.api.nvim_buf_set_lines(buf, r2, r2, false, { indent .. close_txt })
    pcall(vim.cmd, 'undojoin')                          -- 两次插入并进同一撤销块
    vim.api.nvim_buf_set_lines(buf, r1 - 1, r1 - 1, false, { indent .. open_txt })

    local row = cur_row + 1                             -- 首行前插了一行
    if op.open == '{' and r1 > 1 then                    -- 同 s{：单独成行的 { 拼回上一行
      local prev = vim.api.nvim_buf_get_lines(buf, r1 - 2, r1 - 1, false)[1] or ''
      if vim.trim(prev) ~= '' then
        pcall(vim.cmd, 'undojoin')
        vim.api.nvim_buf_set_lines(buf, r1 - 2, r1, false,
          { (prev:gsub('%s+$', '')) .. ' {' })
        row = row - 1
      end
    end
    local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
    local col = math.max(cur_col + #(line:match('^%s*') or '') - old_indent, 0)
    pcall(vim.api.nvim_win_set_cursor, 0, { row, math.min(col, math.max(#line - 1, 0)) })
    return true
  end

  -- 块选区 + 纯包裹：每一行首尾各插一次；带字段则只包首尾两点（同 si_visual）
  if mode == '\22' and field == '' then
    local r1, r2 = math.min(a[1], cur_row), math.max(a[1], cur_row)
    local c1, c2 = math.min(a[2], cur_col), math.max(a[2], cur_col)
    for r = r2, r1, -1 do
      local line = vim.api.nvim_buf_get_lines(buf, r - 1, r, false)[1] or ''
      if c1 <= #line then
        local e = end_col_of_char(line, math.min(c2, math.max(#line - 1, 0)))
        vim.api.nvim_buf_set_text(buf, r - 1, e, r - 1, e, { close_txt })
        pcall(vim.cmd, 'undojoin')
        vim.api.nvim_buf_set_text(buf, r - 1, c1, r - 1, c1, { open_txt })
      end
    end
    local line = vim.api.nvim_buf_get_lines(buf, cur_row - 1, cur_row, false)[1] or ''
    local col  = cur_col + ((cur_col >= c1) and #open_txt or 0)
    pcall(vim.api.nvim_win_set_cursor, 0, { cur_row, math.min(col, math.max(#line - 1, 0)) })
    return true
  end

  -- 字符选区 / 行·块选区 + 带字段：区间首尾各插一次
  local sr, sc, er, ec
  if mode == 'V' then
    sr, er = math.min(a[1], cur_row), math.max(a[1], cur_row)
    sc = 0
    ec = #(vim.api.nvim_buf_get_lines(buf, er - 1, er, false)[1] or '')
  else
    sr, sc, er, ec = a[1], a[2], cur_row, cur_col
    if sr > er or (sr == er and sc > ec) then
      sr, sc, er, ec = er, ec, sr, sc
    end
  end
  local eline = vim.api.nvim_buf_get_lines(buf, er - 1, er, false)[1] or ''
  local e     = end_col_of_char(eline, ec)
  vim.api.nvim_buf_set_text(buf, er - 1, e, er - 1, e, { close_txt })
  pcall(vim.cmd, 'undojoin')
  vim.api.nvim_buf_set_text(buf, sr - 1, sc, sr - 1, sc, { open_txt })

  local col  = cur_col + ((cur_row == sr and cur_col >= sc) and #open_txt or 0)
  local line = vim.api.nvim_buf_get_lines(buf, cur_row - 1, cur_row, false)[1] or ''
  pcall(vim.api.nvim_win_set_cursor, 0, { cur_row, math.min(col, math.max(#line - 1, 0)) })
  return true
end

-- ── 命令入口 ────────────────────────────────────────────────
--   prompt : 提示符（'jump: '）
local function command(prompt)
  local origin  = vim.api.nvim_win_get_cursor(0)
  local view    = vim.fn.winsaveview()
  local old_pat = vim.fn.getreg('/')
  local old_hl  = vim.o.hlsearch
  local old_sm  = vim.o.shortmess

  -- ★ 可视模式: input() 不能在可视态下跑。
  --   nvim 在 input() 期间会自己退出/恢复可视, 这个恢复是「半截」的:
  --   屏幕上已回到 normal, 但下一次按键仍按可视模式映射解析
  --   (keymaps.lua 的 `v → V` 就会把 v 变成可视行模式)。
  --   做法: 进 input() 前先退出可视(gv 状态由 nvim 记住), input() 在 normal 态跑;
  --   结束后用 gv 恢复选区, 再把光标落到跳转目标。Esc 原点沿用原值。
  local was_visual   = in_visual()
  local saved_origin = was_visual and _G.nvim_visual_esc_prev_pos or nil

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

  -- 统一收尾: 恢复选区(+ 可选落到目标) 并还原 Esc 原点
  local function finish(target)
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
    _G.nvim_visual_esc_prev_pos = saved_origin         -- 保留「进入可视前」的原点
  end

  local st = { origin = origin, old_pat = old_pat, found = false, sel = sel }
  S = st
  vim.o.shortmess = old_sm .. 's'
  vim.o.hlsearch  = true

  -- 只预填一个 '（input() 默认把光标留在预填文本之后），pattern 直接跟在其后输入
  local keys = vim.api.nvim_replace_termcodes('<End>', true, false, true)
  vim.api.nvim_feedkeys(keys, 'n', false)
  local raw, cancel = input_with_cancel(prompt)
  S = nil
  vim.o.shortmess = old_sm

  -- ★ 收尾键决定退出层级：
  --   Esc / C-c → 普通模式（放弃选区，光标回到进入可视前）
  --   S-Esc     → 可视模式（只退出输入框，保留选区）
  if cancel then
    vim.fn.setreg('/', old_pat); vim.o.hlsearch = old_hl
    vim.cmd('nohlsearch'); vim.fn.winrestview(view)
    clear_sel(sel)
    if cancel == 'normal' then
      if was_visual then
        pcall(vim.api.nvim_win_set_cursor, 0, saved_origin or origin)
        _G.nvim_visual_esc_prev_pos = nil
      end
      return
    end
    finish(nil)                                         -- S-Esc：回到可视模式
    return
  end

  if raw == '' or raw == "'" or raw == "''" then          -- 回车但没填内容：还原（默认预填的 ' 也算空）
    vim.fn.setreg('/', old_pat); vim.o.hlsearch = old_hl
    vim.cmd('nohlsearch'); vim.fn.winrestview(view)
    finish(nil)
    return
  end
  vim.fn.histadd('/', raw)

  S = st
  local m, pat = preview(raw)                           -- 定位到最终输入
  S = nil

  -- ␣ 跳转只移动光标，不写入跳转栈（back/fwd 只服务 [N]j/[N]k/[N]l、gg/G、gj/gk）

  -- ★ 可视模式的 'pattern' + 操作参数：先跳到匹配，再对选区执行
  local _, sfx = split_raw(raw)
  sfx = sfx or ''
  local tokens = suffix_tokens(sfx)
  local moves  = parse_move(tokens)                     -- h/j/k/l 字段移动串（只在末尾生效）
  -- 可视模式操作参数在最前；moves 在末尾时，操作参数只解析到它之前
  local op_end = moves and (#tokens - 1) or #tokens
  local op     = was_visual and m == 'jump' and parse_op_args(tokens, 1, op_end) or nil
  local jump_letter, jump_n = parse_line_jump(tokens[1]) -- 纵向行跳转参数（n/v 通用）

  if pat == '' then
    vim.fn.setreg('/', old_pat); vim.o.hlsearch = old_hl
    vim.cmd('nohlsearch'); vim.fn.winrestview(view)
    finish(nil)
    return
  end

  if op then                                            -- 可视模式操作：对选区执行
    clear_sel(sel)                                      -- ★ 操作前先撤掉替身高亮
    -- 先还原搜索状态（$ / hlsearch），避免高亮残留
    vim.fn.setreg('/', old_pat); vim.o.hlsearch = old_hl
    vim.cmd('nohlsearch')
    if not st.found then
      local text = split_raw(raw)
      if text == '' then text = raw end
      vim.notify('Pattern not found: ' .. text .. '.', vim.log.levels.WARN)
      return
    end
    -- 当前处于 normal（visual 已在 input 前退出）。用「原锚点 + 跳转目标」直接算区间，
    -- 字符选区精确操作（避免 EOL 光标夹取导致覆盖错位）；行/块选区 native 执行。
    -- 包裹类（[ { ( < " '，可带字段）直接用缓冲区编辑，三种选区统一处理。
    local ok
    if op.kind == 'wrap' then
      ok = apply_wrap_op(op, sel, vim.api.nvim_win_get_cursor(0))
    elseif sel and sel.mode == 'v' then
      ok = apply_char_op(op.kind, sel.anchor, vim.api.nvim_win_get_cursor(0))
    else
      finish(vim.api.nvim_win_get_cursor(0))
      if not in_visual() then
        vim.notify('未能恢复选区，操作已取消', vim.log.levels.WARN)
        return
      end
      ok = apply_sel_op(op.kind)
    end
    if not ok then
      vim.notify('未能对选区执行「' .. op.label .. '」', vim.log.levels.WARN)
    end
    return
  end

  if not st.found then                                  -- 没找到就报警
    local text = split_raw(raw)
    if text == '' then text = raw end
    vim.notify('Pattern not found: ' .. text .. '.', vim.log.levels.WARN)
  end

  -- ★ 'pattern' [N]j/[N]k/[N]l：preview() 已实时把光标跳到目标行；
  --   这里再按 st.base（pattern 最近匹配行）复核一次（幂等）。
  --   目标行仍须含该字段才算有效；否则参数无效，只警告、不移动。
  --   有 h/j/k/l 移动串时由 preview() 重放落点，不用行跳转复核。
  if m == 'jump' and jump_letter and not moves and st.found then
    -- 用 preview() 记下的基准（pattern 最近匹配），避免预览已实时跳转后重复偏移
    local base = st.base or vim.api.nvim_win_get_cursor(0)
    local target
    if jump_letter == 'l' then
      target = jump_n
    elseif jump_letter == 'j' then
      target = base[1] + jump_n                     -- j：向下
    else
      target = base[1] - jump_n                     -- k：向上
    end
    local last = vim.api.nvim_buf_line_count(0)
    local col
    if target >= 1 and target <= last then
      local line = vim.api.nvim_buf_get_lines(0, target - 1, target, false)[1] or ''
      col = nearest_match_col(line, pat, base[2])   -- 落到该行最近的字段上
    end
    if col then
      vim.api.nvim_win_set_cursor(0, { target, col })
    else
      local why = (target < 1 or target > last) and '超出范围' or '没有该字段'
      vim.notify(('第 %d 行%s，参数无效'):format(target, why), vim.log.levels.WARN)
    end
  end

  if m == 'hl' then
    last_pat = pat                                      -- 搜索模式：登记续跳 pattern（/ 全局压入）
  else
    -- 跳转模式：不压 jumplist；把 pattern 压入搜索栈，H/L/J/K 只按当前页字段导航
    if st.found and pat ~= '' then
      last_pat = pat                                    -- 字段跳转的 pattern
      vim.fn.setreg('/', pat)                           -- 压入搜索栈（/ 寄存器）
    else
      vim.fn.setreg('/', old_pat)                       -- 没跳成：还原 / 寄存器
    end
    vim.o.hlsearch = old_hl
    vim.cmd('nohlsearch')                               -- 跳转模式不留高亮
  end
  finish(vim.api.nvim_win_get_cursor(0))
  pcall(vim.cmd, 'redraw')
end

-- 映射
vim.keymap.set({ 'n', 'v' }, ' ', function() command('jump: ') end,
  { desc = "跳转/搜索：'pattern' 页内跳转；'pattern' s 搜索；'pattern' [N]j/[N]k/[N]l 纵向行跳转（目标行须含该字段）；'pattern' h/j/k/l 字段跳转（同 H/J/K/L，可连写）；v 模式 'pattern' r/c/rr/f/x/d [h/j/k/l] 对选区替换/复制/重写/查找/剪切/删除（moves 写在末尾）；[ { ( < \" ' 包裹选区，包裹字符后跟字段则同时前插" })

-- ══════════════════════════════════════════════════════════════════════
-- 快跳：g[ch]（限当前行）/ [数字]␣（限当前页）
-- ══════════════════════════════════════════════════════════════════════
--   · `g` 后跟【一个】特殊字符，立刻跳到本行最近的那处：
--     `g}` → 本行最近的 `}`，`g;` → 本行最近的 `;`，无需再按 ␣。
--     按下的不是特殊字符时，把 `g` + 该键原样交还 Vim，因此 gg / gj /
--     gk / gd / gv 等原生或已映射的 g 序列照常工作。
--   · `[数字]␣`：数字可连按多位，按 ␣ 确认后跳到【当前页】(w0..w$)
--     离光标最近的那处，与 ␣ 命令的跳转模式同范围。
--   · 特殊字符集不再注册单键映射，所以 `!` `@` `#` ... 这些键恢复原生行为，
--     不会再干扰其它映射；代价是 g 后的这些字符优先当跳转使用，个别原生
--     g 命令（g_ g$ g^ g* g# g; g, g@ g& g? g< 等）被让位。
--   · 落点规则与 ␣ 命令的跳转模式一致：取离光标最近的一处（光标所在
--     那处跳过），跳完 flash 高亮全部匹配，pattern 写入 @/（H/L 可续跳）；
--     不压 jumplist，也不压跳转栈（n/N 不带这本账）。
local QUICK = {
  -- g 之后可跳转的特殊字符（可自行增删）。'.' 若作 mapleader 也不影响：
  -- 这里是阻塞读键，不经过映射解析。
  -- 注意：本表不注册单键映射，只在 g 前缀后匹配，故不会覆盖这些键本身。
  chars = { '!', '@', '#', '$', '%', '^', '&', '*', '(', ')', '-', '_', '=',
            '+', '{', '}', '[', ']', ';', ':', "'", '"', ',', '.', '/', '?',
            '\\', '<', '>', ' ' },
  digits = true,      -- 数字 0-9 仍可触发 [N]␣（同时保证 [N]j / [N]G 的计数语义）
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
    last_pat = pat                               -- H/L 可接着这个 pattern 续跳
    vim.fn.setreg('/', pat)
    vim.cmd('nohlsearch')                        -- 跳转模式不留高亮（同 ␣ 命令）
  end
  hl_line_matches(row, ranges)                   -- flash 本行全部匹配（100ms）
end

-- 执行页内快跳（[数字]␣ 用）：范围与 ␣ 命令一致（w0..w$，离光标最近）
local function quick_jump_page(text)
  local pat = to_vimpat(text)
  if pat == '' then return end
  local t = nearest_in_page(pat)
  if not t then
    vim.api.nvim_echo({ { 'no "' .. text .. '" on page', 'WarningMsg' } }, true, {})
    return
  end
  vim.api.nvim_win_set_cursor(0, t)
  last_pat = pat                               -- H/L 可接着这个 pattern 续跳
  vim.fn.setreg('/', pat)
  vim.cmd('nohlsearch')                        -- 跳转模式不留高亮（同 ␣ 命令）
  hl_page_matches(pat)                         -- flash 本页全部匹配（100ms）
end

-- g[ch]：只读一个字符。是特殊字符就立刻本行跳转；否则把 g + 键交还 Vim，
-- 保留 gg / gj / gk / gd 等原生或已映射的 g 序列。
-- 注意：如果 g + 键本身有映射（如 gg / gj），映射引擎会先匹配它，根本不会
-- 进到这里；能进到这里的非特殊字符已无 g+c 映射，故按原生执行即可。
local function quick_g()
  local c
  local ok = pcall(function() c = vim.fn.getcharstr() end)
  if not ok or c == nil or c == '' then return end
  if c == '\27' or c == '\3' then return end          -- Esc / C-c：取消
  if #c == 1 and quick_set[c] then
    quick_jump(c)                                    -- 只吃一个字符，立刻跳
    return
  end
  -- 'n' = 不复映射：避免再次触发本 g 映射；g + 键按原生语义执行
  vim.api.nvim_feedkeys('g' .. c, 'n', false)
end

vim.keymap.set({ 'n', 'v' }, 'g', quick_g,
  { desc = '快跳：g[特殊字符] 跳到本行最近的特殊字符（其它键交还原生 g）' })

local quick_busy = false

local function quick_echo(keys)
  -- 显示翻译后的 pattern（,, 显示为 <，,< 显示为 <<），让按键与目标字段对得上
  vim.api.nvim_echo({ { ' ␣', 'Special' }, { quick_text(keys), 'WarningMsg' } }, false, {})
  pcall(vim.cmd, 'redraw')
  -- redraw 之后终端光标往往被留在消息行（屏幕底行），看起来像“光标跳走了”。
  -- 再单独刷一次光标：消息仍留在底行，caret 回到缓冲区里的真实位置。
  pcall(vim.api.nvim__redraw, { cursor = true, flush = true })
end

-- 触发键已消耗在 first 里；之后阻塞读键，直到 ␣(确认) / Esc(取消) / 其它键(放弃)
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
        return nil, 'abort', 'normal'                 -- Esc / C-c：一键退到普通模式
      end
      if vim.fn.keytrans(c) == '<S-Esc>' then
        return nil, 'abort', 'level'                  -- S-Esc：只退出快跳，留在可视模式
      end
      if c == ' ' then return quick_text(keys), 'ok' end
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
  elseif why == 'abort' and aux == 'normal' and in_visual() then
    -- Esc 一键退到普通模式：放弃选区，光标回到进入可视前的位置
    local pos = _G.nvim_visual_esc_prev_pos
    vim.api.nvim_feedkeys(ESC, 'nx', false)
    if pos then pcall(vim.api.nvim_win_set_cursor, 0, pos) end
    _G.nvim_visual_esc_prev_pos = nil
  end
end

local function quick_map(c, scope)
  vim.keymap.set({ 'n', 'v' }, c, function() quick_collect(c, scope) end,
    { desc = '快跳：' .. c .. '␣ 跳到本' .. (scope == 'page' and '页' or '行') .. '最近的 ' .. c })
end

-- 特殊字符不再注册单键映射（改走 g 前缀），只保留数字触发 [N]␣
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
  local g = vim.fn.maparg('g', 'n', false, true)
  if type(g) ~= 'table' or not (g.desc or ''):find('^快跳：') then
    lost[#lost + 1] = 'g'
  end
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

-- H / L：左右字段跳转（限当前行；整体只在当前页内有效）
local function jump_dir(dir)
  local pat = vim.fn.getreg('/')
  if pat == '' and last_pat then pat = last_pat; vim.fn.setreg('/', pat) end
  if pat == '' then return end
  search_next_line(dir, pat)
end

-- J / K：纵向字段跳转，只限当前页（w0..w$）。沿方向找第一个含匹配的行，
-- 落在与当前字段列最接近的匹配上（优先同列）。核心计算见 vertical_target()。
local function jump_vertical(dir, pat)
  local cur = vim.api.nvim_win_get_cursor(0)
  local s = match_at_cursor(pat)
  if s then cur = { cur[1], s } end          -- 光标在匹配上：以其起始列对齐
  local top, bot = vim.fn.line('w0'), vim.fn.line('w$')
  local target, ranges = vertical_target(cur, dir, pat, top, bot)
  if target then
    vim.api.nvim_win_set_cursor(0, target)
    hl_flash(vim.api.nvim_get_current_buf(), ranges)   -- ★ 一次性高亮整页字段（100ms）
    return true
  end
  return false
end

local function jump_vert(dir)
  local pat = vim.fn.getreg('/')
  if pat == '' and last_pat then pat = last_pat; vim.fn.setreg('/', pat) end
  if pat == '' then return end
  jump_vertical(dir, pat)
end

vim.keymap.set({ 'n', 'v' }, 'L', function() jump_dir(1) end,
  { desc = '向右字段跳转（限当前行/当前页）' })
vim.keymap.set({ 'n', 'v' }, 'H', function() jump_dir(-1) end,
  { desc = '向左字段跳转（限当前行/当前页）' })
vim.keymap.set({ 'n', 'v' }, 'J', function() jump_vert(1) end,
  { desc = '向下纵向字段跳转（限当前页，可回绕）' })
vim.keymap.set({ 'n', 'v' }, 'K', function() jump_vert(-1) end,
  { desc = '向上纵向字段跳转（限当前页，可回绕）' })

-- ===== n / N：跳转历史栈 =====
--   'N' ：跳到更早的起点记录（类似 <C-o>）
--   'n' ：跳到更新的记录（类似 <C-i>）
--   ␣ 命令框 <CR> 确认跳转不压栈；[N]j/[N]k/[N]l 计数移动只把“起点”压入 back
--   每次跳转清空 fwd；N/n 在 back/fwd 间弹栈，栈空/到底时为空操作（禁用原生 n/N）

vim.keymap.set({ 'n', 'v' }, 'N', function() hist_goto(-1) end,
  { desc = '跳到更早的跳转记录（边界为空操作）' })
vim.keymap.set({ 'n', 'v' }, 'n', function() hist_goto(1) end,
  { desc = '跳到更新的跳转记录（边界为空操作）' })

-- ===== [N]j / [N]k / [N]l：带计数时把跳转起点记入栈（n/N 可往返）=====
--   · 普通模式
--       [N]j / [N]k：保持原生相对移动（下/上 N 行），只额外记起点
--       [N]l        ：绝对行跳转，等价 :N（keepjumps，不进 jumplist）
--   · 可视模式
--       [N]j / [N]k：原生向下/向上扩展选区 N 行
--       [N]l        ：原生向右扩展选区 N 列（不套用普通模式的「第 N 行」语义，
--                     以免破坏可视模式下最常用的选几个字符）
--       动作在可视模式下与手动按键选区完全一致（:normal! 不会改写选区），
--       落点后同样把起点记入栈
--   · 无计数      ：完全原生（j/k 上下移一行、l 右移一格），不压栈
--   与 ␣ 命令一致：跳转后按 N/n 即可在历史里往返
local function counted_move(native, absolute)
  return function()
    local n = vim.v.count
    if in_visual() then
      -- 可视模式：不套用普通模式的绝对行语义，只做原生选区扩展并记起点
      if n == 0 then
        -- 无计数：原样交还 Vim（不立即执行，由 Vim 按原生键处理）
        local codes = vim.api.nvim_replace_termcodes(native, true, false, true)
        vim.api.nvim_feedkeys(codes, 'n', false)
        return
      end
      local origin = cur_pos()
      vim.cmd('normal! ' .. n .. native)        -- 原生扩选 N 行 / N 列
      record_jump(origin, '可视计数移动')
      return
    end
    if n == 0 then
      vim.cmd('normal! ' .. native)             -- 无计数：原生移动
      return
    end
    local origin = cur_pos()                    -- 记录返回点（N 可跳回）
    if absolute then
      vim.cmd('keepjumps normal! ' .. n .. 'G')  -- [N]l → 跳到第 N 行（不进 jumplist）
    else
      vim.cmd('normal! ' .. n .. native)         -- [N]j / [N]k → 相对移动 N 行
    end
    record_jump(origin, '计数移动')                -- 只把起点记栈
  end
end

vim.keymap.set({ 'n', 'v' }, 'j', counted_move('j', false),
  { silent = true, desc = '[N]j 下移 N 行（n/v 通用，记入跳转栈，N 可返回）' })
vim.keymap.set({ 'n', 'v' }, 'k', counted_move('k', false),
  { silent = true, desc = '[N]k 上移 N 行（n/v 通用，记入跳转栈，N 可返回）' })
vim.keymap.set({ 'n', 'v' }, 'l', counted_move('l', true),
  { silent = true, desc = 'n：[N]l 跳到第 N 行；v：[N]l 右移 N 列（均记入跳转栈）' })

-- ===== gg / G：原生首/末行跳转，也压入移动起点 =====
--   [N]gg / [N]G 保留原生的行号语义；n / v 模式都可用（可视下照常扩展选区）
local function goto_motion(motion)
  return function()
    local n = vim.v.count
    local origin = cur_pos()
    local keys = (n > 0 and tostring(n) or '') .. motion
    local codes = vim.api.nvim_replace_termcodes(keys, true, false, true)
    vim.api.nvim_feedkeys(codes, 'nx', false)      -- 先执行原生移动
    record_jump(origin, motion)                    -- 移动后再判断/压栈
  end
end

vim.keymap.set({ 'n', 'v' }, 'gg', goto_motion('gg'),
  { desc = '跳到首行（[N]gg 第 N 行），记录起点' })
vim.keymap.set({ 'n', 'v' }, 'G', goto_motion('G'),
  { desc = '跳到末行（[N]G 第 N 行），记录起点' })



-- ===== <leader>h：点亮搜索栈高亮（原生 hlsearch）=====
--   复用 ␣ 命令模式的点亮方式：command() 进入命令模式即 vim.o.hlsearch = true，
--   直接显示出 @/ 搜索栈里的 pattern；这里只点亮、不覆盖 @/（不取光标下单词）
local function hl_on()
  if vim.fn.getreg('/') == '' then return end   -- 搜索栈为空：无高亮可开
  vim.o.hlsearch = true                         -- 复用 command() L249：进入命令模式即点亮
  vim.v.hlsearch = 1                            -- 强制点亮（:nohlsearch 之后也能恢复）
  vim.cmd('redraw')                             -- 选项/变量变更不触发重绘：立即刷新
end

vim.keymap.set({ 'n', 'v' }, '<leader>h', hl_on,
  { desc = '点亮搜索栈高亮（@/ 已有 pattern，不覆盖 @/）' })





--<leader>空格: 进入 visual 模式并进入跳转模式
map('n', 'v', 'v ', { remap = true, desc = '进入 visual 并进入跳转模式' })
--<leader>v: 进入 visual-line 模式并进入跳转模式
--  不用 'V ' 字符串 RHS：字符串需要 remap 才能让 ␣ 命中可视模式的 ␣ 映射，
--  而 remap 会把 RHS 里的 V 也交给 normal 模式映射（paste.lua 把 n 模式的 V 绑成了粘贴）。
--  这里直接 normal! V 进行可视，再直接调 command()，两头都绕开映射解析。
map('n', '<leader>v', function()
  vim.cmd('normal! V')
  command('jump: ')
end, { desc = '进入 visual-line 并进入跳转模式' })

return M





-- ══════════════════════════════════════════════════════════════════════
-- 工具工作原理与功能说明
-- ══════════════════════════════════════════════════════════════════════
-- 这是一个「空格驱动的字段跳转 / 搜索」模块，注册的映射有：
--   ␣(空格) / g[ch] / [N]␣ / L / H / J / K / n / N / gg / G / [N]j / [N]k / [N]l / <leader>h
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
-- ── 各映射工作原理 ──────────────────────────────────────────
-- 1) ␣(空格) → command()：跳转/搜索命令框（input 预填一个 '，光标留在 ' 之后）
--    · 输入期间挂 CmdlineChanged autocmd 实时预览（preview()）：
--      · 'pattern'     → 跳转模式：页内（w0..w$）跳到离光标最近的匹配，
--                        不压 jumplist，光标落位；
--      · 'pattern' s   → 搜索模式：等价原 /，字面量匹配 + 全局高亮，
--                        光标不动。
--      · 'pattern' h/j/k/l... → 字段跳转：从最近匹配起逐字符等价普通模式
--        H/J/K/L（h/l 限当前行、j/k 限当前页可回绕），可连写 jjkk；
--        每敲一个字符实时生效。moves 必须在最末尾；从缓存的基准与页范围重放，
--        不随滚动漂移。
--      · 'pattern' [N]j/[N]k/[N]l → 纵向行跳转：先跳到最近匹配，再向下/
--        向上 N 行 / 跳到绝对第 N 行（数字必须显式给出）；敲全参数即实时
--        跳转；目标行须仍含该字段，否则参数无效。
--      · v 模式 'pattern' r/c/rr/f/x/d [h/j/k/l...] → 先跳到匹配（再按末尾
--        moves 逐字段移动、选区扩展），再对「可视选区」执行操作：r 替换（进入插入）
--        / c 复制 / rr 用无名寄存器覆盖 / f Telescope 查找 / x 剪切 / d 删除。
--      · v 模式 'pattern' [ { ( < " ' [h/j/k/l...] → 对选区加包裹字符：字符/块
--        选区首尾各插一次，行选区包裹符各占一行（{ 拼回上一行，同 s{）。
--      · v 模式 'pattern' <包裹字符> <字段> [h/j/k/l...] → 包裹并前插字段：
--        字段 + 左包裹符 + 选区 + 右包裹符（例 'foo' ( get → get(foo)）。
--        包裹字符与字段都写在同一行命令里，回车即一次完成跳转与包裹。
--        操作参数写在最前，moves 写在最末且仅末尾生效，普通模式仍只跳转。
--    · 实时高亮的原理：setreg('/', pat) + hlsearch=true 之后必须显式
--      redraw（schedule 延到命令行光标稳定后再刷），否则屏幕不刷新。
--    · <CR> 确认：光标停在 preview 的落点，但␣ 跳转**不压跳转栈**；跳转
--      模式结束不留高亮（nohlsearch），搜索模式保留高亮供续跳；Esc/空
--      输入则还原 @/、hlsearch 与视图。可视模式下还会保存/还原原点，
--      保证 Esc 回到进入可视前的位置（input() 会让可视临时退出再恢复）。
--
-- 2) L / H → jump_dir() → search_next_line()：行内左右字段跳转
--    · 只扫光标所在行：列出本行全部匹配（字节区间），光标在某匹配内时
--      以该匹配的结束/起始列作锚点，否则以光标列 ±1 作锚点找下一个；
--      回绕遵循 wrapscan（w 标志）。
--    · 跳转后 hl_line_matches() 高亮本行全部匹配（100ms 自动清除）。
--
-- 3) J / K → jump_vert() → jump_vertical()：页内纵向字段跳转
--    · 只限当前页（w0..w$）：沿方向逐行找第一个含匹配的行，落在与当前
--      字段列最接近的匹配上（光标在匹配上时以其起始列对齐）；越出页顶/
--      页底回绕到另一侧，一圈（页内行数 n 次）内必覆盖全部。
--    · 找落点同时顺手收齐整页匹配区间，落点确定后一次性 hl_flash 高亮
--      整页（省掉 hl_page_matches 的第二次全页扫描）。
--
-- 4) g[ch] → quick_g() → quick_jump()：行内快跳（限当前行）
--    · 触发：在 n/v 模式按 `g` 再按一个特殊字符，立刻跳转，无需 ␣ 确认 ——
--      `g}` 跳到本行最近的 `}`，`g;` 跳到本行最近的 `;`。
--    · 只吃一个字符；按下的不是特殊字符时，把 g + 该键原样交还 Vim（有
--      对应映射则整段走映射，否则原生执行），所以 gg / gj / gk / gd / gv
--      等 g 序列不受影响。Esc/C-c 取消。
--    · 特殊字符集不再注册单键映射，`!` `@` `#` ... 这些键恢复原生行为；
--      代价是 g 后的这些字符优先当跳转，个别原生 g 命令（g_ g$ g^ g* g#
--      g; g, g@ g& g? 等）被让位。
--    · 落点：本行内离光标最近的一处（光标所在那处跳过）；跳完
--      hl_line_matches() flash 本行全部匹配，pattern 写入 @/ + last_pat
--      （H/L 可续跳）；不压 jumplist，也不压跳转栈。
--    · 复用：to_vimpat() 转义、scan_line() 扫本行、hl_line_matches() 高亮。
--
-- 4b) [N]␣ → quick_collect() → quick_jump_page()：页内快跳（限当前页）
--    · 触发：在 n/v 模式按 `数字`（可连按多位）再按 ␣ 确认 ——
--      `1␣` 跳到本页（w0..w$）离光标最近的 `1`，范围与 ␣ 跳转模式一致。
--    · 输入期用阻塞 getcharstr 逐键收集，␣ 确认、Esc/C-c 取消；若按下
--      不可收集的键，则把已收集字符 + 该键原样交还 Vim（feedkeys 前置插入
--      保序），若该序列是 leader / [ ] 等前缀映射则整段走映射，保证原生
--      语义（含 [N]j / [N]G 的计数）不被破坏。
--    · `,` `.` 是前缀（`<` `>` 本身不触发快跳）：,,→< ,<→<< ..→> .>→>>。
--    · 落点用 nearest_in_page()（与 ␣ 跳转模式同一套语义），跳完
--      hl_page_matches() flash 本页全部匹配，pattern 写入 @/ + last_pat。
--    · 触发键归属：数字若被后加载的单键映射覆盖，n 模式会静默失效。
--      VimEnter 自检会 notify 出来，也可手动 :lua require('space_jump').check_quick_maps()。
--
-- 5) n / N：跳转历史栈（替代原来的单 prev 两点往返）
--    · 只记「起点」不记落点，记录为 {buffer, 行, 列}；back 栈供 N 更早，
--      fwd 栈供 n 更新。新跳转丢弃 fwd 前进分支（与 <C-o><C-i> 一致）。
--    · 例：依次 1→3→4→6 后 back = [1,3,4]；N 依次回到 4、3、1（同时把
--      6、4、3 压入 fwd），到底后 N 空操作；n 再沿 3、4、6 前进。
--    · 边界（栈空 / 走到底）一律空操作，不触发原生 n/N。
--    · 带计数的 j/k/l（n/v）、gg/G、gj/gk 会记录起点；起点与当前光标相同
--      （没有真正移动）时不压栈；␣ 与 g[ch] / [N]␣ 无论 n/v 模式都永不压栈。
--    · 调试：:SpaceJumpStack 打印 back/fwd 栈与最近压栈事件（操作名 + 位置）。
--
-- 6) [N]j / [N]k / [N]l / gg / G / gj / gk：移动起点记栈
--    · [N]j/[N]k：普通模式保持原生相对移动（下/上 N 行），只额外把起点记栈；
--                 可视模式原生上下扩展选区 N 行，同样记起点；
--    · [N]l       ：普通模式绝对行跳转，等价 :N（keepjumps，不进 jumplist）；
--                 可视模式原生向右扩展选区 N 列（不套用「第 N 行」语义），
--                 同样记起点；可视动作走 :normal!，选区与手动按键完全一致；
--    · gg / G     ：原生首/末行跳转（[N]gg、[N]G 到第 N 行），起点记栈；
--    · gj / gk     ：keymaps.lua 定义的页首/页末跳转，起点记栈（见该文件 win_edge）；
--    · 无计数时完全原生（j/k 上下移一行、l 右移一格），不压栈。
--
-- 7) <leader>h → hl_on()：点亮搜索栈高亮（原生 hlsearch）
--    · 复用 ␣ 命令模式的点亮方式：仅设 hlsearch=true + v:hlsearch=1 +
--      redraw，把 @/ 里已有的 pattern 高亮出来；只点亮、不覆盖 @/
--      （不取光标下单词）；搜索栈为空（@/ == ''）时不动作。
--
-- ── 关键设计点 ──────────────────────────────────────────────
-- · 字段跳转不压 jumplist：只用 nvim_win_set_cursor 移动，适合在数据块
--   里快速扫字段而不污染 Ctrl-O 历史。
-- · 所有屏幕更新都配显式 redraw：setreg/hlsearch 等变更本身不触发重绘。
-- · 高亮统一用 Search 组，与原生搜索视觉一致；临时高亮 100ms 后自清。
-- · L/H/J/K 与 g[ch] / [N]␣ 在 n、v 模式下共用同一套映射，可视模式下同样可用。
