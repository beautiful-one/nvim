vim.g.mapleader = "." -- 设置空格为 leader 键
local keymap = vim.keymap --创建一个本地变量 keymap ，作为 vim.keymap 的简写
local map = vim.keymap.set
local M = {}









-- normal 模式按 <Esc> 清掉搜索高亮（:nohl）
keymap.set("n", "<Esc>", "<Esc><cmd>nohlsearch<CR><cmd>lua if _G.search_hl_clear then _G.search_hl_clear() end; vim.api.nvim_exec_autocmds('User',{pattern='SpaceJumpHlChange'})<CR>", { silent = true,
  desc = "clear search highlight" })






keymap.set("v", "d", "\"_d", { noremap = true })












-- 将当前行合并到上一行末尾
keymap.set("n", "<C-u>", "kJ")



-- 替换 r
keymap.set("n", ";", "r", { noremap = true, silent = true })


-- 缩进
keymap.set("n", "<S-Tab>", "<<")     --"向左缩进"
keymap.set("v", "<Tab>", ">gv")     -- 向右缩进
keymap.set("v", "<S-Tab>", "<gv")   -- 向左缩进







-- 增减窗口宽度改走底行短语：:w in 加宽 20 列 / :w de 减窄 20 列 / :w lv 宽度调平
-- （实现在 term_maps.lua 的 phrases 表；+ / _ 留给 space_jump 的行内快跳）


-- 特殊符号映射
keymap.set("n", "<leader>#", "i#", { noremap = true, silent = true })




-- Esc 退出插入模式：光标若停在 ^（首个非空白）左侧（例如在 ^ 处按 i 后直接 Esc
-- 会回退到 ^ 前一个字符），对齐回 ^，保证退出位置 >= ^
local insert_esc_grp = vim.api.nvim_create_augroup('insert_esc_snap', { clear = true })
vim.api.nvim_create_autocmd('InsertLeave', {
  group = insert_esc_grp,
  callback = function()
    local line = vim.api.nvim_get_current_line()
    local first = line:find('%S')                    -- 首个非空白列（1 基）
    if not first then return end                     -- 空行 / 纯空白行不动
    local cur = vim.api.nvim_win_get_cursor(0)
    if cur[2] + 1 < first then                       -- 光标在 ^ 左侧
      vim.api.nvim_win_set_cursor(0, { cur[1], first - 1 })
    end
  end,
})


keymap.set({ 'n', 'v' }, 'sh', 'b')
keymap.set({ 'n', 'v' }, 'sl', 'e')
keymap.set('n', 'I', function()
  -- 在同一个同步执行中完成移动，避免 'e' 和 'a' 两次光标跳动的视觉闪烁
  vim.cmd('normal! e')
  local pos = vim.api.nvim_win_get_cursor(0)
  -- 光标移到单词末尾后一位（append 的落点），再进入插入模式
  vim.api.nvim_win_set_cursor(0, { pos[1], pos[2] + 1 })
  vim.cmd('startinsert')
end, { desc = 'Append at end of word' })








-- 跳跃至行首/行尾

