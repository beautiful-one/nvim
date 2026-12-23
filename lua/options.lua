local opt = vim.opt

opt.confirm = true

opt.number = true
opt.relativenumber = true

opt.tabstop = 4
opt.shiftwidth = 4
opt.expandtab = true
opt.cindent = true

opt.wrap = true

opt.cursorline = true

opt.ignorecase = true
opt.smartcase = true

opt.splitright = true
opt.splitbelow = true

opt.autoindent = true

opt.termguicolors = true
opt.signcolumn = "yes:1"

opt.mouse:append("a")

opt.clipboard:append("unnamedplus")

opt.guicursor = "a:block"

opt.completeopt = "menu,menuone,noselect"
opt.updatetime = 200

-- 组合键等待时间 (如 <leader>sw)
vim.opt.timeoutlen = 600

vim.opt.inccommand = "split" -- 增量命令预览

-- 持久化撤销：文件关闭 / 重启后仍能 u / <C-r>
local undodir = vim.fn.stdpath("state") .. "/undo"
opt.undofile = true
opt.undodir = undodir
opt.undolevels = 10000
vim.fn.mkdir(undodir, "p")   -- "p" = 缺失的父目录一并创建


--第一组是“界面稳定性 + 空白可视
-- vim.opt.jumpoptions = "view"         -- 跳转时连视口一起恢复
vim.opt.splitkeep = "screen"         -- 分屏/弹窗时正文不抖动













-- 约定 记包裹字符{" ' [ ( < { }集合为{sr}, 记[a b]表示a或b,记[a null]表示该字符为a或无
-- --例如: [c d r x t f][o null]{sr}
