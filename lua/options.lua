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

-- WSL：win32yank 剪贴板 + 缓存，避免每次读 + 都启动 win32yank.exe。
-- Windows 剪贴板文本是 CRLF；win32yank 粘贴命令带 --lf（CRLF → LF），
-- 复制时 --crlf 也便于 Windows 程序粘贴。
-- 外部（Windows）复制后切回终端时，FocusGained 会异步刷新缓存；
-- 也可以 :ClipboardRefresh 手动刷新。
if vim.fn.has('wsl') == 1 and vim.fn.executable('win32yank.exe') == 1 then
  local cache = nil          -- { lines = {...}, regtype = ... }
  local refresh_job = 0
  -- 用 sh 包一层：jobstart 底层 uv_spawn 会等直接子进程 exec 完成，WSL 直接 exec
  -- win32yank.exe（Windows 互操作）会同步阻塞 ~60-90ms；这会让 yank 后的
  -- TextYankPost 高亮（100ms 定时器）被吃掉大半且时长不稳定。sh 是本地 ELF，exec 很快。
  local cmd_copy = { 'sh', '-c', 'win32yank.exe -i --crlf' }
  local cmd_paste = { 'sh', '-c', 'win32yank.exe -o --lf' }

  local function copy(lines, regtype)
    cache = { lines = vim.deepcopy(lines), regtype = regtype }
    local job = vim.fn.jobstart(cmd_copy, { detach = true })
    if job > 0 then
      vim.fn.jobsend(job, lines)
      vim.fn.jobclose(job, 'stdin')
    end
  end

  local function refresh_async()
    if refresh_job > 0 then return end
    local out = nil
    refresh_job = vim.fn.jobstart(cmd_paste, {
      stdout_buffered = true,
      on_stdout = function(_, data) out = data end,
      on_exit = function(_, code)
        refresh_job = 0
        if code == 0 then
          cache = { lines = out or {}, regtype = 'v' }
        end
      end,
    })
    if refresh_job <= 0 then refresh_job = 0 end
  end

  local function paste()
    if cache then return cache.lines end
    if refresh_job > 0 then
      vim.fn.jobwait({ refresh_job }, 1000)
      if cache then return cache.lines end
    end
    local out = vim.fn.systemlist(cmd_paste, { '' }, 1)
    if vim.v.shell_error ~= 0 then return { '' } end
    cache = { lines = out, regtype = 'v' }
    return out
  end

  vim.g.clipboard = {
    name = 'win32yank-cached',
    copy = { ['+'] = copy, ['*'] = copy },
    paste = { ['+'] = paste, ['*'] = paste },
  }

  local function invalidate()
    cache = nil
    refresh_async()
  end

  vim.api.nvim_create_autocmd({ 'FocusGained', 'VimEnter' }, {
    callback = invalidate,
  })
  vim.api.nvim_create_user_command('ClipboardRefresh', invalidate,
    { desc = '刷新系统剪贴板缓存' })
end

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
