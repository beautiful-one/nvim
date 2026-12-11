-- jumplist.lua —— 仿照 undotree / telescope 的 jumplist 可视化跳转浮窗
--
-- 底层完全走 Neovim 原生 jumplist（getjumplist / <C-o> / <C-i>）：
-- 本插件只是给原生 jump 栈定制了一张「跳转表」视图 —— 面板显示什么、
-- <C-o>/<C-i>/<CR> 怎么动，全部映射成原生 jumplist 上的相对移动，
-- 不做自建历史，:jumps 始终与面板一致、可继续回退。
--
-- 一个居中的浮窗，左右两栏合一（共用一条边框）：
--   左：本次窗口的原生 jumplist（跳转表），当前位置用 > 标出
--   右：选中条目的目标文件预览（定位行高亮）
--
--   j / k / gg / G 选条目（普通光标移动），<CR> 跳过去
--   跳转用 <C-o> / <C-i> 相对移动，所以 :jumps 的历史保持一致、可继续回退
--   p 开关右栏预览，r 重新采集，q / <Esc> 关闭
--   :Jumplist / :JumplistToggle / :JumplistClose
--
-- 只用 Neovim 内置 API（getjumplist / nvim_open_win / nvim_buf_*），无外部依赖。

local M = {}

-- 配置（可在 setup 里覆盖）-------------------------------------------------
M.config = {
  width = 84,                 -- 左栏（jumplist 列表）宽度（约 7/12）
  preview_width = 60,         -- 右栏（预览）宽度（约 5/12）；左右 ≈ 7:5
  height = nil,               -- 浮窗高度；nil = 屏幕高度的 72%
  preview = true,             -- 是否显示右栏预览
  preview_syntax = true,      -- 预览缓冲是否挂 treesitter 语法高亮（false = 纯文本，最快）
  focus_after_jump = 'panel', -- 跳转后焦点：'panel'（留在浮窗继续浏览）| 'target'
  follow = true,              -- 其它窗口光标移动导致 jumplist 变化时，是否跟随刷新
  warm_parsers = true,        -- 后台预热 jumplist 涉及语言的 treesitter 查询，消除首次 <C-o>/k 卡顿
  toggle_key = nil,           -- 例如 '<leader>j'：设置后自动注册开关快捷键
  keymaps = {                 -- 浮窗内的 buffer 局部快捷键
    jump = { '<CR>', 'l' },   -- 跳转到选中条目
    close = { 'q', '<Esc>' }, -- 关闭
    refresh = { 'r' },        -- 重新采集 jumplist
    toggle_preview = { 'p' }, -- 开关右栏预览
    scroll_down = { '<' },    -- 下翻 16 行（视图与光标同步，光标屏幕行不变）
    scroll_up = { '>' },      -- 上翻 16 行
    disable = { 'H', 'J', 'K', 'L' }, -- 面板内屏蔽：J 会 E21、K 会叫出 man、H/L 会乱跳
  },
  step = {                    -- 原生跳转：<C-o>/<C-i> 走工作窗口的原生 jumplist
    keys = { older = '<C-o>', newer = '<C-i>' }, -- 设为 nil 即关闭该键
  },
}

-- 运行期状态 ---------------------------------------------------------------
local S = {
  list_win = nil,
  list_buf = nil,
  preview_win = nil,
  preview_buf = nil,
  ns = nil,           -- 命名空间：面板 / 预览高亮
  group = nil,        -- autocmd 组
  geom = nil,         -- 最近一次布局，供预览取高度
  target_win = nil,   -- 被浏览的「工作窗口」（jumplist 是窗口局部的）
  entries = {},       -- 解析后的条目：{ bufnr, lnum, col, text }
  cur = 0,            -- 当前条目在「扩展列表」中的下标（= jumplist idx + 1）
  cache_n = -1,       -- 上次看到的 jumplist 长度（follow 用它避免无谓刷新）
  cache_idx = -1,     -- 上次看到的 jumplist 当前下标（follow 用它避免无谓刷新）
  closing = false,    -- 正在 M.close()，避免 WinClosed 递归清理
  prev_src = nil,     -- 预览缓冲区当前镜像的源 bufnr（预览缓存，避免重复构建）
  rendering = false,  -- 正在重画面板，避免 CursorMoved 递归
}

--------------------------------------------------------------------------
-- 小工具
--------------------------------------------------------------------------
local function win_alive(w)
  return w ~= nil and vim.api.nvim_win_is_valid(w)
end

local function buf_alive(b)
  return b ~= nil and vim.api.nvim_buf_is_valid(b)
end

-- 采集某个窗口的 jumplist。
-- 注意：vim.fn.getjumplist() 返回的是「一个」表 { list, idx }，不是两个返回值。
local function get_jumplist(win)
  local ok, res = pcall(vim.fn.getjumplist, win)
  if not ok or type(res) ~= 'table' then return {}, 0 end
  local list = res[1]
  if type(list) ~= 'table' then list = {} end
  local idx = res[2]
  if type(idx) ~= 'number' then idx = 0 end
  return list, idx
