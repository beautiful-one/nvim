vim.g.mapleader = "." -- 设置空格为 leader 键
local keymap = vim.keymap --创建一个本地变量 keymap ，作为 vim.keymap 的简写
local map = vim.keymap.set
local M = {}










-- normal 模式按 <Esc> 清掉搜索高亮（:nohl）
keymap.set("n", "<Esc>", "<Esc><cmd>nohlsearch<CR>", { silent = true,
  desc = "clear search highlight" })


-- 复制/删除
-- 删除
keymap.set("n", "d,", "\"_d^\"_x") -- 删除到行首
keymap.set("n", "d.", "\"_d$") -- 删除到行尾
keymap.set("n", "D", "\"_dd") -- 删除行
keymap.set("n", "dl", "^\"_d$a <ESC>") -- 删除该行全部字符
keymap.set("n", "dj", "\"_diw") -- 删除单词
keymap.set("n", "w", "\"_x") -- 删除字母

--" ' [ { ( <
keymap.set("n", "d\"", "\"_di\"")
keymap.set("n", "d\'", "\"_di\'")
keymap.set("n", "d[", "\"_di[")
keymap.set("n", "d{", "\"_di{")
keymap.set("n", "d(", "\"_di(")
keymap.set("n", "d<", "\"_di<")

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
-- v模式 R：内置是"整行 change + 进入插入"，会污染无名寄存器；
-- 这里复刻同样语义，但用 API 直接删行（不写任何寄存器）
keymap.set("v", "R", function()
  if not vim.bo.modifiable then return end
  local a = vim.fn.getpos('v')   -- 进入可视瞬间的起点标记
  local b = vim.fn.getpos('.')   -- 光标 = 选区终点
  if a[2] == 0 or b[2] == 0 then return end
  local sr, er = math.min(a[2], b[2]), math.max(a[2], b[2])
  vim.api.nvim_buf_set_lines(0, sr - 1, er, false, {})   -- 整行删除，寄存器一个不碰
  vim.api.nvim_win_set_cursor(0, { sr, 0 })
  vim.cmd('startinsert')
end, { desc = "v模式 R：整行替换（黑洞，不污染寄存器）" })



keymap.set("v", "r", "\"_di", { noremap = true })  -- 删除 + 空格 + 插入模式
keymap.set("v", "d", "\"_d", { noremap = true })

-- i系列
-- ci ca " ' < [ { (
keymap.set("n", "r\"", "\"_ci\"");  -- 删除双引号中的内容并插入
keymap.set("n", "r\'", "\"_ci'");  -- 删除单引号中的内容并插入
keymap.set("n", "r<", "\"_ci<");  -- 删除<>中的内容并插入
keymap.set("n", "r[", "\"_ci[");  -- 删除方括号中的内容并插入
keymap.set("n", "r{", "\"_ci{");  -- 删除大括号中的内容并插入
keymap.set("n", "r(", "\"_ci(");  -- 删除括号中的内容并插入
-- a系列
keymap.set("n", "ra\"", "\"_ca\"");  -- 删除双引号及其中的内容并插入
keymap.set("n", "ra\'", "\"_ca'");  -- 删除单引号及其中的内容并插入
keymap.set("n", "ra<", "\"_ca<");  -- 删除<>及其中的内容并插入
keymap.set("n", "ra[", "\"_ca[");  -- 删除方括号及其中的内容并插入
keymap.set("n", "ra{", "\"_ca{");  -- 删除大括号及其中的内容并插入
keymap.set("n", "ra(", "\"_ca(");  -- 删除括号及其中的内容并插入

--剪切
keymap.set("n", "x,", "d^\"_x") -- 到行首
keymap.set("n", "x.", "d$") -- 到行尾
keymap.set("n", "xl", "^vg_y\"_dd") -- 剪切该行并删除行
keymap.set("n", "X", "dd") -- 剪切该行并删除行
keymap.set("n", "xj", "diw") -- 单词

