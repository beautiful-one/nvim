
-- 约定:  (expr) 这样的带有包裹字符的文本中, in指的范围是expr, out指的范围是包裹字符+in, expr包裹范围指的是out范围
--
--
--
--
--
--
--
--
--
local keymap = vim.keymap
local map = vim.keymap.set

local pair_range
local innermost_wrapper_char

local WRAP_CHARS = { '"', "'", '[', '{', '(', '<', '`' }
-- 约定：WRAP_CHARS 即全部左侧包裹字符；其他模块（如 / 搜索高亮）可复用
_G.WRAP_CHARS = WRAP_CHARS
local WRAPPER_WARN = 'No enclosing wrapper'

local function warn_outside_wrapper()
  vim.notify(WRAPPER_WARN, vim.log.levels.WARN)
end

local function wrapper_scope_ok(ch)
  return pair_range(ch, false) ~= nil
end

local function wrapper_range_guarded(ch, inner)
  local outer = pair_range(ch, false)
  if not outer then
    warn_outside_wrapper()
    return nil
  end
  return inner and pair_range(ch, true) or outer
end

local function guarded_wrapper(ch, fn)
  return function()
    if not wrapper_scope_ok(ch) then
      warn_outside_wrapper()
      return
    end
    fn()
  end
end

-- ===== 函数 / 类（treesitter textobjects）通用选择 =====
-- m = 函数，c = 类（与 ts_textobjects.lua 的 m/om、c/oc 一致）
local TS_QUERIES = {
  m = { label = 'function', inner = '@function.inner', outer = '@function.outer' },
  c = { label = 'class',    inner = '@class.inner',    outer = '@class.outer' },
}
local TS_KEYS = { 'm', 'c' }

-- 从 normal 模式进入 visual 并选中当前函数/类范围；无范围则报警并返回 false
local function ts_select(key, outer)
  local info = TS_QUERIES[key]
  if not info then return false end
  local ok, sel = pcall(require, 'nvim-treesitter-textobjects.select')
  if not ok then return false end
  local query = outer and info.outer or info.inner
  local ok2 = pcall(sel.select_textobject, query, 'textobjects')
  if ok2 then
    local mode = vim.api.nvim_get_mode().mode
    if mode == 'v' or mode == 'V' or mode:sub(1, 1) == '\22' then
      return true
    end
  end
  vim.notify('No enclosing ' .. info.label, vim.log.levels.WARN)
  return false
end

-- ===== d：删除（n 模式，黑洞寄存器）=====
-- 复制/删除
-- 删除
keymap.set("n", "d,", "\"_d^\"_x") -- 删除到行首
keymap.set("n", "d.", "\"_d$") -- 删除到行尾
keymap.set("n", "D", "\"_dd") -- 删除行
keymap.set("n", "dl", "^\"_d$a <ESC>") -- 删除该行全部字符
keymap.set("n", "dj", "\"_diw") -- 删除单词
keymap.set("n", "w", "\"_x") -- 删除字母
keymap.set("n", "dA", "ggVG\"_d") -- 删除当前文件全部内容（黑洞寄存器）

--" ' [ { ( <
for _, c in ipairs(WRAP_CHARS) do
  local w = c
  keymap.set("n", "d" .. w, guarded_wrapper(w, function()
    vim.cmd('normal! "_di' .. w)
  end))
  keymap.set("n", "do" .. w, guarded_wrapper(w, function()
    vim.cmd('normal! "_da' .. w)
  end))
end

-- 函数 / 类：dm/dom（函数内/整个函数）、dc/doc（类内/整个类），黑洞寄存器
for _, key in ipairs(TS_KEYS) do
  local k = key
  keymap.set("n", "d" .. k, function()
    if not vim.bo.modifiable then return end
    if not ts_select(k, false) then return end
    vim.cmd('normal! "_d')
  end, { desc = "删除" .. TS_QUERIES[k].label .. "内部（黑洞寄存器）" })
  keymap.set("n", "do" .. k, function()
    if not vim.bo.modifiable then return end
    if not ts_select(k, true) then return end
    vim.cmd('normal! "_d')
  end, { desc = "删除整个" .. TS_QUERIES[k].label .. "（黑洞寄存器）" })
end

-- ===== r：删除并进入插入（替换）=====
-- 替换
keymap.set("n", "rj", "\"_ciw");  -- 替换单词
keymap.set("n", "rk", "\"_xi");  -- 替换字母
keymap.set("n", "r,", function()   -- 替换行首到光标（含光标字符），进入插入模式
    if vim.api.nvim_get_current_line() == '' then
      vim.cmd('startinsert')
      return
    end
    -- v^"_c 结尾是插入命令，:normal! 不会进入插入模式（且光标落在缩进里）;
    -- 改用 "_d^ 删到^后一位(不含首个非空白) + "_x 补删光标字符，再 startinsert(i 在 ^ 处插入)
    vim.cmd('normal! "_d^"_x')
    vim.cmd('startinsert')
end, { desc = "替换行首到光标（含光标字符），进入插入模式" })
keymap.set("n", "r.", function()   -- 删除光标到行尾（含光标字符），进入插入模式
    if vim.api.nvim_get_current_line() == '' then
      vim.cmd('startinsert!')
      return
    end
    vim.cmd('normal! "_d$')
    -- 删除到行尾后光标停在最后一个剩余字符上，用 i 会左偏一格；
    -- startinsert! 等价 a：光标右移一格到删除起点，正确进入插入模式
    vim.cmd('startinsert!')
end, { desc = "删除光标到行尾（含光标字符），进入插入模式" })