end

-- 找出「工作窗口」：优先记住的那个，其次当前窗口，最后随便挑一个普通窗口
local function resolve_target()
  -- 优先「当前窗口」：你在哪个窗口工作，面板/自建历史就跟着它
  local cur = vim.api.nvim_get_current_win()
  if cur ~= S.list_win and cur ~= S.preview_win then
    local ok, cfg = pcall(vim.api.nvim_win_get_config, cur)
    if ok and (cfg.relative or '') == '' then
      return cur
    end
  end
  -- 焦点在浮窗里时，退回上次的工作窗口
  if win_alive(S.target_win) and S.target_win ~= S.list_win then
    return S.target_win
  end
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if w ~= S.list_win and w ~= S.preview_win then
      local ok, cfg = pcall(vim.api.nvim_win_get_config, w)
      if ok and (cfg.relative or '') == '' then return w end
    end
  end
  return nil
end


-- 窗口当前光标位置（中文注释）：{ bufnr, lnum, col }
local function win_pos(win)
  if not win_alive(win) then return nil end
  local b = vim.api.nvim_win_get_buf(win)
  local c = vim.api.nvim_win_get_cursor(win)
  return { bufnr = b, lnum = c[1], col = c[2] }
end

local function parse_entry(e)
  if type(e) ~= 'table' then return nil end
  local bufnr = e.bufnr or e[1]
  local lnum = e.lnum or e[2]
  local col = e.col or e[3]
  if type(bufnr) ~= 'number' then return nil end
  return { bufnr = bufnr, lnum = lnum or 1, col = col or 0 }
end

-- 条目是否仍可到达：buffer 还在，且「已加载」或「文件仍可读」。
-- 只有「文件被删且 buffer 未加载（或 buffer 也删了）」才算失效。
local function entry_ok(e)
  if type(e) ~= 'table' or type(e.bufnr) ~= 'number' then return false end
  if not vim.api.nvim_buf_is_valid(e.bufnr) then return false end
  if vim.api.nvim_buf_is_loaded(e.bufnr) then return true end
  local name = vim.api.nvim_buf_get_name(e.bufnr)
  return name ~= '' and vim.fn.filereadable(name) == 1
end

local function buf_display_name(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == '' then return '[No Name]' end
  local short = vim.fn.fnamemodify(name, ':~:.')
  if #short > 40 then short = '…' .. short:sub(-39) end
  return short
end

--------------------------------------------------------------------------
-- treesitter 预热：把首次 <C-o> / 面板 k 的同步卡顿挪到后台
--------------------------------------------------------------------------
-- 实测（cpp）：某语言的 treesitter 高亮查询首次编译 ~153ms、缩进查询 ~33ms，
-- 加上 highlighter 挂载，首次 vim.treesitter.start 共 ~172ms；查询编译结果进全局
-- 缓存，第二次起 <1ms。以下三条交互路径都会撞上这第一次：
--   1) 面板按 k → preview_fill → vim.treesitter.start(preview_buf, ft)
--   2) 按 <C-o> → M.step → 原生 <C-o> 跳转 → :buffer → FileType → init.lua 的 vim.treesitter.start
--   3) 面板 <CR> 退化跳转 → 同 2
-- 所以在后台按「语言」先编译好查询，第一次真正用到就不卡。
local warmed, warm_q, warm_running = {}, {}, false

local function warm_pump()
  local ft = table.remove(warm_q, 1)
  if ft then
    local b = vim.api.nvim_create_buf(false, true)
    -- 只 start、不设 filetype：不触发 FileType autocmd（不碰 ibl / LSP），只编译查询
    pcall(vim.treesitter.start, b, ft)
    pcall(vim.api.nvim_buf_delete, b, { force = true })
  end
  if #warm_q > 0 then
    vim.defer_fn(warm_pump, 50)             -- 一次一种，错开，避免启动时一次性卡
  else
    warm_running = false
  end
end