keymap.set("n", "x\"", "di\"")
keymap.set("n", "x\'", "di\'")
keymap.set("n", "x[", "di[")
keymap.set("n", "x{", "di{")
keymap.set("n", "x(", "di(")
keymap.set("n", "x<", "di<")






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




-- 将当前行合并到上一行末尾
keymap.set("n", "<C-u>", "kJ")



-- 替换 r
keymap.set("n", ";", "r", { noremap = true, silent = true })
-- 替换行中的字段
keymap.set("n", "rl", "<Cmd>normal v<CR>:s//g<Left><Left>")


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






-- gj 移动到当前页末, gk 移动到当前页首 —— 仅 n / v 模式，并保留列号
local function win_edge(dir)
  -- 移动前取起点；移动后交给 space_jump 记栈（未真正移动则不压栈）
  local ok_sj, sj = pcall(require, "space_jump")
  local origin = (ok_sj and sj.cursor_pos) and sj.cursor_pos() or nil

  local target = (dir == "top") and vim.fn.line("w0") or vim.fn.line("w$")

  local pos = vim.fn.getcurpos()          -- {bufnum, lnum, col, off, curswant}
  local col = pos[3]                       -- 当前列（1 起，字节列）
  local len = #vim.fn.getline(target)      -- 目标行长度
  if col > len then                        -- 目标行更短时夹到行尾（和 :N 一样）
    col = math.max(len, 1)
  end

  -- 第 5 项沿用原 curswant，保留“期望列”，之后上下移动会回到原来那一列
  vim.fn.setpos(".", { pos[1], target, col, pos[4], pos[5] })

  if origin and ok_sj and sj.record_origin then
    sj.record_origin(origin, dir == "top" and "gk" or "gj")
  end
end

vim.keymap.set({ "n", "v" }, "gk", function() win_edge("top") end,    { desc = "移动到页首" })
vim.keymap.set({ "n", "v" }, "gj", function() win_edge("bottom") end, { desc = "移动到页末" })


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
keymap.set({ "n", "v" }, "gh", function()
  local line = vim.api.nvim_get_current_line()
  vim.api.nvim_win_set_cursor(0, { vim.api.nvim_win_get_cursor(0)[1], content_start(line) - 1 })
end, { noremap = true, silent = true, desc = "跳到正文行首" })