keymap.set("n", "R", "\"_ddki<C-o>$<CR>");  -- 替换行
keymap.set("i", "R", "<ESC>\"_ddki<C-o>$<CR>");  -- 替换行
keymap.set("v", "r", function()
  if not vim.bo.modifiable then return end
  -- visual（字符/块选区）：沿用原小写 r 逻辑，删除选区并进入插入模式
  if vim.fn.mode() ~= "V" then
    -- 黑洞寄存器删除选区
    vim.cmd('normal! "_d')
    vim.cmd('startinsert')
    return
  end
  -- visual-line（V）：沿用原大写 R 逻辑，删除选中内容并在当前行上方新建一行（保持缩进）插入
  -- 黑洞寄存器删除选区（不污染复制内容）
  vim.cmd('normal! "_d')
  -- 删除后光标所在行的绝对行号（1 基）
  local row = vim.api.nvim_win_get_cursor(0)[1]
  -- 在当前行上方新建一行
  vim.api.nvim_buf_set_lines(0, row - 1, row - 1, false, { "" })
  -- 按 cindent 计算新行缩进；不适用时沿用原当前行缩进（autoindent 语义）
  local ind = vim.bo.cindent and vim.fn.cindent(row) or -1
  local indent
  if ind >= 0 then
    indent = vim.bo.expandtab and string.rep(" ", ind)
      or (string.rep("\t", math.floor(ind / vim.bo.tabstop)) .. string.rep(" ", ind % vim.bo.tabstop))
  else
    local cur = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1] or ""
    indent = cur:match("^%s*")
  end
  if indent ~= "" then
    vim.api.nvim_buf_set_lines(0, row - 1, row, false, { indent })
  end
  -- 光标落在缩进末尾并进入插入模式
  if indent == "" then
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    vim.cmd('startinsert')
  else
    vim.api.nvim_win_set_cursor(0, { row, #indent - 1 })
    vim.cmd('startinsert!')
  end
end, { noremap = true, desc = "v模式 r：visual 删除选区并插入；visual-line 删除选中行并在上方新建一行（保持缩进）并插入" })
-- i系列 / a系列：删除包裹内/整个包裹内容并插入
for _, c in ipairs(WRAP_CHARS) do
  local w = c
  keymap.set("n", "r" .. w, guarded_wrapper(w, function()
    vim.cmd('normal! "_di' .. w)
    vim.cmd('startinsert')
  end))
  keymap.set("n", "ro" .. w, guarded_wrapper(w, function()
    vim.cmd('normal! "_da' .. w)
    vim.cmd('startinsert')
  end))
end

-- 函数 / 类：rm/rom（函数内/整个函数）、rc/roc（类内/整个类），删除后进入插入模式
for _, key in ipairs(TS_KEYS) do
  local k = key
  local function replace_ts(outer)
    if not vim.bo.modifiable then return end
    if not ts_select(k, outer) then return end
    vim.cmd('normal! "_d')
    vim.cmd('startinsert')
  end
  keymap.set("n", "r" .. k, function() replace_ts(false) end,
    { desc = "删除" .. TS_QUERIES[k].label .. "内部并进入插入模式" })
  keymap.set("n", "ro" .. k, function() replace_ts(true) end,
    { desc = "删除整个" .. TS_QUERIES[k].label .. "并进入插入模式" })
end

-- ===== x：剪切/删除（n 模式）=====
--剪切
keymap.set("n", "x,", "d^\"_x") -- 到行首
keymap.set("n", "x.", "d$") -- 到行尾
keymap.set("n", "xl", "^vg_y\"_dd") -- 剪切该行并删除行
keymap.set("n", "X", "dd") -- 剪切该行并删除行
keymap.set("n", "xj", "diw") -- 单词
keymap.set("n", "xA", "ggVGd") -- 剪切当前文件全部内容

for _, c in ipairs(WRAP_CHARS) do
  local w = c
  keymap.set("n", "x" .. w, guarded_wrapper(w, function()
    vim.cmd('normal! di' .. w)
  end))
  keymap.set("n", "xo" .. w, guarded_wrapper(w, function()
    vim.cmd('normal! da' .. w)
  end))
end

-- 函数 / 类：xm/xom（函数内/整个函数）、xc/xoc（类内/整个类），剪切到寄存器
for _, key in ipairs(TS_KEYS) do
  local k = key
  keymap.set("n", "x" .. k, function()
    if not vim.bo.modifiable then return end
    if not ts_select(k, false) then return end
    vim.cmd('normal! d')
  end, { desc = "剪切" .. TS_QUERIES[k].label .. "内部" })
  keymap.set("n", "xo" .. k, function()
    if not vim.bo.modifiable then return end
    if not ts_select(k, true) then return end
    vim.cmd('normal! d')
  end, { desc = "剪切整个" .. TS_QUERIES[k].label })
end

-- ===== 插入模式自动配对包裹字符 =====
-- 包裹字符
-- " ' [ { ( <
local function pair(open, close)
  return function()
    local line = vim.api.nvim_get_current_line()
    local col  = vim.api.nvim_win_get_cursor(0)[2]   -- 光标左侧字节数

    local n, i = 0, col
    while i >= 1 and line:sub(i, i) == '\\' do
      n = n + 1
      i = i - 1
    end
    if n % 2 == 1 then return open end               -- 被反斜杠转义：只插左半

    return open .. close .. '<Left>'                 -- ← 字面 <Left>
  end
end

vim.keymap.set('i', '(',  pair('(', ')'), { expr = true, replace_keycodes = true })
vim.keymap.set('i', '[',  pair('[', ']'), { expr = true, replace_keycodes = true })
vim.keymap.set('i', '{',  pair('{', '}'), { expr = true, replace_keycodes = true })
vim.keymap.set('i', '\"', pair('"', '"'), { expr = true, replace_keycodes = true })
vim.keymap.set('i', '\'', pair("'", "'"), { expr = true, replace_keycodes = true })

-- ===== t：用剪贴板覆盖（n 模式，光标不动；含 tX/toX/t;/to;）=====
-- t 系列：删除一律走黑洞寄存器 "_，粘贴只读寄存器 → 不污染无名寄存器 / 系统剪贴板
do
  -- 对当前可视选区执行覆盖粘贴（不经过寄存器，一个都不动）；结束后光标回到原位置
  local function overwrite_visual(pos)
    local m = vim.api.nvim_get_mode().mode
    if m ~= 'v' and m ~= 'V' then
      if m:sub(1, 1) == '\22' then vim.cmd('normal! \27') end   -- 块选不支持，退出可视
      return
    end

    local reg = vim.fn.getreg('"')
    if reg == '' then return end

    -- 可视模式下标的位置：getpos 返回 {1, 行, 1 基字节列}
    local a = vim.fn.getpos('v')
    local b = vim.fn.getpos('.')
    vim.cmd('normal! \27')                      -- 退出可视模式

    -- 归一化成 [行, 列) 半开区间（0 基列）
    local sr, sc = a[2] - 1, a[3] - 1
    local er, ec = b[2] - 1, b[3] - 1
    if sr > er or (sr == er and sc > ec) then
      sr, er = er, sr
      sc, ec = ec, sc
    end
    if m == 'V' then                             -- 行选：整行替换
      local eline = vim.api.nvim_buf_get_lines(0, er, er + 1, false)[1] or ''
      sc, ec = 0, #eline
    else
      ec = ec + 1                                -- 字符选区含末字符
    end

    local lines = vim.split(reg, '\n', { plain = true })
    if #lines > 1 and lines[#lines] == '' then table.remove(lines) end
    vim.api.nvim_buf_set_text(0, sr, sc, er, ec, lines)

    -- 恢复原光标位置；行数减少时先夹行号，新行更短时把列夹到行尾
    local maxrow = vim.api.nvim_buf_line_count(0)
    local pr = math.min(pos[1], maxrow)
    local line = vim.api.nvim_buf_get_lines(0, pr - 1, pr, false)[1] or ''
    vim.api.nvim_win_set_cursor(0, { pr, math.min(pos[2], math.max(#line - 1, 0)) })
  end

  -- 选中目标后覆盖粘贴：直接用缓冲区 API 替换选区（不经过寄存器，一个都不动）；结束后光标回到原位置
  -- 不用 "_dP：删到行尾时光标会退到前一个字符，P 插在它前面，会吞掉前面的缩进空格
  local function overwrite(sel)
    if not vim.bo.modifiable then return end
    local reg = vim.fn.getreg('"')
    if reg == '' then return end

    local pos = vim.api.nvim_win_get_cursor(0)   -- 记录原位置（{行, 0 基列}）

    -- 空行：可视选区会包含换行符，"_d 会把下一行并上来；直接粘贴即可
    if vim.api.nvim_get_current_line() == '' then
      vim.cmd('normal! P')
      local l = vim.api.nvim_buf_get_lines(0, pos[1] - 1, pos[1], false)[1] or ''
      vim.api.nvim_win_set_cursor(0, { pos[1], math.min(pos[2], math.max(#l - 1, 0)) })
      return
    end

    vim.cmd('normal! ' .. sel)                  -- 进入可视模式并选中目标
    overwrite_visual(pos)
  end

  -- 函数/类：用 treesitter 选中范围后覆盖粘贴（与 tX/toX 同一套 overwrite）
  local function overwrite_ts(key, outer)
    if not vim.bo.modifiable then return end
    if vim.fn.getreg('"') == '' then return end
    local pos = vim.api.nvim_win_get_cursor(0)
    if not ts_select(key, outer) then return end
    overwrite_visual(pos)
  end

  keymap.set("n", "tj", function() overwrite("viw") end, { desc = "用剪贴板覆盖当前单词（光标不动）" })
  keymap.set("n", "tk", function() overwrite("v")   end, { desc = "用剪贴板覆盖当前字符（光标不动）" })
  keymap.set("n", "t,", function() overwrite("v^") end, { desc = "用剪贴板覆盖行首到光标（光标不动）" })
  -- t.：可视模式下 v$ 会选到行末虚拟位置（连同换行符一起删掉，导致下一行并入）；
  -- 用 v$h 收回一格只选到行末字符；删除后光标停在行尾，p 恰好补在行末（P 会插到最后一个字符前）
  keymap.set("n", "t.", function()
    if not vim.bo.modifiable then return end
    if vim.fn.getreg('"') == '' then return end

    local pos = vim.api.nvim_win_get_cursor(0)   -- 记录原位置（{行, 0 基列}）

    if vim.api.nvim_get_current_line() == '' then
      vim.cmd('normal! P')                       -- 空行：直接粘贴
    else
      vim.cmd('normal! v$h"_dp')                -- 选中 光标~行末字符（不含换行符），删除并 p 粘贴
    end

    -- 恢复原光标位置；新行更短时把列夹到行尾
    local line = vim.api.nvim_buf_get_lines(0, pos[1] - 1, pos[1], false)[1] or ''
    vim.api.nvim_win_set_cursor(0, { pos[1], math.min(pos[2], math.max(#line - 1, 0)) })
  end, { desc = "用剪贴板覆盖光标到行尾（光标不动，不含换行符）" })
  -- 先按 dl 的方式清空当前行，再把 + 寄存器粘贴回来并格式化；结束后光标回到原位置
  keymap.set("n", "tl", function()
    if not vim.bo.modifiable then return end
    local src = vim.fn.getreg('+')
    if src == '' then return end
    local linewise = (vim.fn.getregtype('+') == 'V')

    local pos  = vim.api.nvim_win_get_cursor(0)   -- 记录原位置（{行, 0 基列}）
    local view = vim.fn.winsaveview()             -- 记录窗口滚动位置，粘贴后还原（避免大段文本自动翻页）
    local row  = pos[1]

    local plines = vim.split(src, '\n', { plain = true })
    if #plines > 1 and plines[#plines] == '' then table.remove(plines) end
    if #plines == 0 then plines = { '' } end

    if linewise then
      -- 行型寄存器（如 yy / C）：直接整行替换当前行，避免 p 在下面插行、上面留下空缩进行
      vim.api.nvim_buf_set_lines(0, row - 1, row, false, plines)
    else
      -- 等价于 "^\"_d$a<ESC>"：保留行首缩进，末尾留一个空格，光标停在那个空格上
      local line   = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
      local indent = line:match('^%s*')
      local keep   = (line:sub(#indent + 1) == '') and indent or (indent .. ' ')
      if keep == '' then keep = ' ' end           -- 空行：dl 会留一个空格
      vim.api.nvim_buf_set_lines(0, row - 1, row, false, { keep })
      vim.api.nvim_win_set_cursor(0, { row, #keep - 1 })

      -- 原生 p 语义：字符型贴在光标（末尾空格）后；不写任何寄存器
      vim.cmd('normal! "+p')
    end

    -- 对粘贴进来的块做一次 fm 式重排（整块移位→=→移回→=），让缩进与上下文对齐；
    -- 块范围按寄存器行数算（与 paste.lua 的 T 行粘贴同一套拆分）
    _G.reflow_range(row, row + #plines - 1)

    local nl = vim.api.nvim_buf_get_lines(0, pos[1] - 1, pos[1], false)[1] or ''
    view.lnum     = pos[1]
    view.col      = math.min(pos[2], math.max(#nl - 1, 0))
    view.curswant = view.col
    view.coladd   = 0
    vim.fn.winrestview(view)
  end, { desc = "清空当前行后粘贴（+ 寄存器）+ fm 对齐（光标不动）" })

  -- t[包裹字符]：覆盖包裹内内容；to[包裹字符]：覆盖整个包裹（含包裹符）
  for _, ch in ipairs(WRAP_CHARS) do
    local c = ch
    keymap.set("n", "t" .. c, function()
      if not wrapper_scope_ok(c) then return warn_outside_wrapper() end
      overwrite("vi" .. c)
    end, { desc = "用剪贴板覆盖包裹内内容（光标不动）" })
    keymap.set("n", "to" .. c, function()
      if not wrapper_scope_ok(c) then return warn_outside_wrapper() end
      overwrite("va" .. c)
    end, { desc = "用剪贴板覆盖整个包裹内容（含包裹符，光标不动）" })
  end

  -- 函数 / 类：tm/tom（函数内/整个函数）、tc/toc（类内/整个类）
  for _, key in ipairs(TS_KEYS) do
    local k = key
    keymap.set("n", "t" .. k, function() overwrite_ts(k, false) end,
      { desc = "用剪贴板覆盖" .. TS_QUERIES[k].label .. "内部（光标不动）" })
    keymap.set("n", "to" .. k, function() overwrite_ts(k, true) end,
      { desc = "用剪贴板覆盖整个" .. TS_QUERIES[k].label .. "（光标不动）" })
  end

  -- t; / to;：自动识别光标所在最内层包裹符
  keymap.set("n", "t;", function()
    local ch = innermost_wrapper_char()
    if not ch then return warn_outside_wrapper() end
    if not pair_range(ch, true) then return end
    overwrite("vi" .. ch)
  end, { desc = "用剪贴板覆盖光标所在最内层包裹内内容（自动识别包裹符，光标不动）" })
  keymap.set("n", "to;", function()
    local ch = innermost_wrapper_char()
    if not ch then return warn_outside_wrapper() end
    overwrite("va" .. ch)
  end, { desc = "用剪贴板覆盖光标所在最内层整个包裹内容（含包裹符，自动识别，光标不动）" })

  -- tA：用寄存器中的文本覆盖当前文件全部内容
  keymap.set("n", "tA", function()
    if not vim.bo.modifiable then return end
    local src = vim.fn.getreg('"')
    if src == '' then return end
    local lines = vim.split(src, '\n', { plain = true })
    if #lines > 1 and lines[#lines] == '' then table.remove(lines) end
    if #lines == 0 then lines = { '' } end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  end, { desc = "用寄存器中的文本覆盖当前文件全部内容" })
end

-- ===== c：复制（n 模式 + Avante 缓冲区 i 模式）=====
-- 复制粘贴：统一执行 normal! 命令后保持光标原位
local function keep_pos_yank(cmd)
  return function()
    local pos = vim.api.nvim_win_get_cursor(0)
    vim.cmd('normal! ' .. cmd)
    vim.api.nvim_win_set_cursor(0, pos)
  end
end
-- { lhs, normal! 命令, 可选 desc }
local yank_maps = {
  { "c,", "v^y", "复制行首到光标（含光标字符）" }, -- 复制到行首
  { "c.", "v$y", "复制光标到行尾（含光标字符）" }, -- 复制到行尾
  { "cj", "yiw" },                                 -- 复制单词
  { "cl", "^y$" },                                 -- 复制当前行全部字符
  { "C",  "yy" },                                  -- 复制当前行
}
for _, m in ipairs(yank_maps) do
  keymap.set("n", m[1], keep_pos_yank(m[2]), m[3] and { desc = m[3] } or {})
end

-- 包裹字符：cX 复制内层，coX 复制整个包裹；不在作用域则报警
for _, c in ipairs(WRAP_CHARS) do
  local w = c
  local cmd = (w == '(') and 'vi(y' or ('yi' .. w)
  keymap.set("n", "c" .. w, guarded_wrapper(w, function()
    keep_pos_yank(cmd)()
  end))
  keymap.set("n", "co" .. w, guarded_wrapper(w, function()
    keep_pos_yank('ya' .. w)()
  end))
end

-- 函数 / 类：cm/com（函数内/整个函数）、cc/coc（类内/整个类）
for _, key in ipairs(TS_KEYS) do
  local k = key
  local function copy_ts(outer)
    local pos = vim.api.nvim_win_get_cursor(0)
    if not ts_select(k, outer) then return end
    vim.cmd('normal! y')
    vim.api.nvim_win_set_cursor(0, pos)
  end
  keymap.set("n", "c" .. k, function() copy_ts(false) end,
    { desc = "复制" .. TS_QUERIES[k].label .. "内部（光标不动）" })
  keymap.set("n", "co" .. k, function() copy_ts(true) end,
    { desc = "复制整个" .. TS_QUERIES[k].label .. "（光标不动）" })
end

-- Avante 的聊天缓冲区（输入框 AvanteInput/AvantePromptInput、结果 Avante）默认处于插入模式，
-- 上面的复制动作只注册在 n 模式，在 chat buffer 里按这些键只会把字符输入进去。
-- 为 Avante 的缓冲区额外注册一份同函数的 i 模式 buffer-local 映射，让动作在 chat buffer 中直接生效。
do
  local copy_lhses = {
    "c,", "c.", "cj", "cl", "C",
    'c"', 'co"', "c'", "co'", "c[", "co[", "c{", "co{", "c(", "co(", "c<", "co<",
    "cm", "com", "cc", "coc",
  }
  local group = vim.api.nvim_create_augroup("UserAvanteCopyKeys", { clear = true })

  -- Avante 侧栏窗口的 winhighlight 里把 CursorLine 映射成 Normal，而全局开了 cursorline=true，
  -- 这会让 small_alter.lua 中 TextYankPost 的视觉高亮（Visual extmark）没有效果。
  -- 侧栏本来就不显示 cursorline，直接关掉，让复制后的高亮能显示出来。
  local hl_fts = { Avante = true, AvanteInput = true }
  local function disable_cursorline(win)
    if vim.api.nvim_win_is_valid(win) then vim.wo[win].cursorline = false end
  end

  vim.keymap.set("v", "c", function() -- 复制选中内容
    local save_cursor = vim.api.nvim_win_get_cursor(0)
    -- 获取可视选区范围并复制，不触发按键、不跳光标
    vim.cmd("normal! y")
    vim.api.nvim_win_set_cursor(0, save_cursor)
  end)



  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = { "Avante", "AvanteInput", "AvantePromptInput" },
    callback = function(ev)
      for _, lhs in ipairs(copy_lhses) do
        local m = vim.fn.maparg(lhs, "n", false, true)
        if type(m) == "table" and type(m.callback) == "function" then
          vim.keymap.set("i", lhs, m.callback, { buffer = ev.buf, desc = m.desc })
        end
      end
      if hl_fts[vim.bo[ev.buf].filetype] then
        for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do disable_cursorline(win) end
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "BufWinEnter", "WinEnter" }, {
    group = group,
    callback = function()
      local buf = vim.api.nvim_get_current_buf()
      if hl_fts[vim.bo[buf].filetype] then
        disable_cursorline(vim.api.nvim_get_current_win())
      end
    end,
  })
end

-- ===== s：包围前缀 Nop / 左右包裹 =====
keymap.set("n", "s", "<Nop>")
keymap.set("v", "s", "<Nop>")

-- nvim-surround
-- vim.keymap.set("n", "<leader>s", "ysiw", { remap = true }) -- 添加包围 + '  "  [ ...
-- vim.keymap.set("v", "<leader>s", "S", { remap = true })
vim.keymap.set("n", "s^", "v^S", { remap = true }) -- 包裹左侧
vim.keymap.set("n", "s$", "v$S", { remap = true }) -- 包裹右侧

-- ===== ds：智能删除包裹字符 =====
-- ===========================================================================
-- ds：智能删除包裹字符（n 模式）
-- 作用域为通用域：光标必须在包裹字符上或其内部（最内层配对）；否则底行报警。
-- 光标严格在内部时保持相对内容位置；在包裹字符上时保持绝对位置。
-- 包裹字符：() [] {} <> 和引号 " ' `
-- ===========================================================================

local OPEN  = { ['('] = ')', ['['] = ']', ['{'] = '}', ['<'] = '>' }
local CLOSE = { [')'] = '(', [']'] = '[', ['}'] = '{', ['>'] = '<' }
local QUOTE = { ['"'] = true, ["'"] = true, ['`'] = true }

local function is_wrap(c)
  return OPEN[c] ~= nil or CLOSE[c] ~= nil or QUOTE[c] ~= nil
end

-- 找出当前行所有合法配对，返回 { a=开字符0基列, b=闭字符0基列, ch=开字符 } 的列表
local function legal_pairs(line)
  local found, stack = {}, {}
  for i = 1, #line do
    local c = line:sub(i, i)
    if OPEN[c] then
      stack[#stack + 1] = { c, i - 1 }
    elseif CLOSE[c] then
      local top = stack[#stack]
      if top and OPEN[top[1]] == c then
        found[#found + 1] = { a = top[2], b = i - 1, ch = top[1] }
        stack[#stack] = nil
      end
    end
  end
  -- 引号：同种引号按 1-2、3-4… 成对
  for q in pairs(QUOTE) do
    local positions = {}
    for i = 1, #line do
      if line:sub(i, i) == q then positions[#positions + 1] = i - 1 end
    end
    for k = 1, #positions - 1, 2 do
      found[#found + 1] = { a = positions[k], b = positions[k + 1], ch = q }
    end
  end
  return found
end

-- 包含光标的配对（a <= col <= b），取跨度最小的（最内层）
local function containing_pair(pairs, col)
  local best = nil
  for _, p in ipairs(pairs) do
    if p.a <= col and col <= p.b then
      if not best or (p.b - p.a) < (best.b - best.a) then best = p end
    end
  end
  return best
end

-- 最近的合法配对（距离取到两个边界字符的较近者）
local function nearest_pair(pairs, col)
  local best, bestdist = nil, math.huge
  for _, p in ipairs(pairs) do
    local dist = math.min(math.abs(col - p.a), math.abs(col - p.b))
    if dist < bestdist then
      best, bestdist = p, dist
    end
  end
  return best
end

-- 最近的单个包裹字符位置（0 基）；没有则 nil
local function nearest_wrap_pos(line, col)
  local best, bestdist = nil, math.huge
  for i = 1, #line do
    local c = line:sub(i, i)
    if is_wrap(c) then
      local dist = math.abs((i - 1) - col)
      if dist < bestdist then
        best, bestdist = i - 1, dist
      end
    end
  end
  return best
end

-- 删除配对 [a, b]（0 基闭区间），保留中间内容
local function delete_pair(line, a, b)
  return line:sub(1, a) .. line:sub(a + 2, b) .. line:sub(b + 2)
end

-- 配对删除后的光标落点
--   在开/闭字符上 -> 绝对位置不变；严格在内部 -> 相对内容位置不变
local function pair_target(col, p)
  if col == p.a or col == p.b then
    return col
  end
  -- 严格在内部：删除开字符后内容整体左移 1 列，新列 = 原列 - 1
  return col - 1
end

-- 光标在配对之外时：只删两个边界字符，内容保留
--   光标在配对右侧 -> 左移 2 列（落在原字符上）；在左侧 -> 不变
local function outside_target(col, p)
  if p.b < col then
    return col - 2
  end
  return col
end

local function smart_ds()
  if not vim.bo.modifiable then return end

  local pos = vim.api.nvim_win_get_cursor(0)
  local row, col = pos[1], pos[2]
  local line = vim.api.nvim_get_current_line()

  local cp = containing_pair(legal_pairs(line), col)
  if not cp then
    warn_outside_wrapper()
    return
  end

  local newline = delete_pair(line, cp.a, cp.b)
  vim.api.nvim_set_current_line(newline)
  local target = pair_target(col, cp)
  target = math.max(0, math.min(target, math.max(#newline - 1, 0)))
  vim.api.nvim_win_set_cursor(0, { row, target })
end

vim.keymap.set('n', 'ds', smart_ds, { desc = 'ds: 删除包含光标/最近的合法包裹字符' })

-- ===== s / z / so / 通配符 ; 包裹动作 / 包裹范围工具 =====
-- 包围
-- normal
-- NOTE: 这 6 个包围映射依赖 iw_range()，在 iw_range 定义之后才注册（见下方 do 块）。
-- 旧实现用 `normal ysiw*` 依赖 nvim-surround 的 `ys` 操作符；本配置未安装 nvim-surround，
-- 导致 `ys` 不存在、映射静默失效，故改为用 iw_range 自实现包裹 word。








-- 左包裹符 → 右包裹符；未登记过的字符两边用同一个（如 # → val#）
local SI_PAIRS = {
  ['('] = ')', ['['] = ']', ['{'] = '}', ['<'] = '>',
  ['"'] = '"', ["'"] = "'", ['`'] = '`',
}
-- 读底行输入并解析 → { open, close, prefix }；Esc / 空输入返回 nil
local function si_parse()
  local raw = vim.trim(vim.fn.input(':surround and insert: '))
  if raw == '' then return nil end

  local first, rest = raw:match('^([^%s]+)%s*(.*)$')   -- 第一个参数 / 其余部分
  if not first then return nil end
  rest = vim.trim(rest or '')

  return {
    open   = first,
    close  = SI_PAIRS[first] or first,   -- 未登记的多字符（如 **）两边用同一个
    prefix = rest,                       -- 没空格 → 空串 → 只包裹，不前插
  }
end
-- 与 iw / yiw 一致的范围（1-based 闭区间）
local function iw_range(line, pos)
  local function kind(i)
    local ch = line:sub(i, i)
    if ch == '' then return nil end
    if ch == ' ' or ch == '\t' then return 'space' end
    if vim.fn.match(ch, '\\k') == 0 then return 'word' end
    return 'other'
  end

  pos = math.min(pos, #line)
  local k = kind(pos)
  if k == nil then return nil end

  local l, r = pos, pos
  while l > 1 and kind(l - 1) == k do l = l - 1 end
  while r < #line and kind(r + 1) == k do r = r + 1 end
  return { l = l, r = r }
end

-- 包围 s[ s{ s( s< s" s'：用 iw_range 包裹光标下的 word
-- （替代旧实现 `normal ysiw*`；本配置未装 nvim-surround，`ys` 不存在会静默失效）
-- 用 do 块隔离新局部，避免主 chunk 局部变量过多
do
  local function wrap_word(open, close)
    local cur  = vim.api.nvim_win_get_cursor(0)
    local row, col = cur[1], cur[2]               -- 行(1基) / 列(0基字节)
    local line = vim.api.nvim_get_current_line()
    if line == '' then return end
    local rng = iw_range(line, math.min(col + 1, #line))
    if not rng then return end
    local new_line = line:sub(1, rng.l - 1) .. open
      .. line:sub(rng.l, rng.r) .. close .. line:sub(rng.r + 1)
    vim.api.nvim_buf_set_lines(0, row - 1, row, false, { new_line })
    -- 开符号插在 word 前，word 内字符整体右移 #open；光标随之右移
    vim.api.nvim_win_set_cursor(0, { row, math.min(col + #open, #new_line) })
  end
  vim.keymap.set("n", "s[", function() wrap_word("[", "]") end, { desc = "包围：[] 包裹 word" })
  vim.keymap.set("n", "s{", function() wrap_word("{", "}") end, { desc = "包围：{} 包裹 word" })
  vim.keymap.set("n", "s(", function() wrap_word("(", ")") end, { desc = "包围：() 包裹 word" })
  vim.keymap.set("n", "s<", function() wrap_word("<", ">") end, { desc = "包围：<> 包裹 word" })
  vim.keymap.set("n", 's"', function() wrap_word('"', '"') end, { desc = '包围："" 包裹 word' })
  vim.keymap.set("n", "s'", function() wrap_word("'", "'") end, { desc = "包围：'' 包裹 word" })
end

-- 对 [sl,sc]..[el,ec]（1-based 闭区间，字节列）执行：prefix + open + 原内容 + close
-- cur 为原光标 {row, col0}，用于同步调整光标位置
local function si_apply(spec, sl, sc, el, ec, cur)
  local first = vim.api.nvim_buf_get_lines(0, sl - 1, sl, false)[1]
  local last  = vim.api.nvim_buf_get_lines(0, el - 1, el, false)[1]
  if first == nil or last == nil then return end
  sc = math.max(sc, 1)
  ec = math.min(ec, #last)
  if sl == el and sc > ec then return end

  local row, ccol = cur[1], cur[2]
  local open_len, close_len = #spec.open, #spec.close
  if sl == el then
    local new_line = first:sub(1, sc - 1) .. spec.prefix .. spec.open
      .. first:sub(sc, ec) .. spec.close .. first:sub(ec + 1)
    vim.api.nvim_buf_set_lines(0, sl - 1, sl, false, { new_line })
    local pos = ccol + 1
    local shift
    if pos < sc then
      shift = 0
    elseif pos <= ec then
      shift = #spec.prefix + open_len
    else
      shift = #spec.prefix + open_len + close_len
    end
    vim.api.nvim_win_set_cursor(0, { sl, math.min(ccol + shift, #new_line) })
  else
    local new_first = first:sub(1, sc - 1) .. spec.prefix .. spec.open .. first:sub(sc)
    local new_last  = last:sub(1, ec) .. spec.close .. last:sub(ec + 1)
    vim.api.nvim_buf_set_lines(0, sl - 1, sl, false, { new_first })
    vim.api.nvim_buf_set_lines(0, el - 1, el, false, { new_last })
    if row == sl and (ccol + 1) >= sc then
      vim.api.nvim_win_set_cursor(0, { sl, math.min(ccol + #spec.prefix + open_len, #new_first) })
    end
  end
end

-- 行内/多行动词位置（1-based 行列），用于取得 ^ / $ 的位置
local function motion_pos(cmd)
  local view = vim.fn.winsaveview()
  vim.cmd('normal! ' .. cmd)
  local p = vim.fn.getpos('.')
  vim.fn.winrestview(view)
  return p[2], p[3]
end

local function make_range(sl, sc, el, ec, cur)
  if sl > el or (sl == el and sc > ec) then
    sl, sc, el, ec = el, ec, sl, sc
  end
  return { sl = sl, sc = sc, el = el, ec = ec, cur = cur }
end

local function range_word()
  local cur = vim.api.nvim_win_get_cursor(0)
  local row, col = cur[1], cur[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if line == nil or line == '' then return nil end
  local rng = iw_range(line, math.min(col + 1, #line))
  if not rng then return nil end
  return { sl = row, sc = rng.l, el = row, ec = rng.r, cur = cur }
end

local function range_char()
  local cur = vim.api.nvim_win_get_cursor(0)
  local row, col = cur[1], cur[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if line == nil or line == '' then return nil end
  local pos = col + 1
  if pos > #line then return nil end
  local ch = vim.fn.strcharpart(line:sub(pos), 0, 1)
  if ch == '' then return nil end
  return { sl = row, sc = pos, el = row, ec = pos + #ch - 1, cur = cur }
end

local function range_line()
  local cur = vim.api.nvim_win_get_cursor(0)
  local row = cur[1]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if line == nil or line == '' then return nil end
  local _, c1 = motion_pos('^')
  local _, c2 = motion_pos('$')
  return make_range(row, c1, row, c2, cur)
end

local function range_to_eol()
  local cur = vim.api.nvim_win_get_cursor(0)
  local row, col = cur[1], cur[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if line == nil or line == '' then return nil end
  local _, c2 = motion_pos('$')
  return make_range(row, col + 1, row, c2, cur)
end

local function range_to_bol()
  local cur = vim.api.nvim_win_get_cursor(0)
  local row, col = cur[1], cur[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if line == nil or line == '' then return nil end
  local _, c1 = motion_pos('^')
  return make_range(row, col + 1, row, c1, cur)
end

local function cursor_in_pair(op, cl, cur)
  local row, c = cur[1], cur[2] + 1
  if row < op[1] or row > cl[1] then return false end
  if row == op[1] and c < op[2] then return false end
  if row == cl[1] and c > cl[2] then return false end
  return true
end

local function pair_range_bracket(ch, inner)
  local o, c
  if ch == '(' then o, c = '(', ')'
  elseif ch == '[' then o, c = '\\[', '\\]'
  elseif ch == '{' then o, c = '{', '}'
  elseif ch == '<' then o, c = '<', '>'
  else return nil end
  local cur = vim.api.nvim_win_get_cursor(0)
  local pb = vim.fn.searchpairpos(o, '', c, 'bWn')
  local op = (pb[1] > 0) and pb or vim.fn.searchpairpos(o, '', c, 'bcWn')
  local pf = vim.fn.searchpairpos(o, '', c, 'Wn')
  local cl = (pf[1] > 0) and pf or vim.fn.searchpairpos(o, '', c, 'cWn')
  if op[1] <= 0 or cl[1] <= 0 or not cursor_in_pair(op, cl, cur) then return nil end
  if not inner then
    return { sl = op[1], sc = op[2], el = cl[1], ec = cl[2], cur = cur }
  end
  local sl, sc = op[1], op[2] + 1
  local el, ec = cl[1], cl[2] - 1
  local first = vim.api.nvim_buf_get_lines(0, sl - 1, sl, false)[1] or ''
  if sc > #first then sl, sc = sl + 1, 1 end
  if ec < 1 then
    el = el - 1
    local last = vim.api.nvim_buf_get_lines(0, el - 1, el, false)[1] or ''
    ec = #last
  end
  if sl > el or (sl == el and sc > ec) then return nil end
  return { sl = sl, sc = sc, el = el, ec = ec, cur = cur }
end

local function pair_range_quote(ch, inner)
  local cur = vim.api.nvim_win_get_cursor(0)
  local row, col = cur[1], cur[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if line == nil or line == '' then return nil end
  local pos = col + 1
  local positions = {}
  for i = 1, #line do
    if line:sub(i, i) == ch then
      local bs, j = 0, i - 1
      while j >= 1 and line:sub(j, j) == '\\' do bs = bs + 1; j = j - 1 end
      if bs % 2 == 0 then positions[#positions + 1] = i end
    end
  end
  local open_i, close_i
  for i = 1, #positions - 1, 2 do
    local o, c = positions[i], positions[i + 1]
    if pos >= o and pos <= c then open_i, close_i = o, c; break end
  end
  if not open_i then return nil end
  if inner then
    if close_i - 1 < open_i + 1 then return nil end
    return { sl = row, sc = open_i + 1, el = row, ec = close_i - 1, cur = cur }
  end
  return { sl = row, sc = open_i, el = row, ec = close_i, cur = cur }
end

pair_range = function(ch, inner)
  if ch == '"' or ch == "'" then return pair_range_quote(ch, inner) end
  return pair_range_bracket(ch, inner)
end

local function si_map_n(lhs, get_range, desc)
  keymap.set('n', lhs, function()
    local r = get_range()
    if not r then return end
    local spec = si_parse()
    if not spec then return end
    si_apply(spec, r.sl, r.sc, r.el, r.ec, r.cur or vim.api.nvim_win_get_cursor(0))
  end, desc and { desc = desc } or {})
end

si_map_n('zj', range_word, '包裹并前插内容 (word)')
si_map_n('zk', range_char, '包裹并前插内容 (光标下字符)')
si_map_n('zl', range_line, '包裹并前插内容 (当前行 ^..$)')
si_map_n('z.', range_to_eol, '包裹并前插内容 (光标到 $)')
si_map_n('z,', range_to_bol, '包裹并前插内容 (光标到 ^)')

for _, ch in ipairs(WRAP_CHARS) do
  local c = ch
  si_map_n('z' .. c, function() return wrapper_range_guarded(c, true) end, '包裹并前插内容 (内层 ' .. c .. ')')
  si_map_n('zo' .. c, function() return wrapper_range_guarded(c, false) end, '包裹并前插内容 (整体 ' .. c .. ')')
end

-- 获取光标所在最内层包裹字符及其完整范围（含包裹符；含光标在包裹符上的情况）
innermost_wrapper_char = function()
  local function contains(outer, inner)
    local ostart = outer.sl < inner.sl or (outer.sl == inner.sl and outer.sc <= inner.sc)
    local oend   = outer.el > inner.el or (outer.el == inner.el and outer.ec >= inner.ec)
    return ostart and oend
  end

  local best_ch, best
  for _, ch in ipairs({ '"', "'", '[', '{', '(', '<' }) do
    local r = pair_range(ch, false)
    if r then
      if not best then
        best_ch, best = ch, r
      elseif contains(best, r) and not contains(r, best) then
        best_ch, best = ch, r
      end
    end
  end
  return best_ch, best
end

-- so[包裹字符]：若光标在最内层包裹范围内（含包裹符上），用输入字符包裹整个该范围
-- 光标套多层包裹时只作用于最内层，不管外层。
do
  local function surround_outer(target)
    local _, r = innermost_wrapper_char()
    if not r then return end
    local spec = { prefix = '', open = target, close = SI_PAIRS[target] or target }
    si_apply(spec, r.sl, r.sc, r.el, r.ec, r.cur or vim.api.nvim_win_get_cursor(0))
  end

  for _, ch in ipairs({ '"', "'", '[', '{', '(', '<' }) do
    local c = ch
    keymap.set('n', 'so' .. c, function() surround_outer(c) end,
      { desc = '包围光标所在最内层包裹范围：' .. c })
  end
end

-- 通配符 ;：对光标所在最内层包裹执行原 [c d r x t f][o null]{sr} 动作
do
  local function one_wrapper(inner)
    local ch = innermost_wrapper_char()
    if not ch then
      warn_outside_wrapper()
      return nil
    end
    if not pair_range(ch, inner) then return nil end
    return ch
  end

  -- c;：复制内层；co;：复制整个包裹
  keymap.set('n', 'c;', function()
    local ch = one_wrapper(true)
    if not ch then return end
    local cmd = (ch == '(') and 'vi(y' or ('yi' .. ch)
    keep_pos_yank(cmd)()
  end, { desc = '复制光标所在最内层包裹内的内容（自动识别包裹符）' })
  keymap.set('n', 'co;', function()
    local ch = one_wrapper(false)
    if not ch then return end
    keep_pos_yank('ya' .. ch)()
  end, { desc = '复制光标所在最内层整个包裹（含包裹符，自动识别）' })

  -- d;：删除内层；do;：删除整个包裹（黑洞寄存器）
  keymap.set('n', 'd;', function()
    local ch = one_wrapper(true)
    if not ch then return end
    vim.cmd('normal! "_di' .. ch)
  end, { desc = '删除光标所在最内层包裹内的内容（自动识别包裹符）' })
  keymap.set('n', 'do;', function()
    local ch = one_wrapper(false)
    if not ch then return end
    vim.cmd('normal! "_da' .. ch)
  end, { desc = '删除光标所在最内层整个包裹（含包裹符，自动识别）' })

  -- r;：删除内层并插入；ro;：删除整个包裹并插入
  keymap.set('n', 'r;', function()
    local ch = one_wrapper(true)
    if not ch then return end
    vim.cmd('normal! "_di' .. ch)
    vim.cmd('startinsert')
  end, { desc = '删除光标所在最内层包裹内内容并插入（自动识别包裹符）' })
  keymap.set('n', 'ro;', function()
    local ch = one_wrapper(false)
    if not ch then return end
    vim.cmd('normal! "_da' .. ch)
    vim.cmd('startinsert')
  end, { desc = '删除光标所在最内层整个包裹并插入（自动识别包裹符）' })

  -- x;：剪切内层；xo;：剪切整个包裹（写入无名寄存器）
  keymap.set('n', 'x;', function()
    local ch = one_wrapper(true)
    if not ch then return end
    vim.cmd('normal! di' .. ch)
  end, { desc = '剪切光标所在最内层包裹内的内容（自动识别包裹符）' })
  keymap.set('n', 'xo;', function()
    local ch = one_wrapper(false)
    if not ch then return end
    vim.cmd('normal! da' .. ch)
  end, { desc = '剪切光标所在最内层整个包裹（含包裹符，自动识别）' })
end

-- v 模式：包裹选中的内容
local function si_visual()
  local vmode = vim.fn.visualmode()

  -- 先退出 visual，'< '>' 才会记录本次选区
  local esc = vim.api.nvim_replace_termcodes('<Esc>', true, false, true)
  vim.api.nvim_feedkeys(esc, 'x', false)

  local s, e = vim.fn.getpos("'<"), vim.fn.getpos("'>")
  local sl, sc = s[2], s[3]
  local el, ec = e[2], e[3]

  local first = vim.api.nvim_buf_get_lines(0, sl - 1, sl, false)[1]
  local last  = vim.api.nvim_buf_get_lines(0, el - 1, el, false)[1]
  if first == nil or last == nil then return end

  if vmode == 'V' then
    sc = 1
    ec = #last
  end
  sc = math.max(sc, 1)
  ec = math.min(ec, #last)
  if sl == el and sc > ec then return end

  local spec = si_parse()
  if not spec then return end

  -- 同样：表 {row, col}，必须下标取
  local cur   = vim.api.nvim_win_get_cursor(0)
  local row   = cur[1]
  local ccol  = cur[2]                -- 0-based

  if sl == el then
    local new_line = first:sub(1, sc - 1) .. spec.prefix .. spec.open
      .. first:sub(sc, ec) .. spec.close .. first:sub(ec + 1)
    vim.api.nvim_buf_set_lines(0, sl - 1, sl, false, { new_line })

    local pos = ccol + 1
    local shift
    if pos < sc then
      shift = 0
    elseif pos <= ec then
      shift = #spec.prefix + 1
    else
      shift = #spec.prefix + 2
    end
    vim.api.nvim_win_set_cursor(0, { sl, math.min(ccol + shift, #new_line) })
  else
    local new_first = first:sub(1, sc - 1) .. spec.prefix .. spec.open .. first:sub(sc)
    local new_last  = last:sub(1, ec) .. spec.close .. last:sub(ec + 1)
    vim.api.nvim_buf_set_lines(0, sl - 1, sl, false, { new_first })
    vim.api.nvim_buf_set_lines(0, el - 1, el, false, { new_last })

    if row == sl and (ccol + 1) >= sc then
      vim.api.nvim_win_set_cursor(0, { sl, math.min(ccol + #spec.prefix + 1, #new_first) })
    end
  end
end

vim.keymap.set('v', 'z', si_visual, { desc = '包裹并前插内容 (选区)' })






-- visual：包裹选区（自带实现，不依赖 nvim-surround 的 visual S）
-- 先退出 visual，用 '< '>' 取本次选区，再就地插入左右符号。
-- wrap_visual 把 open/close 包在选区首尾；行模式 `s{` 额外做 K&R 拼行。
do
  local esc = vim.api.nvim_replace_termcodes('<Esc>', true, false, true)

  -- 退出 visual 并返回选区信息（失败返回 nil）
  local function visual_range()
    local vmode = vim.fn.mode()                  -- 'v' / 'V' / '\22'
    vim.api.nvim_feedkeys(esc, 'x', false)       -- 退出后 '< '>' 才记录本次选区
    local s, e = vim.fn.getpos("'<"), vim.fn.getpos("'>")
    local sl, sc = s[2], s[3]
    local el, ec = e[2], e[3]
    if sl <= 0 or el <= 0 then return nil end
    local first = vim.api.nvim_buf_get_lines(0, sl - 1, sl, false)[1]
    local last  = vim.api.nvim_buf_get_lines(0, el - 1, el, false)[1]
    if first == nil or last == nil then return nil end
    if vmode == 'V' then sc = 1; ec = #last end
    sc = math.max(sc, 1)
    ec = math.min(ec, #last)
    if sl == el and sc > ec then return nil end
    return { sl = sl, sc = sc, el = el, ec = ec, vmode = vmode,
             first = first, last = last }
  end

  local function wrap_visual(open, close)
    local r = visual_range()
    if not r then return end
    local cur = vim.api.nvim_win_get_cursor(0)
    local row, ccol = cur[1], cur[2]
    if r.sl == r.el then
      local new_line = r.first:sub(1, r.sc - 1) .. open
        .. r.first:sub(r.sc, r.ec) .. close .. r.first:sub(r.ec + 1)
      vim.api.nvim_buf_set_lines(0, r.sl - 1, r.sl, false, { new_line })
      local pos = ccol + 1
      local shift
      if pos < r.sc then shift = 0
      elseif pos <= r.ec then shift = #open
      else shift = #open + #close end
      vim.api.nvim_win_set_cursor(0, { r.sl, math.min(ccol + shift, math.max(#new_line - 1, 0)) })
    else
      local new_first = r.first:sub(1, r.sc - 1) .. open .. r.first:sub(r.sc)
      local new_last  = r.last:sub(1, r.ec) .. close .. r.last:sub(r.ec + 1)
      vim.api.nvim_buf_set_lines(0, r.sl - 1, r.sl, false, { new_first })
      pcall(vim.cmd, 'undojoin')
      vim.api.nvim_buf_set_lines(0, r.el - 1, r.el, false, { new_last })
      if row == r.sl and (ccol + 1) >= r.sc then
        vim.api.nvim_win_set_cursor(0, { r.sl, math.min(ccol + #open, math.max(#new_first - 1, 0)) })
      end
    end
  end

  -- 行模式 `{}`：上一行非空则把 { 拼到上一行末尾、} 单独一行（K&R）；否则 { } 各占一行
  local function wrap_brace_linewise()
    local r = visual_range()
    if not r then return end
    local cur = vim.api.nvim_win_get_cursor(0)
    local row, ccol = cur[1], cur[2]
    local prev = (r.sl > 1)
      and (vim.api.nvim_buf_get_lines(0, r.sl - 2, r.sl - 1, false)[1] or '') or ''
    if r.sl > 1 and vim.trim(prev) ~= '' then
      local new_prev = (prev:gsub('%s+$', '')) .. ' {'
      vim.api.nvim_buf_set_lines(0, r.sl - 2, r.sl - 1, false, { new_prev })
      pcall(vim.cmd, 'undojoin')
      vim.api.nvim_buf_set_lines(0, r.el, r.el, false, { '}' })
      pcall(vim.api.nvim_win_set_cursor, 0, { row, ccol })
    else
      vim.api.nvim_buf_set_lines(0, r.sl - 1, r.sl - 1, false, { '{' })
      pcall(vim.cmd, 'undojoin')
      vim.api.nvim_buf_set_lines(0, r.el + 1, r.el + 1, false, { '}' })
      pcall(vim.api.nvim_win_set_cursor, 0, { row + 1, ccol })
    end
  end

  vim.keymap.set("v", "s[", function() wrap_visual("[", "]") end, { desc = "包围：[] 包裹选区" })
  vim.keymap.set("v", "s{", function()
    if vim.fn.mode() == 'V' then wrap_brace_linewise() else wrap_visual("{", "}") end
  end, { desc = "包围：{} 包裹选区（行模式 K&R 拼行）" })
  vim.keymap.set("v", "s(", function() wrap_visual("(", ")") end, { desc = "包围：() 包裹选区" })
  vim.keymap.set("v", "s<", function() wrap_visual("<", ">") end, { desc = "包围：<> 包裹选区" })
  vim.keymap.set("v", 's"', function() wrap_visual('"', '"') end, { desc = '包围："" 包裹选区' })
  vim.keymap.set("v", "s'", function() wrap_visual("'", "'") end, { desc = "包围：'' 包裹选区" })
end

-- | 普通模式：添加环绕 | `ys{motion}{char}` | `ysiw"` → `hello` → `"hello"` |
-- | 可视模式：添加环绕 | `S{char}` | 选中 `hello` 按 `S"` → `"hello"` |""
-- | 普通模式：删除环绕 | `ds{char}` | `"hello"` 按 `ds"` → `hello` |
-- | 普通模式：更改环绕 | `cs{old}{new}` | `"hello"` 按 `cs"'` → `'hello'` |
-- ysiwf用函数包裹当前单词 如ysiwf console.log -> console.log(hello)

-- ===== f / fo：当前文件内搜索包裹内容 =====
local builtin = require('telescope.builtin')
-- ===== f + 包裹字符：搜索光标所在包裹内的内容（不在包裹内则退回 <cword>）=====
-- 例：<今天晚上吃什么> 光标在 <> 上或以内，按 f< → 搜索「今天晚上吃什么」

-- 取 line 上光标所在的那对包裹里的内容；include_wrapper=true 时连同包裹符一起返回；取不到返回 nil
local function pair_inner(open, close, include_wrapper)
  local line = vim.api.nvim_get_current_line()
  local cur  = vim.api.nvim_win_get_cursor(0)[2] + 1   -- 光标下字符的 1-based 下标
  local len  = #line

  local function last_idx(from, ch)                    -- 从 from 往左找 ch
    for j = from, 1, -1 do
      if line:sub(j, j) == ch then return j end
    end
  end
  local function next_idx(from, ch)                    -- 从 from 往右找 ch
    for j = from, len do
      if line:sub(j, j) == ch then return j end
    end
  end
  local function match_open(from)                      -- 往左找配对的起始符（跳过同类嵌套）
    local depth = 0
    for j = from, 1, -1 do
      local c = line:sub(j, j)
      if c == close then depth = depth + 1
      elseif c == open then
        if depth == 0 then return j end
        depth = depth - 1
      end
    end
  end
  local function match_close(from)                     -- 往右找配对的结束符（跳过同类嵌套）
    local depth = 0
    for j = from, len do
      local c = line:sub(j, j)
      if c == open then depth = depth + 1
      elseif c == close then
        if depth == 0 then return j end
        depth = depth - 1
      end
    end
  end

  local open_idx, close_idx
  if open == close then
    -- 引号：靠「光标之前引号个数的奇偶」判断是否在串内
    local before, on = 0, line:sub(cur, cur) == open
    for j = 1, cur - 1 do
      if line:sub(j, j) == open then before = before + 1 end
    end
    if on and before % 2 == 0 then            -- 光标正是起始引号
      open_idx, close_idx = cur, next_idx(cur + 1, open)
    elseif on then                            -- 光标正是结束引号
      open_idx, close_idx = last_idx(cur - 1, open), cur
    elseif before % 2 == 1 then               -- 光标在串内
      open_idx, close_idx = last_idx(cur - 1, open), next_idx(cur, open)
    end
  else
    -- 括号：光标在结束符上时，起始符要从左边一位开始找
    local from = (line:sub(cur, cur) == close) and cur - 1 or cur
    open_idx = match_open(from)
    if open_idx then close_idx = match_close(open_idx + 1) end
  end

  if not open_idx or not close_idx then return nil end
  local text
  if include_wrapper then
    text = line:sub(open_idx, close_idx)               -- 连同两端包裹符
  else
    text = line:sub(open_idx + 1, close_idx - 1)       -- 去掉两端包裹符
  end
  text = text:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  return text ~= "" and text or nil
end

-- 取不到包裹内容就退回 <leader>fj 的 <cword> 行为
local function find_in_wrapper(open, close, include_wrapper)
  if not pair_range(open, false) then
    warn_outside_wrapper()
    return
  end
  local text = pair_inner(open, close, include_wrapper) or vim.fn.expand("<cword>")
  builtin.current_buffer_fuzzy_find({ default_text = text })
end
keymap.set("n", 'f"', function() find_in_wrapper('"', '"') end, { desc = '当前文件内搜索光标所在 "" 内的内容' })
keymap.set("n", "f'", function() find_in_wrapper("'", "'") end, { desc = "当前文件内搜索光标所在 '' 内的内容" })
keymap.set("n", "f<", function() find_in_wrapper("<", ">") end, { desc = "当前文件内搜索光标所在 <> 内的内容" })
keymap.set("n", "f[", function() find_in_wrapper("[", "]") end, { desc = "当前文件内搜索光标所在 [] 内的内容" })
keymap.set("n", "f{", function() find_in_wrapper("{", "}") end, { desc = "当前文件内搜索光标所在 {} 内的内容" })
keymap.set("n", "f(", function() find_in_wrapper("(", ")") end, { desc = "当前文件内搜索光标所在 () 内的内容" })
keymap.set("n", 'fo"', function() find_in_wrapper('"', '"', true) end, { desc = '当前文件内搜索光标所在 "" 范围（含引号）' })
keymap.set("n", "fo'", function() find_in_wrapper("'", "'", true) end, { desc = "当前文件内搜索光标所在 '' 范围（含引号）" })
keymap.set("n", "fo<", function() find_in_wrapper("<", ">", true) end, { desc = "当前文件内搜索光标所在 <> 范围（含尖括号）" })
keymap.set("n", "fo[", function() find_in_wrapper("[", "]", true) end, { desc = "当前文件内搜索光标所在 [] 范围（含方括号）" })
keymap.set("n", "fo{", function() find_in_wrapper("{", "}", true) end, { desc = "当前文件内搜索光标所在 {} 范围（含花括号）" })
keymap.set("n", "fo(", function() find_in_wrapper("(", ")", true) end, { desc = "当前文件内搜索光标所在 () 范围（含圆括号）" })
keymap.set("n", "f;", function()
  local ch = innermost_wrapper_char()
  if not ch then
    warn_outside_wrapper()
    return
  end
  find_in_wrapper(ch, SI_PAIRS[ch] or ch, false)
end, { desc = "当前文件内搜索光标所在最内层包裹内的内容（自动识别包裹符）" })
keymap.set("n", "fo;", function()
  local ch = innermost_wrapper_char()
  if not ch then
    warn_outside_wrapper()
    return
  end
  find_in_wrapper(ch, SI_PAIRS[ch] or ch, true)
end, { desc = "当前文件内搜索光标所在最内层包裹范围（含包裹符，自动识别）" })





-- rs: 替换最近的包裹字符 ------------------------------------------------------
-- rs 后阻塞，等待输入一个新字符：
--   ( [ { < " ' `   → 自动配成 ( ) [ ] { } < > "" '' ``
--   其它字符(如 a)  → 两侧都用该字符：a…a
--   输入右包裹字符(如 ) ) 也按左字符处理：) → (…)
-- 生效条件：光标在包裹字符上或在包裹字符内；多层嵌套时取最近(最内)的一对
-- Esc / Ctrl-C 取消；替换后光标仍停在原来的字符上，不偏移
local opener_to_closer = {
  ["("] = ")", ["["] = "]", ["{"] = "}", ["<"] = ">",
  ['"'] = '"', ["'"] = "'", ["`"] = "`",
}
local closer_to_opener = {
  [")"] = "(", ["]"] = "[", ["}"] = "{", [">"] = "<",
}
-- 包裹字符：() [] {} <>
local bracket_open = { ["("] = ")", ["["] = "]", ["{"] = "}", ["<"] = ">" }
local bracket_close = { [")"] = "(", ["]"] = "[", ["}"] = "{", [">"] = "<" }
-- 找光标所在的最近一对包裹字符
local function rs_find_pair()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  -- 每行行首在全文中的字节偏移
  local starts, len = {}, 0
  for i, line in ipairs(lines) do
    starts[i] = len
    len = len + #line + 1 -- +1 是换行符
  end
  local text = table.concat(lines, "\n")
  local cur = starts[row] + col -- 光标的绝对字节偏移
  -- 是否是转义字符（前面奇数个反斜杠）
  local function escaped(pos)
    local n, p = 0, pos - 1
    while p >= 0 and text:sub(p + 1, p + 1) == "\\" do
      n, p = n + 1, p - 1
    end
    return n % 2 == 1
  end
  -- 保存包含光标、且跨度最小(最内)的一对
  local best, best_span
  local function consider(open_off, close_off, open_ch, close_ch)
    if open_off <= cur and cur <= close_off then
      local span = close_off - open_off
      if not best_span or span < best_span then
        best_span = span
        best = { open_off, close_off, open_ch, close_ch }
      end
    end
  end
  local stack = {}  -- 未配对的左括号
  local qt = {}     -- 本行内已打开的引号（引号不跨行配对）
  local i = 0
  while i < #text do
    local ch = text:sub(i + 1, i + 1)
    if ch == "\n" then
      qt = {}
    elseif ch == '"' or ch == "'" or ch == "`" then
      if not escaped(i) then
        -- 向左找同类型的未闭合引号，构成一对；中间未闭合的异类引号丢弃
        local k
        for j = #qt, 1, -1 do
          if qt[j].ch == ch then
            k = j
            break
          end
        end
        if k then
          consider(qt[k].off, i, ch, ch)
          for j = #qt, k, -1 do qt[j] = nil end
        else
          qt[#qt + 1] = { ch = ch, off = i }
        end
      end
    elseif #qt == 0 and (bracket_open[ch] or bracket_close[ch]) then
      if bracket_open[ch] then
        stack[#stack + 1] = { off = i, ch = ch }
      else
        local top = stack[#stack]
        if top and bracket_open[top.ch] == ch then
          stack[#stack] = nil
          consider(top.off, i, top.ch, ch)
        end
      end
    end
    i = i + 1
  end
  if not best then return nil end
  -- 绝对偏移 → (行, 列)，列是 0 起的字节列
  local function to_pos(off)
    local lo, hi = 1, #lines
    while lo < hi do
      local mid = math.floor((lo + hi + 1) / 2)
      if starts[mid] <= off then lo = mid else hi = mid - 1 end
    end
    return lo, off - starts[lo]
  end
  local open_row, open_col = to_pos(best[1])
  local close_row, close_col = to_pos(best[2])
  return {
    open_row = open_row, open_col = open_col,
    close_row = close_row, close_col = close_col,
    open_ch = best[3], close_ch = best[4],
  }
end
-- rs 预览：把将要被替换的一对包裹字符高亮（白色字体 + 跟随 Visual 的底色）
local rs_hl_ns = vim.api.nvim_create_namespace("rs_wrap_preview")
local function rs_apply_hl()
  local visual = vim.api.nvim_get_hl(0, { name = "Visual", link = false })
  vim.api.nvim_set_hl(0, "RsWrapPair", { fg = "#ffffff", bg = visual.bg })
end
rs_apply_hl()
vim.api.nvim_create_autocmd("ColorScheme", { callback = rs_apply_hl })

local function rs_preview_show(buf, target)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  vim.api.nvim_buf_clear_namespace(buf, rs_hl_ns, 0, -1)
  local hl = { hl_group = "RsWrapPair", hl_mode = "combine", priority = 200 }
  vim.api.nvim_buf_set_extmark(buf, rs_hl_ns, target.open_row - 1, target.open_col,
    vim.tbl_extend("force", hl, { end_col = target.open_col + #target.open_ch }))
  vim.api.nvim_buf_set_extmark(buf, rs_hl_ns, target.close_row - 1, target.close_col,
    vim.tbl_extend("force", hl, { end_col = target.close_col + #target.close_ch }))
  -- getcharstr 阻塞前必须刷新，否则 extmark 高亮要等下次重绘才可见
  vim.cmd("redraw")
end

local function rs_preview_clear(buf)
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, rs_hl_ns, 0, -1)
    vim.cmd("redraw")
  end
end

vim.keymap.set("n", "rs", function()
  local target = rs_find_pair()
  if not target then
    vim.notify("not in wrappiing", vim.log.levels.WARN)
    return
  end
  local buf = vim.api.nvim_get_current_buf()
  -- 先高亮这一对字符，让用户看清将替换哪一对
  rs_preview_show(buf, target)
  -- 阻塞等待输入一个新包裹字符（单键，无需回车）
  local ok, input = pcall(vim.fn.getcharstr)
  rs_preview_clear(buf)  -- 无论输入什么（含 Esc/Ctrl-C）都先撤掉高亮
  if not ok or input == "" then return end
  local ch = vim.fn.strcharpart(input, 0, 1)
  local b = ch ~= "" and input:byte(1) or nil
  -- 控制字符 / 特殊键(K_SPECIAL 0x80 起) → 视为取消
  if not b or b < 32 or b == 127 or (b >= 128 and b < 194) then return end
  -- 输入右包裹字符(如 `)`)时按左字符处理：) → (…)
  local new_open = closer_to_opener[ch] or ch
  local new_close = opener_to_closer[new_open] or new_open
  if new_open == target.open_ch and new_close == target.close_ch then return end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  -- 先改右侧再改左侧：左侧替换不影响右侧列号，undojoin 让整对只占一次 u
  vim.api.nvim_buf_set_text(buf, target.close_row - 1, target.close_col,
    target.close_row - 1, target.close_col + #target.close_ch, { new_close })
  pcall(vim.cmd, "undojoin")
  vim.api.nvim_buf_set_text(buf, target.open_row - 1, target.open_col,
    target.open_row - 1, target.open_col + #target.open_ch, { new_open })
  -- 左包裹字符长度变化时补偿光标，保证仍停在原来的字符上
  if target.open_row == row and target.open_col < col then
    col = col + #new_open - #target.open_ch
  end
  pcall(vim.api.nvim_win_set_cursor, 0, { row, col })
end, { desc = "替换最近的包裹字符" })