local function warm_lang(ft)
  if not M.config.warm_parsers or not ft or ft == '' or warmed[ft] then return end
  warmed[ft] = true
  warm_q[#warm_q + 1] = ft
  if not warm_running then
    warm_running = true
    vim.defer_fn(warm_pump, 150)            -- 等启动 / UI 稳定后再开始
  end
end

-- 某 buffer 的语言：已加载的看 filetype，未加载的按文件名推断
local function buf_ft(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  if vim.bo[bufnr].filetype ~= '' then return vim.bo[bufnr].filetype end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == '' then return nil end
  return vim.filetype.match({ filename = name })
end

-- 预热「当前 jumplist 会跳到的语言」——正好覆盖 <C-o> / 面板 k 的目标集合
local function warm_jumplist(win)
  if not M.config.warm_parsers or not win_alive(win) then return end
  warm_lang(vim.bo[vim.api.nvim_win_get_buf(win)].filetype)
  for _, e in ipairs(get_jumplist(win)) do
    local p = parse_entry(e)
    if p then warm_lang(buf_ft(p.bufnr)) end
  end
end

-- 取 [start, start+#lines-1] 的一段：已加载的 buffer 直接读，未加载的读盘。
-- 不用 bufload，避免旧 jumplist 里的失效条目触发 “swap 文件已存在” 之类的中断。
local function gather(bufnr, lnum, want)
  want = math.max(1, want)
  if buf_alive(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
    local total = vim.api.nvim_buf_line_count(bufnr)
    local half = math.floor(want / 2)
    local start = math.max(1, math.min(lnum - half, total - want + 1))
    local stop = math.min(total, start + want - 1)
    start = math.max(1, stop - want + 1)
    return vim.api.nvim_buf_get_lines(bufnr, start - 1, stop, false), start
  end
  local name = buf_alive(bufnr) and vim.api.nvim_buf_get_name(bufnr) or ''
  if name == '' or vim.fn.filereadable(name) == 0 then return {}, 0 end
  local half = math.floor(want / 2)
  local ok, all = pcall(vim.fn.readfile, name, '', lnum + half)
  if not ok or type(all) ~= 'table' or #all == 0 then return {}, 0 end
  local start = math.max(1, lnum - half)
  local out = {}
  for i = start, math.min(#all, start + want - 1) do
    out[#out + 1] = all[i] or ''
  end
  return out, start
end

local function line_text(bufnr, lnum)
  local lines = gather(bufnr, lnum, 1)
  local t = (lines[1] or ''):gsub('\t', ' '):gsub('^%s+', '')
  if #t > 36 then t = t:sub(1, 35) .. '…' end
  return t
end

-- 采集某个窗口的 jumplist（带显示文本）。
-- 关键语义：list[idx]（0 基）是「当前条目」，因为刚跳转时当前点还没进列表，
-- 于是以 cur = idx + 1 作为标记行。
-- 当 cur 超出 list 时（当前光标位置尚未登记），用真实光标补一个合成条目；
-- 但若该位置已存在于列表中，则直接把标记落在那条上，避免多出一行重复条目。
-- 返回：entries, cur（标记行）, #list, idx（原始当前下标，供 follow 判断是否变化）。
local function collect(tw)
  if vim.bo[vim.api.nvim_win_get_buf(tw)].buftype == 'terminal' then
    return {}, 0, 0, 0                                    -- 终端窗口：面板空
  end
  local list, idx = get_jumplist(tw)
  local n = #list


  -- 只留有效条目；连续追加（而不是 entries[i] = p），避免跳过的下标留下空洞，
  -- 否则 ipairs 会提前停、#entries 也不准。
  local entries = {}
  for i, e in ipairs(list) do
    local p = parse_entry(e)
    if p and entry_ok(p) then
      p.src = i                        -- 原始 jumplist 下标（1 基），do_jump 要用
      p.text = line_text(p.bufnr, p.lnum)
      entries[#entries + 1] = p
    end
  end

  -- 当前行：idx 是 0 基，ci = idx + 1。
  --   ci <= n → 当前是原始第 ci 条；这条被过滤掉时退回用实时光标定位
  --   ci >  n → 当前是实时光标（刚跳转，还没登记）
  local cur = 0
  local ci = idx + 1
  if ci <= n then
    for k, p in ipairs(entries) do
      if p.src == ci then
        cur = k
        break
      end
    end
  end
  if cur == 0 then
    local pos = win_pos(tw)
    if pos then
      for k = #entries, 1, -1 do
        local p = entries[k]
        if p.bufnr == pos.bufnr and p.lnum == pos.lnum then
          cur = k
          break
        end
      end
      if cur == 0 then
        pos.src = n + 1                -- 合成项：落在原始列表「之后」
        pos.text = line_text(pos.bufnr, pos.lnum)
        entries[#entries + 1] = pos
        cur = #entries
      end
    end
  end
  return entries, cur, n, idx
end

-- 当前选中的条目下标（= 列表里光标所在行的行号）
local function selected_entry()
  if not win_alive(S.list_win) then return nil end
  local l = vim.api.nvim_win_get_cursor(S.list_win)[1]
  if l < 1 or l > #S.entries then return nil end
  return S.entries[l]
end

local function new_scratch()
  local b = vim.api.nvim_create_buf(false, true)
  vim.bo[b].buftype = 'nofile'
  vim.bo[b].bufhidden = 'hide'
  vim.bo[b].swapfile = false
  return b
end

-- 打开浮窗；老版本 Neovim 不支持 title，失败时去掉 title 重试
local function open_float(buf, enter, cfg)
  local ok, win = pcall(vim.api.nvim_open_win, buf, enter, cfg)
  if not ok then
    local c = vim.deepcopy(cfg)
    c.title, c.title_pos = nil, nil
    win = vim.api.nvim_open_win(buf, enter, c)
  end
  return win
end

local function set_win_cfg(win, cfg)
  if not pcall(vim.api.nvim_win_set_config, win, cfg) then
    local c = vim.deepcopy(cfg)
    c.title, c.title_pos = nil, nil
    pcall(vim.api.nvim_win_set_config, win, c)
  end
end

-- 预览窗口的窗口选项：显示真实行号（不再手工拼行号前缀），其它尽量精简
local function setup_preview_wo(win)
  if not win_alive(win) then return end
  local wo = vim.wo[win]
  wo.number = true
  wo.numberwidth = 5
  wo.relativenumber = false
  wo.signcolumn = 'no'
  wo.foldcolumn = '0'
  wo.wrap = false
  wo.spell = false
  wo.cursorline = false
end

--------------------------------------------------------------------------
-- 布局：左列表 + 右预览，共用一条边框
--------------------------------------------------------------------------
local BORDER_LIST_WITH_PREVIEW = { '╭', '─', '┬', '│', '┴', '─', '╰', '│' }
local BORDER_LIST_ALONE = { '╭', '─', '╮', '│', '╯', '─', '╰', '│' }
local BORDER_PREVIEW = { '┬', '─', '╮', '│', '╯', '─', '┴', '│' }

-- 用 borderchars 的 8 元组顺序：左上,上,右上,右,右下,下,左下,左
local function layout()
  local cols = vim.o.columns
  local rows = math.max(6, vim.o.lines - vim.o.cmdheight)
  local max_total = math.max(20, cols - 2)

  local height = M.config.height or math.max(8, math.floor(rows * 0.8))
  height = math.max(4, math.min(height, rows - 2))

  local preview = M.config.preview
  local list_w, preview_w = 0, 0

  if preview then
    -- 左栏:右栏 = 7:5；整体宽度取配置之和，屏幕放不下时等比缩小
    local want = M.config.width + M.config.preview_width + 3
    local avail = math.min(max_total, math.max(20, math.floor(cols * 0.9)))
    local inner = math.max(17, math.min(want, avail) - 3)
    list_w = math.floor(inner * 7 / 12)
    preview_w = inner - list_w
    if list_w < 20 or preview_w < 24 then
      preview = false
      preview_w = 0
    end
  end

  if not preview then
    list_w = math.max(16, math.min(M.config.width, max_total - 2))
    preview_w = 0
  end

  local total_w = preview and (list_w + preview_w + 3) or (list_w + 2)
  local col = math.max(0, math.floor((cols - total_w) / 2))
  local row = math.max(0, math.floor((rows - height) / 2))

  return {
    row = row, col = col, height = height, width = list_w,
    preview = preview, preview_width = preview_w, total_w = total_w,
  }
end

--------------------------------------------------------------------------
-- 渲染
--------------------------------------------------------------------------
-- 把条目烘成面板文本；base = 相对行号的基准行（= 面板光标所在行）
local function list_lines(base)
  local lines = {}
  for i, e in ipairs(S.entries) do
    local mark = (i == S.cur) and '>' or ' '
    lines[i] = string.format(' %s%3d  %s:%d  %s',
      mark, math.abs(i - base), buf_display_name(e.bufnr), e.lnum, e.text)
  end
  if #lines == 0 then lines = { 'No jump records.' } end
  return lines
end

local function paint(lines)
  S.rendering = true
  vim.bo[S.list_buf].modifiable = true
  vim.api.nvim_buf_set_lines(S.list_buf, 0, -1, false, lines)
  vim.bo[S.list_buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(S.list_buf, S.ns, 0, -1)
  if S.cur >= 1 and S.cur <= #S.entries then
    vim.api.nvim_buf_add_highlight(S.list_buf, S.ns, 'JumplistCurrent', S.cur - 1, 0, -1)
  end
  S.rendering = false
end

local function render_list()
  if not buf_alive(S.list_buf) then return end
  local base = (S.cur >= 1 and S.cur <= #S.entries) and S.cur or 1
  local lines = list_lines(base)
  paint(lines)
  if win_alive(S.list_win) then
    S.rendering = true
    local l = math.min(math.max(base, 1), #lines)
    pcall(vim.api.nvim_win_set_cursor, S.list_win, { l, 0 })
    S.rendering = false
  end
end

-- 光标在面板里上下移动：只按「光标行」重算行号，不挪光标
local function update_numbers()
  if S.rendering or not buf_alive(S.list_buf) or not win_alive(S.list_win) then return end
  if #S.entries == 0 then return end
  local base = vim.api.nvim_win_get_cursor(S.list_win)[1]
  paint(list_lines(base))
end

-- 预览缓冲区内容 = 源文件的完整镜像。这样：
--   * 用窗口 number 选项显示真实行号（不再手工拼行号前缀）
--   * 设置 filetype 后让 treesitter 解析 → 语法高亮
--   * 滚动窗口把目标行居中
-- 只缓存「当前正在预览的那个 buffer」，切换条目/窗口时才重建。
local function preview_fill(e)
  if not buf_alive(S.preview_buf) then return false end

  if not (e and buf_alive(e.bufnr)) then
    S.prev_src = nil
    vim.bo[S.preview_buf].modifiable = true
    vim.api.nvim_buf_set_lines(S.preview_buf, 0, -1, false, { '' })
    vim.bo[S.preview_buf].modifiable = false
    return false
  end

  if S.prev_src == e.bufnr then return true end

  local lines, ft
  if vim.api.nvim_buf_is_loaded(e.bufnr) then
    lines = vim.api.nvim_buf_get_lines(e.bufnr, 0, -1, false)
    ft = vim.bo[e.bufnr].filetype
  else
    local name = vim.api.nvim_buf_get_name(e.bufnr)
    if name == '' or vim.fn.filereadable(name) == 0 then return false end
    local ok, all = pcall(vim.fn.readfile, name)
    if not ok or type(all) ~= 'table' then return false end
    lines = all
    ft = vim.filetype.match({ filename = name }) or ''
  end
  if #lines == 0 then lines = { '' } end

  pcall(vim.treesitter.stop, S.preview_buf)
  vim.bo[S.preview_buf].modifiable = true
  vim.api.nvim_buf_set_lines(S.preview_buf, 0, -1, false, lines)
  vim.bo[S.preview_buf].modifiable = false
  -- 不再给预览 scratch 缓冲设置 filetype。设 filetype 会触发 init.lua 里那个全局
  -- FileType autocmd（treesitter.start + indent-blankline 的 defer_fn 50ms refresh）；
  -- 首次显示某语言的文件时，这些一次性初始化会同步卡在面板这次光标移动上。
  -- 改成直接按语言名挂 treesitter：语法高亮保留，FileType 副作用全部绕开。
  if ft ~= '' and M.config.preview_syntax ~= false then
    pcall(vim.treesitter.start, S.preview_buf, ft)
  end

  S.prev_src = e.bufnr
  return true
end

local function render_preview(e)
  if not buf_alive(S.preview_buf) then return end

  vim.api.nvim_buf_clear_namespace(S.preview_buf, S.ns, 0, -1)

  if not preview_fill(e) then
    if win_alive(S.preview_win) then
      pcall(vim.api.nvim_win_set_cursor, S.preview_win, { 1, 0 })
    end
    return
  end

  local total = vim.api.nvim_buf_line_count(S.preview_buf)
  local lnum = math.min(math.max(e.lnum, 1), total)

  if win_alive(S.preview_win) then
    pcall(vim.api.nvim_win_set_cursor, S.preview_win, { lnum, 0 })
    pcall(vim.api.nvim_win_call, S.preview_win, function() vim.cmd('normal! zz') end)
  end

  vim.api.nvim_buf_add_highlight(S.preview_buf, S.ns, 'JumplistPreviewLine', lnum - 1, 0, -1)
end

--------------------------------------------------------------------------
-- 预览 / 布局切换
--------------------------------------------------------------------------
function M.update_preview()
  if not win_alive(S.preview_win) then return end
  render_preview(selected_entry())
end

-- 按当前 config 重排（预览开关切换、窗口尺寸变化时用）
function M.relayout()
  if not win_alive(S.list_win) then return end

  local g = layout()
  S.geom = g

  set_win_cfg(S.list_win, {
    relative = 'editor', row = g.row, col = g.col,
    width = g.width, height = g.height, style = 'minimal',
    border = g.preview and BORDER_LIST_WITH_PREVIEW or BORDER_LIST_ALONE,
    title = ' Jumplist ', title_pos = 'center', zindex = 52,
  })

  if g.preview then
    local cfg = {
      relative = 'editor', row = g.row, col = g.col + g.width + 1,
      width = g.preview_width, height = g.height, style = 'minimal',
      border = BORDER_PREVIEW, zindex = 51, focusable = false,
      title = ' Preview ', title_pos = 'center',
    }
    if win_alive(S.preview_win) then
      set_win_cfg(S.preview_win, cfg)
    else
      if not buf_alive(S.preview_buf) then S.preview_buf = new_scratch(); S.prev_src = nil end
      S.preview_win = open_float(S.preview_buf, false, cfg)
      setup_preview_wo(S.preview_win)
    end
    M.update_preview()
  else
    if win_alive(S.preview_win) then
      pcall(vim.api.nvim_win_close, S.preview_win, true)
    end
    S.preview_win = nil
  end
end

function M.toggle_preview()
  M.config.preview = not M.config.preview
  M.relayout()
end

-- 重新采集 jumplist + 重绘
function M.refresh()
  if not win_alive(S.list_win) or not buf_alive(S.list_buf) then return end
  local tw = resolve_target()
  if not win_alive(tw) then return end
  if (vim.api.nvim_win_get_config(tw).relative or '') ~= '' then return end

  S.target_win = tw
  local entries, cur, raw_n, raw_idx = collect(tw)
  S.entries = entries
  S.cur = cur
  S.cache_n = raw_n
  S.cache_idx = raw_idx
  warm_jumplist(tw)
  render_list()
  M.update_preview()
end

--------------------------------------------------------------------------
-- 跳转
--------------------------------------------------------------------------
-- 相对跳转：n > 0 用 <C-i> 前进 n 次，n < 0 用 <C-o> 后退 n 次。
-- 必须用 nvim_feedkeys 发送键码：<C-i> 就是 Tab，若经 :execute/:normal! 传递会被当成空白
-- 分隔符（E471），导致前进方向每次都失败、退回 nvim_win_set_cursor 直接改光标。
-- 那样跳转不会被写进 jumplist，idx 不前进，标记会停在旧位置、面板与真实状态不一致。
local function feed_jump(n)
  local key = n > 0 and '<C-i>' or '<C-o>'
  local codes = vim.api.nvim_replace_termcodes(key, true, false, true)
  for _ = 1, math.abs(n) do
    if not pcall(vim.api.nvim_feedkeys, codes, 'nx', false) then return false end
  end
  return true
end

-- 直接跳：切 buffer + 挪光标，不写原生 jumplist（keepjumps），绝不弹 E19 / swap。
-- 只在「相对移动被失效条目挡住」时兜底用；正常路径一律走原生 <C-o>/<C-i>。
local function direct_goto(w, p)
  if not (p and type(p.bufnr) == 'number') then return false end
  if not vim.api.nvim_buf_is_valid(p.bufnr) then return false end
  if not vim.api.nvim_buf_is_loaded(p.bufnr) then
    local name = vim.api.nvim_buf_get_name(p.bufnr)
    if name == '' or vim.fn.filereadable(name) == 0 then return false end
  end
  if not win_alive(w) then return false end
  -- keepjumps  —— 切 buffer 不写原生 jumplist
  -- noswapfile —— 目标文件即使有别人的 swap，也不弹 "Found a swap file"
  local ok = pcall(vim.api.nvim_cmd, {
    cmd = 'buffer', args = { tostring(p.bufnr) },
    mods = { keepjumps = true, noswapfile = true },
  }, {})
  if not ok then return false end
  local total = math.max(1, vim.api.nvim_buf_line_count(p.bufnr))
  local lnum = math.min(math.max(p.lnum or 1, 1), total)
  pcall(vim.api.nvim_win_set_cursor, w, { lnum, math.max(p.col or 0, 0) })
  return true
end

local function do_jump()
  if not win_alive(S.list_win) then return end
  local t = vim.api.nvim_win_get_cursor(S.list_win)[1]
  if t < 1 or t > #S.entries then return end
  -- 选中的就是「当前」那一条：不移动
  if t == S.cur then return end

  local tw = resolve_target()
  if not win_alive(tw) then return end
  S.target_win = tw

  local e = S.entries[t]
  if not e then return end

  -- 行号不再等于原始下标（条目被过滤过），必须用 e.src 算相对距离。
  local list, idx = get_jumplist(tw)
  local from = idx + 1                 -- 当前原始位置（可 = #list+1）
  local to   = e.src or (#list + 1)

  -- 中间只要夹着一条失效条目，就不能用 <C-o>/<C-i> 相对移动（会 E19）
  local blocked = false
  for i = math.min(from, to) + 1, math.max(from, to) - 1 do
    local p = parse_entry(list[i])
    if not (p and entry_ok(p)) then
      blocked = true
      break
    end
  end

  vim.api.nvim_set_current_win(tw)

  local jumped = false
  if to ~= from then
    if not blocked then
      jumped = feed_jump(to - from)    -- 正常跳转：保持 :jumps 同步
    else
      direct_goto(tw, e)               -- 退化：直接跳过去（不写 jumplist，也绝不弹 swap / E19）
    end
  end

  -- 正常跳转（相对移动成功）→ 跳完就关掉浮窗
  if jumped then
    M.close()
    return
  end

  if M.config.focus_after_jump == 'panel' and win_alive(S.list_win) then
    vim.api.nvim_set_current_win(S.list_win)
  end
  M.refresh()
end


--------------------------------------------------------------------------
-- <C-o> / <C-i>：原生跳转（走工作窗口的原生 jumplist）
--------------------------------------------------------------------------
-- 底层就是原生 jumps：把焦点切到工作窗口后按 <C-o>/<C-i> 相对移动，
-- :jumps 完全同步。面板只是这张「跳转表」的视图——条目显示前过滤失效项，
-- 这里移动时同样跳过失效项（找最近的「有效」条目）；若中间夹着失效条目，
-- 原生重放会抛 E19，退回直接跳兜底。

-- dir：-1 = 更旧(<C-o>)，+1 = 更新(<C-i>)
function M.step(dir)
  local tw = resolve_target()
  if not win_alive(tw) then return end

  local list, idx = get_jumplist(tw)
  local from = idx + 1                          -- 1 基当前下标（可为 #list+1）
  local to
  if dir < 0 then
    for i = from - 1, 1, -1 do                  -- 找最近的更旧有效条目
      local p = parse_entry(list[i])
      if p and entry_ok(p) then to = i break end
    end
  else
    for i = from + 1, #list do                  -- 找最近的更新有效条目
      local p = parse_entry(list[i])
      if p and entry_ok(p) then to = i break end
    end
  end
  if not to then return end

  -- 中间只要夹着一条失效条目，原生相对移动就会重放它并抛 E19
  local blocked = false
  for i = math.min(from, to) + 1, math.max(from, to) - 1 do
    local p = parse_entry(list[i])
    if not (p and entry_ok(p)) then
      blocked = true
      break
    end
  end

  vim.api.nvim_set_current_win(tw)
  if not blocked then
    feed_jump(to - from)                        -- 原生 <C-o>/<C-i> 相对移动
  else
    direct_goto(tw, parse_entry(list[to]))      -- 兜底：直接跳，绝不 E19
  end

  if win_alive(S.list_win) then M.refresh() end -- 面板开着就跟着刷新
end

function M.older() M.step(-1) end
function M.newer() M.step(1) end

--------------------------------------------------------------------------
-- 打开 / 关闭
--------------------------------------------------------------------------
function M.open()
  if win_alive(S.list_win) then return end

  S.target_win = resolve_target() or vim.api.nvim_get_current_win()
  S.ns = S.ns or vim.api.nvim_create_namespace('UserJumplist')

  S.list_buf = new_scratch()
  vim.bo[S.list_buf].filetype = 'jumplist'
  S.preview_buf = new_scratch()
  S.prev_src = nil

  local g = layout()
  S.geom = g

  S.list_win = open_float(S.list_buf, true, {
    relative = 'editor', row = g.row, col = g.col,
    width = g.width, height = g.height, style = 'minimal',
    border = g.preview and BORDER_LIST_WITH_PREVIEW or BORDER_LIST_ALONE,
    title = ' Jumplist ', title_pos = 'center', zindex = 52,
  })

  local wo = vim.wo[S.list_win]
  wo.cursorline = true
  wo.wrap = false
  wo.number = false
  wo.relativenumber = false
  wo.signcolumn = 'no'
  wo.foldcolumn = '0'
  wo.spell = false

  if g.preview then
    S.preview_win = open_float(S.preview_buf, false, {
      relative = 'editor', row = g.row, col = g.col + g.width + 1,
      width = g.preview_width, height = g.height, style = 'minimal',
      border = BORDER_PREVIEW, zindex = 51, focusable = false,
      title = ' Preview ', title_pos = 'center',
    })
    if win_alive(S.preview_win) then setup_preview_wo(S.preview_win) end
  end

  -- 浮窗内快捷键
  local km = M.config.keymaps
  local base = { buffer = S.list_buf, silent = true, nowait = true }
  local function map_all(keys, fn, desc)
    for _, k in ipairs(keys or {}) do
      vim.keymap.set('n', k, fn, vim.tbl_extend('force', base, { desc = desc }))
    end
  end
  map_all(km.jump, do_jump, 'Jumplist: 跳到该记录')
  map_all(km.close, function() M.close() end, 'Jumplist: 关闭')
  map_all(km.refresh, function() M.refresh() end, 'Jumplist: 刷新')
  map_all(km.toggle_preview, function() M.toggle_preview() end, 'Jumplist: 开关预览')

  -- 翻 16 行：视图与光标同步滚动 → 光标屏幕行保持不变（同 keymaps.lua 的逻辑）
  local function scroll_by(sign)
    if not win_alive(S.list_win) then return end
    local last = vim.api.nvim_buf_line_count(S.list_buf)          -- 列表总行数
    local h    = vim.api.nvim_win_get_height(S.list_win)          -- 窗口文本高度
    local n    = 16 * (vim.v.count > 0 and vim.v.count or 1) * sign

    local view = vim.fn.winsaveview()                             -- 含当前 topline / 光标
    local cur  = vim.api.nvim_win_get_cursor(S.list_win)          -- {行, 列}

    -- topline 夹在 [1, last-h+1]：最后一行贴底，下方不留不存在的空行
    local top  = math.max(1, math.min(view.topline + n, math.max(last - h + 1, 1)))
    -- ★ 视图实际滚了多少行，光标就跟着走多少行 → 光标屏幕行不变
    local d    = top - view.topline
    local row  = cur[1] + d

    vim.api.nvim_win_set_cursor(S.list_win, { row, cur[2] })      -- 光标列不变
    view.topline = top
    view.lnum    = row
    vim.fn.winrestview(view)
    -- 光标移动会触发 buffer 上的 CursorMoved → update_numbers() + update_preview()
  end
  map_all(km.scroll_down, function() scroll_by(1)  end, 'Jumplist: 下翻 16 行')
  map_all(km.scroll_up,   function() scroll_by(-1) end, 'Jumplist: 上翻 16 行')
  map_all(km.disable, '<Nop>', 'Jumplist: 屏蔽 H/J/K/L')


  -- 列表内光标移动 → 重算相对行号 + 刷新预览
  vim.api.nvim_create_autocmd('CursorMoved', {
    buffer = S.list_buf,
    callback = function()
      update_numbers()
      M.update_preview()
    end,
  })

  M.refresh()
end

function M.close()
  S.closing = true
  if win_alive(S.preview_win) then
    pcall(vim.api.nvim_win_close, S.preview_win, true)
  end
  if win_alive(S.list_win) then
    pcall(vim.api.nvim_win_close, S.list_win, true)
  end
  S.closing = false

  if buf_alive(S.list_buf) then pcall(vim.api.nvim_buf_delete, S.list_buf, { force = true }) end
  if buf_alive(S.preview_buf) then pcall(vim.api.nvim_buf_delete, S.preview_buf, { force = true }) end

  S.list_win, S.list_buf = nil, nil
  S.preview_win, S.preview_buf = nil, nil
  S.entries, S.cur, S.cache_n, S.cache_idx = {}, 0, -1, -1
  S.prev_src = nil
end

function M.toggle()
  if win_alive(S.list_win) then M.close() else M.open() end
end

function M.is_open()
  return win_alive(S.list_win)
end

--------------------------------------------------------------------------
-- setup
--------------------------------------------------------------------------
function M.setup(opts)
  M.config = vim.tbl_deep_extend('force', M.config, opts or {})

  vim.api.nvim_set_hl(0, 'JumplistCurrent', { default = true, link = 'Special' })
  vim.api.nvim_set_hl(0, 'JumplistPreviewLine', { default = true, link = 'Search' })

  S.group = vim.api.nvim_create_augroup('UserJumplist', { clear = true })

  -- 重新进入浮窗时刷新
  vim.api.nvim_create_autocmd('WinEnter', {
    group = S.group,
    callback = function()
      if win_alive(S.list_win) and vim.api.nvim_get_current_win() == S.list_win then
        M.refresh()
      end
    end,
  })

  -- 跟随：工作窗口光标移动、且 jumplist 真的变了才刷新
  vim.api.nvim_create_autocmd('CursorMoved', {
    group = S.group,
    callback = function()
      if not M.config.follow then return end
      if not win_alive(S.list_win) then return end
      local cw = vim.api.nvim_get_current_win()
      if cw == S.list_win or cw == S.preview_win then return end
      if (vim.api.nvim_win_get_config(cw).relative or '') ~= '' then return end
      S.target_win = cw
      local list, idx = get_jumplist(cw)
      if #list == S.cache_n and idx == S.cache_idx then return end
      M.refresh()
    end,
  })

  vim.api.nvim_create_autocmd('WinClosed', {
    group = S.group,
    callback = function(args)
      local w = tonumber(args.match)
      if w == S.list_win then
        S.list_win = nil
        if not S.closing then
          if win_alive(S.preview_win) then pcall(vim.api.nvim_win_close, S.preview_win, true) end
          S.preview_win = nil
          if buf_alive(S.list_buf) then pcall(vim.api.nvim_buf_delete, S.list_buf, { force = true }) end
          if buf_alive(S.preview_buf) then pcall(vim.api.nvim_buf_delete, S.preview_buf, { force = true }) end
          S.list_buf, S.preview_buf = nil, nil
        end
      elseif w == S.preview_win then
        S.preview_win = nil
      end
    end,
  })

  vim.api.nvim_create_autocmd('VimResized', {
    group = S.group,
    callback = function()
      if win_alive(S.list_win) then M.relayout() end
    end,
  })

  vim.api.nvim_create_user_command('Jumplist', function() M.open() end,
    { desc = 'Jumplist: 打开跳转浮窗' })
  vim.api.nvim_create_user_command('JumplistToggle', function() M.toggle() end,
    { desc = 'Jumplist: 开关跳转浮窗' })
  vim.api.nvim_create_user_command('JumplistClose', function() M.close() end,
    { desc = 'Jumplist: 关闭跳转浮窗' })

  if M.config.toggle_key then
    vim.keymap.set('n', M.config.toggle_key, function() M.toggle() end,
      { silent = true, desc = 'Jumplist: 开关跳转浮窗' })
  end

  -- 原生跳转键：<C-o> / <C-i> 直接走工作窗口的原生 jumplist
  local sk = (M.config.step or {}).keys or {}
  if sk.older then
    vim.keymap.set('n', sk.older, function() M.older() end,
      { silent = true, desc = '原生跳转：更旧' })
  end
  if sk.newer then
    vim.keymap.set('n', sk.newer, function() M.newer() end,
      { silent = true, desc = '原生跳转：更新' })
  end

  -- 启动即预热当前窗口 jumplist 涉及的语言（此时 ShaDa 已恢复 jumplist）
  vim.defer_fn(function()
    local w = vim.api.nvim_get_current_win()
    if win_alive(w) then warm_jumplist(w) end
  end, 150)
end

return M