-- gm：跳到正文中央（l = 正文起点，r = 行尾，取中）
keymap.set({ "n", "v" }, "gm", function()
  local line = vim.api.nvim_get_current_line()
  local l = content_start(line)
  local r = math.max(#line, l)
  local mid = math.floor((l + r) / 2)
  vim.api.nvim_win_set_cursor(0, { vim.api.nvim_win_get_cursor(0)[1], mid - 1 })
end, { noremap = true, silent = true, desc = "跳到正文中央" })

keymap.set("n", "gl", "$", { noremap = true, silent = true })
keymap.set("v", "gl", "$h", { noremap = true, silent = true })

-- 插入模式向左移动
keymap.set("i", "L", "<C-o>a", { noremap = true, silent = true })



keymap.set("n", "o", "o<ESC>", { noremap = true, silent = true })
keymap.set("n", "O", "O<ESC>", { noremap = true, silent = true })
keymap.set("i", "O", "<C-o>o<ESC>ddki<C-o>$<CR>", { noremap = true, silent = true })


-- 翻16行：视图与光标同步滚动 → 光标屏幕位置不变；底部不显示不存在的空行
do
  local STEP = 16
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

      -- ★ 视图实际滚了多少行，光标就跟着走多少行 → 光标屏幕行/列不变
      local d   = top - view.topline
      local row = cur[1] + d

      vim.api.nvim_win_set_cursor(win, { row, cur[2] })       -- 光标列不变
      view.topline = top
      view.lnum    = row
      vim.fn.winrestview(view)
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

-- 粘贴/覆盖粘贴（n V / i V / x V）已抽到 lua/paste.lua，由 init.lua require('paste') 加载


-- rr 系列：删除一律走黑洞寄存器 "_，粘贴只读寄存器 → 不污染无名寄存器 / 系统剪贴板
do
  -- 选中目标后覆盖粘贴：选区丢黑洞，P 不写任何寄存器；结束后光标回到原位置
  local function overwrite(sel)
    if not vim.bo.modifiable then return end
    if vim.fn.getreg('"') == '' then return end

    local pos = vim.api.nvim_win_get_cursor(0)   -- 记录原位置（{行, 0 基列}）

    -- 空行：可视选区会包含换行符，"_d 会把下一行并上来；直接粘贴即可
    if vim.api.nvim_get_current_line() == '' then
      vim.cmd('normal! P')
      local l = vim.api.nvim_buf_get_lines(0, pos[1] - 1, pos[1], false)[1] or ''
      vim.api.nvim_win_set_cursor(0, { pos[1], math.min(pos[2], math.max(#l - 1, 0)) })
      return
    end

    vim.cmd('normal! ' .. sel)                  -- 进入可视模式并选中目标
    local m = vim.api.nvim_get_mode().mode
    if m ~= 'v' and m ~= 'V' and m:sub(1, 1) ~= '\22' then return end   -- 没选上就放弃

    vim.cmd('normal! \"_dP')                     -- "_d 丢黑洞 + P：寄存器一个都不动

    -- 恢复原光标位置；新行更短时把列夹到行尾
    local line = vim.api.nvim_buf_get_lines(0, pos[1] - 1, pos[1], false)[1] or ''
    vim.api.nvim_win_set_cursor(0, { pos[1], math.min(pos[2], math.max(#line - 1, 0)) })
  end

  keymap.set("n", "rrj", function() overwrite("viw") end, { desc = "用剪贴板覆盖当前单词（光标不动）" })
  keymap.set("n", "rrk", function() overwrite("v")   end, { desc = "用剪贴板覆盖当前字符（光标不动）" })
  keymap.set("n", "rr,", function() overwrite("v^") end, { desc = "用剪贴板覆盖行首到光标（光标不动）" })
  -- rr.：可视模式下 v$ 会选到行末虚拟位置（连同换行符一起删掉，导致下一行并入）；
  -- 用 v$h 收回一格只选到行末字符；删除后光标停在行尾，p 恰好补在行末（P 会插到最后一个字符前）
  keymap.set("n", "rr.", function()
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
  -- 先按 dl 的方式清空当前行，再按 V 的方式粘贴（p 语义 + 格式化粘贴块）；结束后光标回到原位置
  keymap.set("n", "rrl", function()
    if not vim.bo.modifiable then return end
    if vim.fn.getreg('"') == '' then return end

    local pos  = vim.api.nvim_win_get_cursor(0)   -- 记录原位置（{行, 0 基列}）
    local view = vim.fn.winsaveview()             -- 记录窗口滚动位置，粘贴后还原（避免大段文本自动翻页）
    local row  = pos[1]

    -- 等价于 "^\"_d$a<ESC>"：保留行首缩进，末尾留一个空格，光标停在那个空格上
    local line   = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
    local indent = line:match('^%s*')
    local keep   = (line:sub(#indent + 1) == '') and indent or (indent .. ' ')
    if keep == '' then keep = ' ' end           -- 空行：dl 会留一个空格
    vim.api.nvim_buf_set_lines(0, row - 1, row, false, { keep })
    vim.api.nvim_win_set_cursor(0, { row, #keep - 1 })

    vim.api.nvim_feedkeys('V', 'mx', false)     -- 'm' 允许映射，'x' 立即执行（同步触发 overwrite_paste）

    -- 对粘贴进来的块做一次 fm 式重排（整块移位→=→移回→=），让缩进与上下文对齐；
    -- 块范围按寄存器行数算（与 paste.lua 的 V 行粘贴同一套拆分）
    local src    = vim.fn.getreg('"')
    local plines = vim.split(src, '\n', { plain = true })
    if #plines > 1 and plines[#plines] == '' then table.remove(plines) end
    _G.reflow_range(row, row + math.max(#plines, 1) - 1)

    local nl = vim.api.nvim_buf_get_lines(0, pos[1] - 1, pos[1], false)[1] or ''
    view.lnum     = pos[1]
    view.col      = math.min(pos[2], math.max(#nl - 1, 0))
    view.curswant = view.col
    view.coladd   = 0
    vim.fn.winrestview(view)
  end, { desc = "清空当前行后粘贴（p 语义）+ fm 对齐（光标不动）" })
end






-- 复制粘贴
keymap.set("n", "c,", function()   -- 复制到行首，光标保持原位
  local save = vim.api.nvim_win_get_cursor(0)
  vim.cmd('normal! v^y')
  vim.api.nvim_win_set_cursor(0, save)
end, { desc = "复制行首到光标（含光标字符）" })

keymap.set("n", "c.", function()   -- 复制到行尾，光标保持原位
  local save = vim.api.nvim_win_get_cursor(0)
  vim.cmd('normal! v$y')
  vim.api.nvim_win_set_cursor(0, save)
end, { desc = "复制光标到行尾（含光标字符）" })
keymap.set("n", "cj", function()  -- 复制单词
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd('normal! yiw')
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
keymap.set("n", "cl", function()  -- 复制当前行全部字符
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd('normal! ^y$')
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
keymap.set("n", "C", function()  -- 复制当前行
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd('normal! yy')
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)

keymap.set("n", 'c"', function() -- 复制引号内内容，光标保持原位置
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd('normal! yi"')
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
keymap.set("n", 'ca"', function() -- 复制含引号内容，光标保持原位置
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd('normal! ya"')
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
-- 单引号 ''
keymap.set("n", "c\'", function() -- 复制引号内内容，光标保持原位置
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd("normal! yi'")
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
keymap.set("n", "ca'", function() -- 复制含引号内容，光标保持原位置
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd("normal! ya'")
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
-- 方括号 []
keymap.set("n", "c[", function() -- 复制 [ ] 内内容，光标保持原位置
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd("normal! yi[")
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
keymap.set("n", "ca[", function() -- 复制含 [ ] 内容，光标保持原位置
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd("normal! ya[")
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
-- 花括号 {}
keymap.set("n", "c{", function() -- 复制 { } 内内容，光标保持原位置
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd("normal! yi{")
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
keymap.set("n", "ca{", function() -- 复制含 { } 内容，光标保持原位置
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd("normal! ya{")
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
-- 圆括号 ()
keymap.set("n", "c(", function()
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd([[normal! vi(y]])
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
keymap.set("n", "ca(", function() -- 复制含 ( ) 内容，光标保持原位置
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd("normal! ya(")
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
-- 尖括号 <>
keymap.set("n", "c<", function() -- 复制 < > 内内容，光标保持原位置
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd("normal! yi<")
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)
keymap.set("n", "ca<", function() -- 复制含 < > 内容，光标保持原位置
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  vim.cmd("normal! ya<")
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)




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



keymap.set("v", "<C-d>", ":m '>+1<CR>gv=gv")
keymap.set("v", "<C-u>", ":m '<-2<CR>gv=gv")
keymap.set("v", "v", "V")
keymap.set("n", "b", "V")

vim.keymap.set("v", "c", function() -- 复制选中内容
  local save_cursor = vim.api.nvim_win_get_cursor(0)
  -- 获取可视选区范围并复制，不触发按键、不跳光标
  vim.cmd("normal! y")
  vim.api.nvim_win_set_cursor(0, save_cursor)
end)



-- 选中内容替换
-- :s/cal/call/  每行只替换 第一个 匹配
-- :s/cal/call/g 每行中 所有 cal 都替换
-- :s/cal/call/gc 每行全部替换，但每个匹配都会 询问确认
-- ===========================================================================
--  纯文本替换核心：在 [l1,c1]..[l2,c2] 范围内把 old 换成 new
--  kind: "v" 字符选择 / "V" 整行 / "b" 块选择
-- ===========================================================================
local function replace_in_range(kind, l1, c1, l2, c2, old, new)
  local pat  = old:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")  -- 当纯文本匹配
  local repl = new:gsub("%%", "%%%%")
  local total, first = 0, true

  for ln = l1, l2 do
    local text = vim.fn.getline(ln)
    local from, to
    if kind == "b" then
      from, to = math.min(c1, c2), math.min(math.max(c1, c2), #text)
    elseif kind == "V" then
      from, to = 1, #text
    else
      from = (ln == l1) and c1 or 1
      to   = math.min((ln == l2) and c2 or #text, #text)
    end

    if from >= 1 and from <= to and to <= #text then
      local head, seg, tail = text:sub(1, from - 1), text:sub(from, to), text:sub(to + 1)
      local n
      seg, n = seg:gsub(pat, repl)
      if n > 0 then
        if not first then pcall(vim.cmd, "undojoin") end   -- 整次操作只占一步 u
        vim.fn.setline(ln, head .. seg .. tail)
        first, total = false, total + n
      end
    end
  end
  return total
end

-- 目标进搜索寄存器并触发一次刷新：剩余未替换的高亮（等效 :s 之后）
local function highlight_left(old)
  vim.fn.setreg("/", "\\V" .. old:gsub("\\", "\\\\"))
  vim.opt.hlsearch = true
  local view = vim.fn.winsaveview()
  vim.cmd("silent! normal! n")            -- 只为刷新高亮
  vim.fn.winrestview(view)                -- 光标/视口还原
end

local function parse_input(prompt)
  local ok, input = pcall(vim.fn.input, prompt)
  if not ok or input == "" then return end
  local old, new = input:match("^(.-)/(.*)$")
  if not old or old == "" then
    vim.notify("format: old/new  (e.g. re/1)", vim.log.levels.WARN)
    return
  end
  return old, new
end

-- 可视模式：只替换选中范围
local function visual_replace()
  local kind = vim.fn.mode()                          -- v / V / \22
  local sp, ep = vim.fn.getpos("v"), vim.fn.getpos(".")
  vim.api.nvim_feedkeys(
    vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)

  local l1, c1, l2, c2 = sp[2], sp[3], ep[2], ep[3]
  if l1 > l2 or (l1 == l2 and c1 > c2) then
    l1, c1, l2, c2 = l2, c2, l1, c1
  end

  local old, new = parse_input(to_eol and "old/new(right): " or "old/new(left): ")
  if not old then return end

  local view = vim.fn.winsaveview()        -- 记下光标 + 视口

  local total = replace_in_range("v", row, c1, row, c2, old, new)

  highlight_left(old)                      -- 内部自带 winsaveview/winrestview
  vim.fn.winrestview(view)                 -- 光标与视口回到执行前

  -- 替换后行可能变短：把列夹回行内，免得光标悬在行尾之外
  local lc = vim.api.nvim_get_current_line()
  local c  = math.min(vim.api.nvim_win_get_cursor(0)[2], math.max(#lc - 1, 0))
  vim.api.nvim_win_set_cursor(0, { row, c })

  vim.notify(total > 0 and ("replaced %d"):format(total)
                      or ("not found in range: %s"):format(old), vim.log.levels.INFO)

end

-- normal 模式：全文件替换，光标与视口不动；结束后清掉高亮
local function file_replace()
  local view = vim.fn.winsaveview()                   -- 先记住光标 + 滚动位置
  local old, new = parse_input("old/new(file): ")
  if not old then return end

  local total = replace_in_range("V", 1, 1, vim.fn.line("$"), 0, old, new)


  vim.fn.winrestview(view)                            -- 光标原地不动
  vim.cmd("nohlsearch")                               -- 等价 :nohl，不留满屏高亮

  vim.notify(("replaced %d (whole file)"):format(total), vim.log.levels.INFO)
end
keymap.set("n", "rA", file_replace, { silent = true, desc = "replace in file (old/new)" })

-- r, / r. ：在「行首(^) ~ 光标」/「光标 ~ 行尾($)」范围内替换 old/new
-- 不进可视模式、不 feedkeys：直接算字节列，走和 rA 同一条 replace_in_range
do
  local function line_range_replace(to_eol)
    if not vim.bo.modifiable then return end

    local line = vim.api.nvim_get_current_line()
    if line == '' then
      vim.notify("空行，没有可替换的范围", vim.log.levels.WARN)
      return
    end

    local cur  = vim.api.nvim_win_get_cursor(0)
    local row  = cur[1]
    local ccur = cur[2] + 1                  -- 1 基字节列

    local c1, c2
    if to_eol then                           -- 光标 ~ 行尾
      c1, c2 = ccur, #line
    else                                     -- 行首(第一个非空白) ~ 光标
      local first = line:find("%S") or #line
      c1, c2 = first, ccur
    end
    if c1 > c2 then c1, c2 = c2, c1 end

    local old, new = parse_input(to_eol and "old/new(right): " or "old/new(left): ")
    if not old then return end

    local view = vim.fn.winsaveview()        -- 记下光标 + 视口

    local total = replace_in_range("v", row, c1, row, c2, old, new)

    highlight_left(old)                      -- 内部自带 winsaveview/winrestview
    vim.fn.winrestview(view)                 -- 光标与视口回到执行前

    -- 替换后行可能变短：把列夹回行内，免得光标悬在行尾之外
    local lc = vim.api.nvim_get_current_line()
    local c  = math.min(vim.api.nvim_win_get_cursor(0)[2], math.max(#lc - 1, 0))
    vim.api.nvim_win_set_cursor(0, { row, c })

    vim.notify(total > 0 and ("replaced %d"):format(total)
                        or ("not found in range: %s"):format(old), vim.log.levels.INFO)

  end
end

keymap.set("v", ":", ":s//g<Left><Left>")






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
keymap.set("n", "s", "<Nop>")
keymap.set("v", "s", "<Nop>")
keymap.set("n", "dd", "<Nop>")
keymap.set("n", "f", "<Nop>")
keymap.set("n", "x", "<Nop>")
keymap.set("n", "u", "<Nop>")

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


-- nvim-surround
-- vim.keymap.set("n", "<leader>s", "ysiw", { remap = true }) -- 添加包围 + '  "  [ ...
-- vim.keymap.set("v", "<leader>s", "S", { remap = true })
vim.keymap.set("n", "s^", "v^S", { remap = true }) -- 包裹左侧
vim.keymap.set("n", "s$", "v$S", { remap = true }) -- 包裹右侧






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



-- ===========================================================================
-- ds：智能删除包裹字符（n 模式）
-- 1) 光标在包裹字符内/上 → 删除包含光标的那一对（嵌套时取最内层）
--    · 光标严格在内部 → 相对位置不变（如 [pattern] 光标在 t 上，删后仍在 pattern 的 t 上）
--    · 光标在包裹字符上 → 绝对位置不变（如光标在 [ 上，删后落在 p 上）
-- 2) 光标不在任何配对内 → 删除当前行最近的合法配对
-- 3) 当前行没有包裹字符 → 报警：No matching brackets
--    有包裹字符但没有合法配对 → 兜底删除最近的单个包裹字符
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

  local found = legal_pairs(line)

  -- ① 光标在配对内/上 -> 删包含光标的那一对
  local cp = containing_pair(found, col)
  if cp then
    local newline = delete_pair(line, cp.a, cp.b)
    vim.api.nvim_set_current_line(newline)
    local target = pair_target(col, cp)
    target = math.max(0, math.min(target, math.max(#newline - 1, 0)))
    vim.api.nvim_win_set_cursor(0, { row, target })
    return
  end

  -- ② 当前行没有任何包裹字符 -> 报警
  local has_wrap = false
  for i = 1, #line do
    if is_wrap(line:sub(i, i)) then has_wrap = true break end
  end
  if not has_wrap then
    vim.notify('No matching brackets', vim.log.levels.WARN)
    return
  end

  -- ③ 光标不在任何配对内 -> 删最近的合法配对
  local np = nearest_pair(found, col)
  if np then
    local newline = delete_pair(line, np.a, np.b)
    vim.api.nvim_set_current_line(newline)
    local target = outside_target(col, np)
    target = math.max(0, math.min(target, math.max(#newline - 1, 0)))
    vim.api.nvim_win_set_cursor(0, { row, target })
    return
  end

  -- ④ 兜底：有包裹字符但没有合法配对 -> 删最近的单个包裹字符
  local d = nearest_wrap_pos(line, col)
  if d then
    local newline = line:sub(1, d) .. line:sub(d + 2)
    vim.api.nvim_set_current_line(newline)
    local target = (d < col and col - 1 or col)
    target = math.max(0, math.min(target, math.max(#newline - 1, 0)))
    vim.api.nvim_win_set_cursor(0, { row, target })
    return
  end
end

vim.keymap.set('n', 'ds', smart_ds, { desc = 'ds: 删除包含光标/最近的合法包裹字符' })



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

-- n 模式：包裹光标下的 word
local function si_normal()
  local spec = si_parse()
  if not spec then return end

  -- 注意：返回的是一个表 {row, col}，必须按下标取，不能多重赋值
  local cur  = vim.api.nvim_win_get_cursor(0)
  local row  = cur[1]                 -- 1-based 行
  local col  = cur[2]                 -- 0-based 字节列
  local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
  if line == nil or line == '' then return end

  local pos = col + 1                 -- 光标所在字符，1-based
  local rng = iw_range(line, pos)
  if not rng then return end

  local word = line:sub(rng.l, rng.r)
  local new_line = line:sub(1, rng.l - 1)
    .. spec.prefix .. spec.open .. word .. spec.close
    .. line:sub(rng.r + 1)
  vim.api.nvim_buf_set_lines(0, row - 1, row, false, { new_line })

  local shift
  if pos < rng.l then
    shift = 0
  elseif pos <= rng.r then
    shift = #spec.prefix + 1
  else
    shift = #spec.prefix + 2
  end
  vim.api.nvim_win_set_cursor(0, { row, math.min(col + shift, #new_line) })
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

vim.keymap.set('n', 'si', si_normal, { desc = '包裹并前插内容 (word)' })
vim.keymap.set('v', 'si', si_visual, { desc = '包裹并前插内容 (选区)' })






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

-- vim.keymap.set("n", "s[", "ysiw[", { remap = true }) -- []
-- vim.keymap.set("n", "s]", "ysiw{", { remap = true }) -- {}
-- vim.keymap.set("n", "s9", "ysiw(", { remap = true }) -- ()
-- vim.keymap.set("n", "s,", "ysiw<", { remap = true }) -- <>
-- vim.keymap.set("i", "s[", "<C-o>h<C-o>ysiw[<C-o>h", { remap = true }) -- []
-- vim.keymap.set("i", "s]", "ysiw{", { remap = true }) -- {}
-- vim.keymap.set("i", "s9", "ysiw(", { remap = true }) -- ()
-- vim.keymap.set("i", "s,", "ysiw<", { remap = true }) -- <>

-- | 普通模式：添加环绕 | `ys{motion}{char}` | `ysiw"` → `hello` → `"hello"` |
-- | 可视模式：添加环绕 | `S{char}` | 选中 `hello` 按 `S"` → `"hello"` |""
-- | 普通模式：删除环绕 | `ds{char}` | `"hello"` 按 `ds"` → `hello` |
-- | 普通模式：更改环绕 | `cs{old}{new}` | `"hello"` 按 `cs"'` → `'hello'` |
-- ysiwf用函数包裹当前单词 如ysiwf console.log -> console.log(hello)


-- nvim-telescope
local builtin = require('telescope.builtin')  -- 加载 telescope 内置功能
keymap.set('n', 'fc', builtin.find_files, {})  -- cwd中查找文件
keymap.set('n', 'fg', builtin.git_files, {})  -- 查找 git 仓库中的文件
-- builtin.live_grep
-- keymap.set('n', '<C-f>', builtin.lsp_dynamic_workspace_symbols, {})
keymap.set('n', 'F', builtin.live_grep, {})  -- 在当前文件所在的 Git 仓库根目录(不是 Git 仓库，那就是 当前工作目录) 所有文中实时搜索字段
keymap.set('n', "fb", builtin.buffers, {})  -- 查找已打开的缓冲区(已打开的目录)
keymap.set('n', '<leader>f', builtin.oldfiles, {})  -- 查找最近打开的文件
keymap.set('n', "?", builtin.current_buffer_fuzzy_find, {})  -- 当前文件中查找字段
keymap.set('n', 'fs', builtin.lsp_document_symbols, { desc = '搜索当前文件符号' })  -- 文件符号: 函数 结构体 枚举 联合体 类 宏定义 类型定义 全局变量 命名空间

keymap.set("n", "fj", function()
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



-- ===== f + 包裹字符：搜索光标所在包裹内的内容（不在包裹内则退回 <cword>）=====
-- 例：<今天晚上吃什么> 光标在 <> 上或以内，按 f< → 搜索「今天晚上吃什么」

-- 取 line 上光标所在的那对包裹里的内容；取不到返回 nil
local function pair_inner(open, close)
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
  local text = line:sub(open_idx + 1, close_idx - 1)   -- 去掉两端包裹符
  text = text:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  return text ~= "" and text or nil
end

-- 取不到包裹内容就退回 fj 的 <cword> 行为
local function find_in_wrapper(open, close)
  local text = pair_inner(open, close) or vim.fn.expand("<cword>")
  builtin.current_buffer_fuzzy_find({ default_text = text })
end
keymap.set("n", 'f"', function() find_in_wrapper('"', '"') end, { desc = '当前文件内搜索光标所在 "" 内的内容' })
keymap.set("n", "f'", function() find_in_wrapper("'", "'") end, { desc = "当前文件内搜索光标所在 '' 内的内容" })
keymap.set("n", "f<", function() find_in_wrapper("<", ">") end, { desc = "当前文件内搜索光标所在 <> 内的内容" })
keymap.set("n", "f[", function() find_in_wrapper("[", "]") end, { desc = "当前文件内搜索光标所在 [] 内的内容" })
keymap.set("n", "f{", function() find_in_wrapper("{", "}") end, { desc = "当前文件内搜索光标所在 {} 内的内容" })
keymap.set("n", "f(", function() find_in_wrapper("(", ")") end, { desc = "当前文件内搜索光标所在 () 内的内容" })



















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
-- 视觉模式：切换行注释 //（混合 → 全部注释；全注释 → 全部取消）
vim.keymap.set('v', "/", function()
  local s, e = vim.fn.line('v'), vim.fn.line('.')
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

  vim.api.nvim_feedkeys(
    vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'n', false)
end, { desc = '切换行注释 //' })