-- 正文起始列（1 基）：跳过 markdown 前缀 —— > 引用、-/*/+ 列表、1. 序号、[ ] 任务框
local function content_start(line)
  local i, n = 1, #line
  local function skip_ws()
    while i <= n and line:sub(i, i):match("%s") do i = i + 1 end
  end

  skip_ws()
  while i <= n and line:sub(i, i) == ">" do            -- > 引用（可嵌套，后面可跟空格）
    i = i + 1
    skip_ws()
  end

  local m = line:sub(i):match("^([%-%*%+]%s+)")        -- - / * / + 无序列表
        or line:sub(i):match("^(%d+[%.%)]%s+)")         -- 1. / 1) 有序列表
  if m then
    i = i + #m
    local task = line:sub(i):match("^(%[[ xX]%]%s+)")  -- [ ] / [x] 任务框
    if task then i = i + #task end
  end

  if i > n then              -- 整行只有前缀/空白：退回“首个非空白”（同 ^）
    return line:find("%S") or 1
  end
  return i
end

-- gh：跳到正文行首（不再停在 > 上）
keymap.set({ "n", "v" }, "fh", function()
  local line = vim.api.nvim_get_current_line()
  vim.api.nvim_win_set_cursor(0, { vim.api.nvim_win_get_cursor(0)[1], content_start(line) - 1 })
end, { noremap = true, silent = true, desc = "跳到正文行首" })

keymap.set("n", "fl", "$", { noremap = true, silent = true })
keymap.set("v", "fl", "$h", { noremap = true, silent = true })

-- 插入模式向左移动
keymap.set("i", "L", "<C-o>a", { noremap = true, silent = true })



keymap.set("n", "o", "o<ESC>", { noremap = true, silent = true })
keymap.set("n", "O", "O<ESC>", { noremap = true, silent = true })
keymap.set("i", "O", "<C-o>O<ESC>ddki<C-o>$<CR>", { noremap = true, silent = true })


-- 翻16行；底部不显示不存在的空行
do
  local STEP = 16

  -- true  → 滚动视图，光标保持原行号/列号不动（被滚出可视区时贴着屏幕边缘走，列不变）
  -- false → 视图滚多少行，光标同步走多少行（光标屏幕位置不变，原行为）
  local KEEP_CURSOR_ABS = true

  local function scroll_by(sign)
    return function()
      local win  = vim.api.nvim_get_current_win()
      local last = vim.api.nvim_buf_line_count(0)
      local h    = vim.api.nvim_win_get_height(win)          -- 窗口文本高度
      local n    = STEP * (vim.v.count > 0 and vim.v.count or 1) * sign

      local view = vim.fn.winsaveview()                      -- 含当前 topline / 光标
      local cur  = vim.api.nvim_win_get_cursor(win)          -- {行, 列}

      -- topline 夹在 [1, last-h+1]：最后一行贴底，下方不留不存在的空行
      local top = math.max(1, math.min(view.topline + n, math.max(last - h + 1, 1)))

      if KEEP_CURSOR_ABS then
        -- 光标行/列保持原值；仅当它将被滚出可视区时，让它贴到边界行（否则 Neovim 会把视图弹回光标处）
        local row = math.max(top, math.min(cur[1], top + h - 1))
        if row ~= cur[1] then
          vim.api.nvim_win_set_cursor(win, { row, cur[2] })
        end
        view.topline = top
        view.lnum    = row
        vim.fn.winrestview(view)
      else
        -- ★ 视图实际滚了多少行，光标就跟着走多少行 → 光标屏幕行/列不变
        local d   = top - view.topline
        local row = cur[1] + d

        vim.api.nvim_win_set_cursor(win, { row, cur[2] })       -- 光标列不变
        view.topline = top
        view.lnum    = row
        vim.fn.winrestview(view)
      end
    end
  end

  keymap.set({ 'n', 'v' }, '<', scroll_by(1),  { desc = '下翻 16 行' })
  keymap.set({ 'n', 'v' }, '>', scroll_by(-1), { desc = '上翻 16 行' })
end











-- 全选
vim.keymap.set("v", "A", "<Esc>ggVG")
-- vim.keymap.set("v", "A", "<Esc>gg/\\S<CR>VG?\\S<CR><Cmd>nohlsearch<CR>")
-- 全选并复制
vim.keymap.set("n", "cA", function()
  -- suspend   ：期间 center_jump 不居中
  -- keepjumps ：内部的 gg / G 不入 jumplist
  -- winrestview：光标 + topline 一起还原。只还原光标的话，光标被放回很远的行时
  --              Neovim 会自动 update_topline，把当前行顶到页底（"页面突然移动"的来源）
  require("center_jump").suspend(function()
    local view = vim.fn.winsaveview()
    pcall(vim.cmd, "keepjumps normal! ggVGy")
    vim.fn.winrestview(view)
  end)
end, { desc = "复制整个缓冲区（视口不动）" })









-- :verbose set timeoutlen?  自定义按键映射（map/nmap/inmap）的等待超时毫秒数
-- :verbose set ttimeoutlen? 终端特殊键码（ESC 序列）的接收超时毫秒数
-- 保存/退出
keymap.set("n", "W", ":w<CR>")
keymap.set("n", "Q", ":q<CR>")

-- 撤销/重做/粘贴
keymap.set("n", "Y", "<C-r>") -- 重做
keymap.set("n", "U", "u") -- 撤销
keymap.set("i", "Y", "<C-o><C-r>") -- 重做
keymap.set("i", "U", "<C-o>u") -- 撤销

-- 粘贴/覆盖粘贴（n T / i T / v T）已抽到 lua/paste.lua，由 init.lua require('paste') 加载











vim.keymap.set("n", "<C-e>", function()
    local save_cursor = vim.api.nvim_win_get_cursor(0)
    if not vim.bo.modifiable then return end
  vim.cmd("normal! yyp")
  save_cursor[1] = save_cursor[1] + 1; -- row+1
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
vim.keymap.set("i", "<C-e>", function()
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = save_cursor[1], save_cursor[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  vim.api.nvim_buf_set_lines(0, row, row, false, { line })
  vim.api.nvim_win_set_cursor(0, { row + 1, col })
end)




-- 选中
-- i系列
-- keymap.set("v", "\"", "i\"");  -- 选中双引号中的内容
-- keymap.set("v", "'", "i'");  -- 选中单引号中的内容
-- keymap.set("v", ",", "i<");  -- 选中<>中的内容
-- keymap.set("v", "[", "i[");  -- 方括号中的内容
-- keymap.set("v", "{", "i{");  -- 选中大括号中内容
-- keymap.set("v", "(", "i(");  -- 选中括号中的内容
-- a系列  va " ' < [ { (


-- 视觉模式

-- 记录进入 visual 模式时的初始位置（每个窗口独立）。
-- 文本对象（am/im/ac/ic/as）在 visual 中会改写选区锚点，
-- 直接读 getpos('v') 只能拿到对象起点，因此需要在刚进入 visual 时缓存。
local visual_entry_origin = {}   -- winid -> { bufnr, row(1基), col(0基) }

local function is_visual_mode(m)
  return m == 'v' or m == 'V' or m == '\22'
end

local visual_entry_group = vim.api.nvim_create_augroup('VisualEntryOrigin', { clear = true })
vim.api.nvim_create_autocmd('ModeChanged', {
  group = visual_entry_group,
  callback = function(args)
    local old, new = args.match:match('^(.-):(.*)$')
    if not old or not new then return end
    local old_visual = is_visual_mode(old)
    local new_visual = is_visual_mode(new)
    local win = vim.api.nvim_get_current_win()
    if new_visual and not old_visual then
      local cur = vim.api.nvim_win_get_cursor(win)
      visual_entry_origin[win] = { vim.api.nvim_get_current_buf(), cur[1], cur[2] }
    elseif old_visual and not new_visual then
      visual_entry_origin[win] = nil
    end
  end,
  desc = '记录进入 visual 模式时的光标位置（Esc 时回到该位置）',
})

vim.keymap.set('x', '<Esc>', function()
  local win = vim.api.nvim_get_current_win()
  local entry = visual_entry_origin[win]
  local target
  if entry and entry[1] == vim.api.nvim_get_current_buf() then
    target = { entry[2], entry[3] }
  else
    -- 兜底：没有记录时退回原来的 visual 锚点
    local origin = vim.fn.getpos('v')
    target = { origin[2], origin[3] - 1 }
  end
  local ok_sj, sj = pcall(require, 'space_jump')
  if ok_sj and sj.discard_visual_entry then
    sj.discard_visual_entry(win)
  end
  local esc = vim.api.nvim_replace_termcodes('<Esc>', true, false, true)
  vim.api.nvim_feedkeys(esc, 'nx', false)
  vim.api.nvim_win_set_cursor(0, target)
end)



keymap.set("v", "<C-d>", ":m '>+1<CR>gv=gv")
keymap.set("v", "<C-u>", ":m '<-2<CR>gv=gv")
keymap.set("v", "v", "V")













-- 大写转换
keymap.set("n", "A", "~")
-- 插入模式：切换“前一个字符”的大小写（等价原 <Left><C-o>~<Left><C-o>a）。
-- 用 API 原地替换，光标不移动、不闪烁；行首（无“前一个字符”）时不做任何事。
vim.keymap.set("i", "A", function()
  local pos = vim.api.nvim_win_get_cursor(0)
  local row, col = pos[1], pos[2]
  if col == 0 then return end                       -- 行首：没有“前一个字符”
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
  local before = line:sub(1, col)                   -- 光标左侧（含光标位）的字节
  local nchars = vim.fn.strchars(before)
  if nchars == 0 then return end
  local prev = vim.fn.strcharpart(before, nchars - 1, 1)   -- 前一个字符（多字节安全）
  if prev == '' then return end
  local start = col - #prev
  local toggled = (prev == vim.fn.toupper(prev)) and vim.fn.tolower(prev) or vim.fn.toupper(prev)
  vim.api.nvim_buf_set_text(0, row - 1, start, row - 1, col, { toggled })
  if #toggled ~= #prev then                         -- 极端：大小写改变字节长度时补偿光标
    vim.api.nvim_win_set_cursor(0, { row, col + #toggled - #prev })
  end
end, { desc = "插入模式：切换前一个字符大小写（不移动光标）" })
keymap.set("n", "S", function()
      if not vim.bo.modifiable then return end
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd('normal! g~iw')  -- 单词转大写
  vim.api.nvim_win_set_cursor(0, save_cursor)  -- 回到原位
end)
keymap.set("i", "S", function()
      if not vim.bo.modifiable then return end
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd('normal! h')  -- 向左移动一位
  vim.cmd('normal! g~iw')  -- 单词转大写
  vim.api.nvim_win_set_cursor(0, save_cursor)  -- 回到原位
end)
keymap.set("v", "U", function()               -- 全部转为大写
    if not vim.bo.modifiable then return end
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd('normal! U')
  vim.api.nvim_win_set_cursor(0, save_cursor)  -- 回到原位
end)
keymap.set("v", "u", function()               -- 全部转为小写
    if not vim.bo.modifiable then return end
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd('normal! u')
  vim.api.nvim_win_set_cursor(0, save_cursor)  -- 回到原位
end)




-- 禁用/禁止:
keymap.set("n", "dd", "<Nop>")
keymap.set("n", "x", "<Nop>")
keymap.set("n", "u", "<Nop>")
keymap.set("n", "<CR>", "<Nop>")
keymap.set("n", "<S-CR>", "<Nop>")
keymap.set("n", "cc", "<Nop>")


-- Neovim 0.12 内置的 [ 前缀默认映射（[a [b [t [T [A [B [<C-T> [<Space> [:bprevious 等）
-- 以及 matchit 的 [%，会让单键 [ 触发"前缀等待"(timeoutlen=500ms)。
-- 这些键本配置不用，启动时清掉；想顺带清掉 ] 系列就把下面循环跑两遍。
do
  local prefixes = { "[" }          -- 需要时加 "]"
  for _, p in ipairs(prefixes) do
    for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
      if m.lhs ~= p and m.lhs:sub(1, #p) == p then
        pcall(vim.keymap.del, "n", m.lhs)
      end
    end
  end
end

-- 诊断
vim.keymap.set('n', "eh", function()
  vim.diagnostic.jump({ count = -1 })
end, { desc = "上一个诊断" })
vim.keymap.set('n', "el", function()
  vim.diagnostic.jump({ count = 1 })
end, { desc = "下一个诊断", nowait = true  })
vim.keymap.set('n', 'ej', function()
  local lnum = vim.api.nvim_win_get_cursor(0)[1] - 1
  if #vim.diagnostic.get(0, { lnum = lnum }) == 0 then
    vim.notify('No diagnostics on current line', vim.log.levels.INFO)
    return
  end
  vim.diagnostic.open_float({ scope = 'line',  focus = false })
end, { desc = '显示当前行诊断', nowait = true })

-- 在弹出列表中选择条目
vim.keymap.set('n', "<CR>", "<CR>")

-- 底行模式映射
vim.keymap.set('c', '<C-k>', '<Up>', { desc = 'Command: 上一条历史' })
vim.keymap.set('c', '<C-j>', '<Down>', { desc = 'Command: 下一条历史' })


-- undotree
vim.keymap.set('n', '<leader>u', function()
  vim.cmd('UndotreeToggle')
  vim.cmd('UndotreeFocus')
end, { silent = true })








-- 插入模式下按 J 跳出括号/引号等包裹字符
vim.keymap.set("i", "J", function()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1  -- 1-indexed
  local char = line:sub(col, col)
  -- 如果光标在闭包裹字符（)]}>"'）上，则右移一格
  if char:match("[%]%}%)%>\"']") then
    vim.api.nvim_win_set_cursor(0, { vim.fn.line('.'), col })
    return
  end
  -- 否则向右查找最近的闭包裹字符
  local close_pos = nil
  for i = col, #line do
    if line:sub(i, i):match("[%]%}%)%>\"']") then close_pos = i; break end
  end
  if close_pos then
    vim.api.nvim_win_set_cursor(0, { vim.fn.line('.'), close_pos })
  end
end)
-- 命令行模式下按 J 跳出引号/括号等包裹字符（配合 jump 预填的 ''，快速跳过 ''）
vim.keymap.set("c", "J", function()
  local line = vim.fn.getcmdline()
  local col  = vim.fn.getcmdpos()                      -- 1-indexed，光标右侧的字符
  for i = col, #line do
    if line:sub(i, i):match("[%]%}%)%>\"']") then
      return string.rep("<Right>", i + 1 - col)        -- 右移 n 格，跳到闭包裹字符之后
    end
  end
  return "J"                                           -- 右侧没有包裹字符：照常输入 J
end, { expr = true, desc = "命令行：跳到最近闭包裹字符之后" })






-- 删除
-- ds{
--ds(
--ds[
--ds<
-- ds'
-- ds"

-- replace 替换包裹字符：rs 后阻塞，只输入一个新字符
-- rs(  rs)  → (…)        rs[  → […]
-- rs{  → {…}             rs<  → <…>
-- rs"  → "…"             rs'  → '…'      rs`  → `…`
-- rs a → a…a ；多层嵌套取最内一对；Esc / Ctrl-C 取消；光标不偏移



--[[
vim.keymap.set("n", "ds]", function() -- [] 删除包裹字符
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1], cursor[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if not line then return end
  -- 先找到当前行最近的 ] 位置
  local close_pos = nil
  for i = col + 1, #line do
    if line:sub(i, i) == "]" then close_pos = i; break end
  end
  -- 如果光标右侧没有 ]，再向左找
  if not close_pos then
    for i = col, 1, -1 do
      if line:sub(i, i) == "]" then close_pos = i; break end
    end
  end
  if not close_pos then return end
  -- 用 surround 本身的 ds[ 删除包裹
  vim.cmd('normal ds[')
  -- 删除 [ 和 ] 后文本左移 2，原 ] 位置处的字符变为 close_pos - 2
  vim.api.nvim_win_set_cursor(0, { row, close_pos - 2 })
end)

vim.keymap.set("n", "ds[", function() -- {}
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1], cursor[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if not line then return end

  local close_pos = nil
  for i = col + 1, #line do
    if line:sub(i, i) == "}" then close_pos = i; break end
  end
  if not close_pos then
    for i = col, 1, -1 do
      if line:sub(i, i) == "}" then close_pos = i; break end
    end
  end
  if not close_pos then return end

  local open_pos = nil
  for i = close_pos - 1, 1, -1 do
    if line:sub(i, i) == "{" then open_pos = i; break end
  end
  if not open_pos then return end

  local new_line = line:sub(1, open_pos - 1) .. line:sub(open_pos + 1, close_pos - 1) .. line:sub(close_pos + 1)
  vim.api.nvim_buf_set_lines(0, row - 1, row, false, { new_line })

  -- 光标在单词后一格
  vim.api.nvim_win_set_cursor(0, { row, close_pos - 2 })
end)
vim.keymap.set("n", "ds9", function() -- ()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1], cursor[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if not line then return end

  local close_pos = nil
  for i = col + 1, #line do
    if line:sub(i, i) == ")" then close_pos = i; break end
  end
  if not close_pos then
    for i = col, 1, -1 do
      if line:sub(i, i) == ")" then close_pos = i; break end
    end
  end
  if not close_pos then return end

  local open_pos = nil
  for i = close_pos - 1, 1, -1 do
    if line:sub(i, i) == "(" then open_pos = i; break end
  end
  if not open_pos then return end

  local new_line = line:sub(1, open_pos - 1) .. line:sub(open_pos + 1, close_pos - 1) .. line:sub(close_pos + 1)
  vim.api.nvim_buf_set_lines(0, row - 1, row, false, { new_line })
  vim.api.nvim_win_set_cursor(0, { row, close_pos - 2 })
end)

vim.keymap.set("n", "ds,", function() -- <>
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1], cursor[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if not line then return end

  local close_pos = nil
  for i = col + 1, #line do
    if line:sub(i, i) == ">" then close_pos = i; break end
  end
  if not close_pos then
    for i = col, 1, -1 do
      if line:sub(i, i) == ">" then close_pos = i; break end
    end
  end
  if not close_pos then return end

  local open_pos = nil
  for i = close_pos - 1, 1, -1 do
    if line:sub(i, i) == "<" then open_pos = i; break end
  end
  if not open_pos then return end

  local new_line = line:sub(1, open_pos - 1) .. line:sub(open_pos + 1, close_pos - 1) .. line:sub(close_pos + 1)
  vim.api.nvim_buf_set_lines(0, row - 1, row, false, { new_line })
  vim.api.nvim_win_set_cursor(0, { row, close_pos - 2 })
end)
vim.keymap.set("n", "ds;", function() -- ""
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1], cursor[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if not line then return end
  -- 找光标右侧最近的 "
  local close_idx = nil
  for i = col + 1, #line do
    if line:sub(i, i) == "\"" then close_idx = i; break end
  end
  if not close_idx then
    for i = col, 1, -1 do
      if line:sub(i, i) == "\"" then close_idx = i; break end
    end
  end
  if not close_idx then return end

  local open_idx, real_close
  -- 判断 close_idx 左侧是否还有 "
  local has_left = false
  for i = close_idx - 1, 1, -1 do
    if line:sub(i, i) == "\"" then has_left = true; break end
  end
  if not has_left then
    -- close_idx 是开引号，向右找闭引号
    open_idx = close_idx
    real_close = nil
    for i = close_idx + 1, #line do
      if line:sub(i, i) == "\"" then real_close = i; break end
    end
    if not real_close then return end
    close_idx = real_close
  else
    -- close_idx 是闭引号，向左找开引号
    open_idx = nil
    for i = close_idx - 1, 1, -1 do
      if line:sub(i, i) == "\"" then open_idx = i; break end
    end
    if not open_idx then return end
  end
  local new_line = line:sub(1, open_idx - 1) .. line:sub(open_idx + 1, close_idx - 1) .. line:sub(close_idx + 1)
  vim.api.nvim_buf_set_lines(0, row - 1, row, false, { new_line })
  vim.api.nvim_win_set_cursor(0, { row, close_idx - 2 })
end)
vim.keymap.set("n", "ds\'", function() -- ''
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1], cursor[2]
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if not line then return end

  local close_idx = nil
  for i = col + 1, #line do
    if line:sub(i, i) == "'" then close_idx = i; break end
  end
  if not close_idx then
    for i = col, 1, -1 do
      if line:sub(i, i) == "'" then close_idx = i; break end
    end
  end
  if not close_idx then return end

  local has_left = false
  for i = close_idx - 1, 1, -1 do
    if line:sub(i, i) == "'" then has_left = true; break end
  end

  local open_idx
  if not has_left then
    open_idx = close_idx
    local real_close = nil
    for i = close_idx + 1, #line do
      if line:sub(i, i) == "'" then real_close = i; break end
    end
    if not real_close then return end
    close_idx = real_close
  else
    open_idx = nil
    for i = close_idx - 1, 1, -1 do
      if line:sub(i, i) == "'" then open_idx = i; break end
    end
    if not open_idx then return end
  end

  local new_line = line:sub(1, open_idx - 1) .. line:sub(open_idx + 1, close_idx - 1) .. line:sub(close_idx + 1)
  vim.api.nvim_buf_set_lines(0, row - 1, row, false, { new_line })
  vim.api.nvim_win_set_cursor(0, { row, close_idx - 2 })
end)
--]]



-- nvim-telescope
local builtin = require('telescope.builtin')  -- 加载 telescope 内置功能
keymap.set('n', 'fc', builtin.find_files, {})  -- cwd中查找文件
keymap.set('n', 'fg', builtin.git_files, {})  -- 查找 git 仓库中的文件
-- builtin.live_grep
-- keymap.set('n', '<C-f>', builtin.lsp_dynamic_workspace_symbols, {})
keymap.set('n', '<C-f>', builtin.live_grep, {})  -- 在当前文件所在的 Git 仓库根目录(不是 Git 仓库，那就是 当前工作目录) 所有文中实时搜索字段
keymap.set('n', 'fb', builtin.buffers, {})  -- 查找已打开的缓冲区(已打开的目录)
keymap.set('n', 'F', builtin.oldfiles, {})  -- 查找最近打开的文件
-- 当前文件模糊查找：选中后把跳转起点压入 space_jump 的 n/N 跳转栈
local function current_buffer_fuzzy_find_with_jump(opts)
  local ok_sj, sj = pcall(require, 'space_jump')
  local origin = (ok_sj and sj.cursor_pos) and sj.cursor_pos() or nil
  opts = opts or {}
  local user_attach = opts.attach_mappings
  opts.attach_mappings = function(prompt_bufnr, map)
    local function select_and_record(pb)
      local ok_a, actions = pcall(require, 'telescope.actions')
      if ok_a and actions and actions.select_default then
        actions.select_default(pb)
      end
      if origin and ok_sj and sj.record_origin then
        -- builtin 的 select_default 用 vim.schedule 设置光标；排在它之后再记录起点
        vim.schedule(function()
          sj.record_origin(origin, 'ff跳转')
        end)
      end
    end
    map('i', '<CR>', select_and_record)
    map('n', '<CR>', select_and_record)
    if user_attach then return user_attach(prompt_bufnr, map) end
    return true
  end
  return builtin.current_buffer_fuzzy_find(opts)
end
keymap.set('n', "ff", function()
  current_buffer_fuzzy_find_with_jump({})
end, { desc = '当前文件中查找字段（n/N 可返回）' })
keymap.set('n', 'fs', builtin.lsp_document_symbols, { desc = '搜索当前文件符号' })  -- 文件符号: 函数 结构体 枚举 联合体 类 宏定义 类型定义 全局变量 命名空间

keymap.set("n", "<leader>fj", function()
  local view  = vim.fn.winsaveview()
  local saved = vim.fn.getreg('z')
  local stype = vim.fn.getregtype('z')
  vim.fn.setreg('z', '')
  vim.cmd('silent! normal! "zyiw')     -- 范围完全等同 yiw
  local word = vim.fn.getreg('z')
  vim.fn.setreg('z', saved, stype)
  vim.fn.winrestview(view)
  if not word:find('%S') then return end   -- 空白上不触发
  require("telescope.builtin").current_buffer_fuzzy_find({ default_text = word })
end, { desc = "当前文件内搜索光标下的词（Telescope）" })

keymap.set("x", "f", function()
  -- ① 借 z 寄存器取选区内容：不动无名寄存器/剪贴板，也不依赖 getregion / getreg(...,1) 的返回值形态
  local old_reg, old_type = vim.fn.getreg("z"), vim.fn.getregtype("z")
  vim.cmd('normal! "zy')                       -- 用 z 寄存器暂存选区（顺带退出 visual）
  local text = vim.fn.getreg("z")              -- 直接拿字符串；行wise 的尾部 \n 下面会被压掉
  vim.fn.setreg("z", old_reg, old_type)        -- 还原 z 寄存器
  text = text:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then return end
  -- ② 退出 visual，避免 telescope 打开后残留可视状态
  vim.cmd("normal! " .. vim.api.nvim_replace_termcodes("<Esc>", true, false, true))
  -- ③ 打开 picker：Esc 行为走 init.lua 的全局 telescope 配置，这里不再覆盖
  builtin.current_buffer_fuzzy_find({ default_text = text })
end, { desc = "用选中内容在当前文件内模糊搜索" })






















-- 自动新行
local function cr_expand_block()
  local pos = vim.api.nvim_win_get_cursor(0)
  local row, col = pos[1], pos[2]              -- row 1-based, col 0-based byte
  local line = vim.api.nvim_get_current_line()
  local left  = line:sub(col, col)             -- 光标左侧字符（光标下）
  local right = line:sub(col + 1, col + 1)     -- 光标右侧字符

  if left ~= '{' or right ~= '}' then
    -- 不在空 {} 内：放行普通回车；'n' = 不再触发本映射，避免递归
    vim.api.nvim_feedkeys('\r', 'n', false)
    return
  end

  local prefix = line:sub(1, col)              -- { 及之前
  local suffix = line:sub(col + 1)             -- } 及之后
  local base   = line:match('^%s*') or ''      -- 当前行缩进
  local unit   = vim.bo.expandtab and string.rep(' ', vim.fn.shiftwidth()) or '\t'
  local mid    = base .. unit                  -- 新行：一级缩进

  -- 修复：闭合行也要带上 base 缩进，与 { 所在行对齐
  vim.api.nvim_buf_set_lines(0, row - 1, row, false, { prefix, mid, base .. suffix })
  vim.api.nvim_win_set_cursor(0, { row + 1, #mid })
end

vim.keymap.set('i', '<CR>', cr_expand_block, { desc = '空 {} 内回车展开为多行块' })



--缩进格式化
-- ~/.config/nvim/lua/lsp_indent.lua
local M = {}
local ESC = vim.api.nvim_replace_termcodes('<Esc>', true, false, true)

-- 只有在「可修改的普通文本缓冲区」里才重排。
-- 帮助 / quickfix / 终端 / 插件面板等 'nomodifiable' 缓冲区里，
-- :move 与 = 都会抛 E21: Cannot make changes, 'modifiable' is off。
local function reflowable(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(buf) then return false end
  if not vim.bo[buf].modifiable then return false end
  local bt = vim.bo[buf].buftype
  return bt == '' or bt == 'acwrite' or bt == 'nowrite'
end

local function ex(cmd)
  vim.cmd('silent ' .. cmd)
end

local function indent(s, e)
  ex(('normal! %dGV%dG='):format(s, e))
end

-- 对 [s, e] 行做「整块移位→=→移回→=」重排
function M.reflow(s, e, opts)          -- ← 加第三参
  opts = opts or {}
  local buf = vim.api.nvim_get_current_buf()
  if not reflowable(buf) then return false end
  local last = vim.api.nvim_buf_line_count(buf)

  -- 退出可能残留的可视模式，避免回调结束后还停在选区
  -- keepmode=true 时跳过：供插入模式映射调用，避免被踢回普通模式
  if not opts.keepmode then
    vim.api.nvim_feedkeys(ESC, 'nx', false)
  end

  -- 记录光标，稍后还原
  local win = vim.api.nvim_get_current_win()
  local cur = vim.api.nvim_win_get_cursor(win)

  -- 一次重排 = 4 次缓冲区修改（:move 上/下 + = ×2）。中间只要被重绘一次，
  -- 屏幕就会先呈现“整页平移一行再缩回”的虚影；这里冻结重绘并屏蔽 autocmd
  -- （ibl scope / treesitter / center_jump 等），让 4 次修改只呈现最终结果。
  local saved_lr, saved_ei = vim.o.lazyredraw, vim.o.eventignore
  vim.o.lazyredraw = true
  vim.o.eventignore = 'all'



  -- 整块操作失败时不要让异常冒到 vim.schedule 里刷 traceback；
  -- 失败只在 :messages 留一行 debug 信息。
  local ok, err = pcall(function()
    if s <= 1 and e >= last then
      -- 整缓冲区：无法上下移，直接缩进一次
      indent(s, e)
    elseif e >= last then
      -- 块触底：'>+1 越界会退化成 no-op，所以改成「先上移再下移」
      ex(('%d,%dm %d'):format(s, e, s - 2))         -- 上移：[s,e]     -> [s-1,e-1]
      indent(s - 1, e - 1)
      ex(('%d,%dm %d'):format(s - 1, e - 1, e))     -- 移回：[s-1,e-1] -> [s,e]
      indent(s, e)
    else
      -- 常规：先下移再上移
      ex(('%d,%dm %d'):format(s, e, e + 1))         -- 下移：[s,e]     -> [s+1,e+1]
      indent(s + 1, e + 1)
      ex(('%d,%dm %d'):format(s + 1, e + 1, s - 1)) -- 移回：[s+1,e+1] -> [s,e]
      indent(s, e)
    end
  end)

  -- 先还原 eventignore、再还原 lazyredraw；即使上面抛错也保证成对还原
  pcall(function() vim.o.eventignore = saved_ei end)
  pcall(function() vim.o.lazyredraw = saved_lr end)
  if not ok then
    vim.notify('reflow: ' .. tostring(err), vim.log.levels.DEBUG)
  end


  -- 还原光标（行/列 clamp 防越界）
  local r    = math.min(math.max(cur[1], 1), vim.api.nvim_buf_line_count(buf))
  local line = vim.api.nvim_buf_get_lines(buf, r - 1, r, false)[1] or ''
  -- 插入模式下允许停在行尾之外一列（#line），普通模式最大是 #line-1
  local maxc = opts.keepmode and #line or math.max(#line - 1, 0)
  local c    = math.min(cur[2], maxc)
  pcall(vim.api.nvim_win_set_cursor, win, { r, c })
end

-- 重排当前页（fm 的核心逻辑），供 fm 与粘贴映射复用
_G.reflow_page = function(opts)
  if not reflowable() then return end
  local s, e = vim.fn.line('w0') + 1, vim.fn.line('w$') - 1
  if s <= e then M.reflow(s, e, opts) end
end

-- 重排指定行范围（供 rrl 粘贴后对齐缩进）；M 是本文件后部才声明的 local，
-- 前面的映射闭包拿不到，所以走全局桥接（与 _G.reflow_page 同一套模式）
_G.reflow_range = function(s, e, opts)
  if not reflowable() then return end
  M.reflow(s, e, opts)
end

-- fm：当前页（第 2 行 ~ 倒数第 2 行）
vim.keymap.set('n', 'fm', function() _G.reflow_page() end, { desc = 'reindent: current page' })

-- 兜底：终端级粘贴（Windows Terminal / mintty 的 Ctrl+V）不走 xmap <C-v>，
-- 而是 bracketed paste → vim.paste。两条路必须分开：
--   可视模式：由我们接管（原生实现是「删选区 → 插入」，被删的内容会进 "" 和 +）
--   其它模式：完全交给原生实现（粘贴后不再重排）
do
  if not _G.__paste_overridden then
    _G.__paste_overridden = true        -- 防止重复 source 时把 orig_paste 层层包装
    local orig_paste = vim.paste
    local pending = nil                 -- 可视模式：按 phase 累积的粘贴块（字符串）

    local function is_visual(m)
      return m == 'v' or m == 'V' or m:sub(1, 1) == '\22'
    end

    vim.paste = function(lines, phase)
      -- 终端粘贴（Windows 剪贴板的 CRLF）可能带 \r，统一去掉，避免缓冲区出现 ^M
      for i, l in ipairs(lines) do
        if l:find('\r', 1, true) then lines[i] = l:gsub('\r', '') end
      end
      -- ① 可视模式：自己覆盖选区，全程不碰寄存器
      if is_visual(vim.api.nvim_get_mode().mode) then
        local text
        if phase == -1 then
          text = table.concat(lines, '\n')
        elseif phase == 1 then
          pending = { table.concat(lines, '\n') }
        elseif phase == 2 then
          if pending then pending[#pending + 1] = table.concat(lines, '\n') end
        elseif phase == 3 then
          local parts = pending or {}
          parts[#parts + 1] = table.concat(lines, '\n')
          pending = nil
          -- 块边界可能落在行中间，块与块之间不能补换行
          text = table.concat(parts, '')
        end

        if text and _G.overwrite_paste_selection then
          _G.overwrite_paste_selection(text)
        end
        return true                     -- 已接管，原生实现不再动手
      end

      -- ② 其它模式：完全交给原生实现，粘贴后不再重排
      --    重排会把裸文本「推」到位，那一帧就是虚影的来源
      return orig_paste(lines, phase)
    end
  end
end













--注释
-- map('n', '<leader>v', 'V')
-- 切换行注释 //（s..e 为 1 基闭区间行号；混合 → 全部注释；全注释 → 全部取消）
local function toggle_line_comment(s, e)
  if s > e then s, e = e, s end

  local lines = vim.api.nvim_buf_get_lines(0, s - 1, e, false)

  -- 判断：忽略空行后，是否所有行都已是注释
  local all_commented = true
  for _, l in ipairs(lines) do
    if not l:match('^%s*$') and not l:match('^%s*//') then
      all_commented = false
      break
    end
  end
  for i, l in ipairs(lines) do
    if l:match('^%s*$') then
      -- 空行不动
    elseif all_commented then
      lines[i] = l:gsub('^(%s*)//%s?', '%1', 1)  -- 取消：去掉 // 及一个空格
    else
      lines[i] = l:gsub('^(%s*)', '%1//', 1)     -- 注释：缩进后插入 //
    end
  end
  vim.api.nvim_buf_set_lines(0, s - 1, e, false, lines)
end

-- 视觉模式：切换行注释 //（混合 → 全部注释；全注释 → 全部取消）
vim.keymap.set('v', "/", function()
  toggle_line_comment(vim.fn.line('v'), vim.fn.line('.'))
  vim.api.nvim_feedkeys(
    vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'n', false)
end, { desc = '切换行注释 //' })

-- 普通模式：切换当前行注释 //
vim.keymap.set('n', "?", function()
  local row = vim.fn.line('.')
  toggle_line_comment(row, row)
end, { desc = '切换当前行注释 //' })
