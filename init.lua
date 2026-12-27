local keymap = vim.keymap --创建一个本地变量 keymap ，作为 vim.keymap 的简写
vim.g.mapleader = "."     -- 设置空格为 leader 键

-- 屏蔽matchit.vim
vim.g.loaded_matchit = 1

-- 禁用内置 ftplugin 映射，避免覆盖 nvim-treesitter-textobjects 的文档键位
vim.g.no_plugin_maps = true


require('options')
require('small_alter');
require('space_jump')








-- avante.nvim 安装/更新后自动下载预编译 Rust 库（无需本地 cargo；
-- 如需从源码编译可在插件目录执行 :AvanteBuild source=true）
vim.api.nvim_create_autocmd('PackChanged', {
        callback = function(ev)
                if ev.data.spec.name ~= 'avante.nvim' then return end
                if ev.data.kind ~= 'install' and ev.data.kind ~= 'update' then return end
                local version = '0.5.0'
                local ok, ver = pcall(dofile, ev.data.path .. '/lua/avante/version.lua')
                if ok and type(ver) == 'string' then version = ver end
                local res = vim.system({ 'bash', ev.data.path .. '/build.sh', version }, {
                        cwd = ev.data.path,
                        text = true,
                }):wait()
                if res.code ~= 0 then
                        vim.notify('avante.nvim 预编译库下载失败：\n' .. (res.stderr or ''), vim.log.levels.ERROR)
                end
        end,
})

-- mcphub.nvim 安装/更新后自动安装/校验配套的 mcp-hub（bundled，无需全局安装）
vim.api.nvim_create_autocmd('PackChanged', {
        callback = function(ev)
                if ev.data.spec.name ~= 'mcphub.nvim' then return end
                if ev.data.kind ~= 'install' and ev.data.kind ~= 'update' then return end
                local res = vim.system({ vim.v.progpath, '-l', ev.data.path .. '/bundled_build.lua' }, {
                        cwd = ev.data.path,
                        text = true,
                }):wait()
                if res.code ~= 0 then
                        local msg = (res.stderr or '') ~= '' and res.stderr or (res.stdout or '')
                        vim.notify('mcphub.nvim mcp-hub 安装失败：\n' .. msg, vim.log.levels.ERROR)
                end
        end,
})

vim.pack.add {
        --lsp
        -- nvim-lspconfig 提供 lsp/*.lua 服务器配置文件（nvim 运行时不含这些，vim.lsp.enable 依赖它）
        'https://github.com/neovim/nvim-lspconfig',
        -- lsp_signature 函数签名提示（类似 IDEA 参数提示）
        'https://github.com/ray-x/lsp_signature.nvim',
        -- colorscheme
        'https://github.com/folke/tokyonight.nvim',
        -- 图标
        'https://github.com/nvim-tree/nvim-web-devicons',
        -- lualine
        'https://github.com/nvim-lualine/lualine.nvim',
        -- oil
        'https://github.com/stevearc/oil.nvim',
        -- 缩进线
        'https://github.com/lukas-reineke/indent-blankline.nvim',
        -- undotree
        'https://github.com/mbbill/undotree',
        --telescope依赖项
        -- 辅助插件
        'https://github.com/nvim-lua/plenary.nvim',
        -- telescope排序器
        'https://github.com/nvim-telescope/telescope-fzf-native.nvim',
        -- telescope
        'https://github.com/nvim-telescope/telescope.nvim',

        -- treesitter
        'https://github.com/nvim-treesitter/nvim-treesitter',
        -- treesitter 文本对象
        { src = 'https://github.com/nvim-treesitter/nvim-treesitter-textobjects', version = 'main' },

        -- nvim-spectre
        'https://github.com/nvim-pack/nvim-spectre',

        -- avante.nvim AI 编程助手
        {
                src = 'https://github.com/avante-corp/avante.nvim',
                version = 'v0.5.0',
        },
        -- avante 必需依赖
        'https://github.com/MunifTanjim/nui.nvim',
        'https://github.com/ColinKennedy/mega.logging',
        'https://github.com/ColinKennedy/mega.cmdparse',

        -- mcphub.nvim MCP 客户端/服务器管理（配合 avante 使用）
        {
                src = 'https://github.com/ravitemer/mcphub.nvim',
                version = 'v7.2.3', -- 与 bundled mcp-hub 5.1.0 配套
        },
}




-- nvim-spectre
require('spectre').setup()

-- 调整窗口大小
-- vim.keymap.set("n", "wJ", [[<Cmd>resize -4<CR>]], opts)       -- 减小高度
-- vim.keymap.set("n", "wK", [[<Cmd>resize +4<CR>]], opts)       -- 增加高度
-- vim.keymap.set("t", "wH", [[<Cmd>vertical resize +10<CR>]], opts)  -- 增加宽度
-- vim.keymap.set("t", "wL", [[<Cmd>vertical resize -10<CR>]], opts)  -- 减小宽度
--

function _G.set_terminal_keymaps()
        local buf = vim.api.nvim_get_current_buf()
        local opts = { buffer = buf, silent = true }

        vim.keymap.set("t", "<S-Esc>", [[<Cmd>stopinsert<CR>]], opts)
end
local aug = vim.api.nvim_create_augroup("UserTermKeymaps", { clear = true })
vim.api.nvim_create_autocmd("TermOpen", {
  pattern = "term://*",
  group = aug,
  callback = function() set_terminal_keymaps() end,
})




-- treesitter
vim.cmd('packadd nvim-treesitter')
require 'nvim-treesitter.config'.setup {
        ensure_installed = { -- 连接不上github会安装失败
                -- 基本
                "c", "cpp", "python", "lua",
                -- Markdown
                "markdown", "markdown_inline",
                -- Web
                "javascript", "typescript", "html", "css",
                -- 后端/主流
                "java", "go", "rust",
                -- 配置文件
                "json", "yaml", "toml", "dockerfile",
                -- Shell
                "bash", "zsh"
        },
        auto_install = true, -- 打开未知文件自动装
        highlight = { enable = true },
        indent = { enable = true },
}


-- treesitter 文本对象
require('ts_textobjects')



vim.cmd('packadd telescope.nvim')
vim.cmd('packadd telescope-fzf-native.nvim')
-- 搜索框里的“正文”起点（1 基）：屏蔽 telescope 的 "> " 提示符
-- 只屏蔽 '>' 和紧随其后的 1 个空格；再后面的空格属于正文，光标可以到达
local function prompt_body_start(line)
        local i, n = 1, #line
        while i <= n and line:sub(i, i):match('%s') do i = i + 1 end  -- 跳过前导空白
        if i <= n and line:sub(i, i) == '>' then
                i = i + 1                                              -- 屏蔽 '>'
                if i <= n and line:sub(i, i) == ' ' then
                        i = i + 1                                      -- 只再屏蔽 1 个空格
                end
        end
        return i
end

-- 搜索框内的横向移动：光标限制在 [正文起点, 行尾] 之间，不越界
local function prompt_hmove(delta)
        local p    = vim.fn.getcurpos()                 -- {bufnum, lnum, col, off, curswant}
        local line = vim.api.nvim_get_current_line()
        local lo   = math.min(prompt_body_start(line), math.max(#line, 1))  -- 屏障：正文起点
        local hi   = math.max(#line, lo)                -- 行尾
        local col  = math.max(lo, math.min(p[3] + delta, hi))
        vim.fn.setpos('.', { p[1], p[2], col, p[4], 0 })
end
-- 把 keymaps.lua 的「翻 16 行」逻辑搬到 telescope：滚动结果列表时视图与选中项同步，
-- 选中项的屏幕行保持不变（边界处夹住；结果不满一屏时不会滚到空白填充行）
local function telescope_scroll_results(prompt_bufnr, sign)
        local picker = require('telescope.actions.state').get_current_picker(prompt_bufnr)
        if not picker then return end
        local win = picker.results_win
        if not win or not vim.api.nvim_win_is_valid(win) then return end

        local num  = picker.manager:num_results()
        if num == 0 then return end
        local maxr = picker.max_results

        -- 有效结果行(0 基)：ascending 在顶部，descending 在底部
        local rmin, rmax
        if picker.sorting_strategy == 'ascending' then
                rmin, rmax = 0, math.min(num, maxr) - 1
        else
                rmin, rmax = math.max(0, maxr - num), maxr - 1
        end

        local step    = 16 * (vim.v.count > 0 and vim.v.count or 1) * sign
        local cur_row = vim.api.nvim_win_get_cursor(win)[1] - 1        -- 当前光标行 = 选中行
        local new_row = math.max(rmin, math.min(cur_row + step, rmax))
        local d       = new_row - cur_row
        if d == 0 then return end

        -- 视图与光标一起滚 d 行 → 选中项屏幕行不变
        vim.api.nvim_win_call(win, function()
                local last = vim.api.nvim_buf_line_count(0)
                local h    = vim.api.nvim_win_get_height(win)
                local view = vim.fn.winsaveview()
                -- topline 夹在 [1, last-h+1]：底部不显示不存在的空行
                view.topline = math.max(1, math.min(view.topline + d, math.max(last - h + 1, 1)))
                view.lnum    = new_row + 1
                vim.fn.winrestview(view)
        end)

        picker:set_selection(new_row)                                 -- 同步高亮 / 预览
end

require('telescope').setup({
        defaults = {
                mappings = {
                  i = {                                 -- 插入模式（搜索框里）
                          ['<Esc>'] = function()
                                  vim.cmd('stopinsert') -- 退出插入模式，但留在 picker 里
                                  -- <Esc> 退出插入模式时会把光标左移一格，
                                  -- 若因此越过正文起点（落到 "> " 上），就把它拉回正文起点
                                  vim.schedule(function()
                                          local line = vim.api.nvim_get_current_line()
                                          local p    = vim.fn.getcurpos()
                                          local lo   = math.min(prompt_body_start(line), math.max(#line, 1))
                                          if p[3] < lo then
                                                  vim.fn.setpos('.', { p[1], p[2], lo, p[4], 0 })
                                          end
                                  end)
                          end,
                  },

                        n = {        -- 正常模式
                                -- 横向：搜索框内左/右移 1 个字符（与 H/L 同样不越过正文起点）
                                ['h'] = function() prompt_hmove(-1) end,
                                ['l'] = function() prompt_hmove( 1) end,
                                ['<'] = function(pb) telescope_scroll_results(pb, 1)  end,  -- 下翻 16 行
                                ['>'] = function(pb) telescope_scroll_results(pb, -1) end,  -- 上翻 16 行
                                -- -- 横向：搜索框内左/右移 4 个字符
                                -- ['H'] = function() prompt_hmove(-4) end,
                                -- ['L'] = function() prompt_hmove( 4) end,
                                -- -- 纵向：选中项上/下移 4 行
                                -- ['J'] = function(prompt_bufnr)
                                --         for _ = 1, 4 do
                                --                 require('telescope.actions').move_selection_next(prompt_bufnr)
                                --         end
                                -- end,
                                -- ['K'] = function(prompt_bufnr)
                                --         for _ = 1, 4 do
                                --                 require('telescope.actions').move_selection_previous(prompt_bufnr)
                                --         end
                                -- end,
                        },
                    },
        },
        extensions = {
                fzf = {
                        fuzzy = true,
                        override_generic_sorter = true,
                        override_file_sorter = true,
                        case_mode = "smart_case",
                },
        },
})
require('telescope').load_extension('fzf')
-- Telescope 结果列表显示相对行号
-- （建窗用 style="minimal" 会关掉行号，故在结果 buffer 的 FileType 事件里重新打开）
vim.api.nvim_create_autocmd('FileType', {
        pattern = 'TelescopeResults',
        callback = function(args)
                local win = vim.fn.bufwinid(args.buf)
                if win ~= -1 then
                        vim.wo[win].number = true
                        vim.wo[win].relativenumber = true
                end
        end,
})








-- 在 autocmd 中注册格式化
vim.api.nvim_create_autocmd("BufWritePre", {
        pattern = { "Makefile", "makefile", "GNUmakefile", "*.mk" },
        callback = function()
                vim.lsp.buf.format({
                        filter = function(client)
                                -- 只允许 mbake 格式化
                                return client.name == "makefile"
                        end
                })
        end,
})
vim.api.nvim_create_autocmd({ "BufEnter" }, {
        pattern = { "Makefile", "makefile", "GNUmakefile", "*.mk" },
        callback = function()
                vim.lsp.start({
                        name = "makefile",
                        cmd = { "makefile-lsp" }
                })
        end,
})
-- lspconfig 提供服务器配置文件；vim.lsp.enable 启用以下 language server
vim.lsp.enable({
        -- C/C++
        'clangd',
        -- Rust
        'rust_analyzer',
        -- Go
        'gopls',
        -- Python
        'pyright',
        -- TypeScript/JavaScript
        'tsserver',
        -- Lua
        'lua_ls',
        -- HTML
        'html',
        -- CSS
        'cssls',
        -- JSON
        'jsonls',
        -- YAML
        'yamlls',
        -- Bash
        'bashls',
        -- Markdown
        'marksman',
        -- Vimscript
        'vimls',
        -- Cmake
        'neocmake',
})


require('lsp')
require('lsp_signature_cfg')

-- colorscheme
vim.cmd [[colorscheme tokyonight-storm]]
--
-- lualine
-- lualine 没有内置 macro 组件，用自定义函数实现；
-- 未录制时返回空串，组件会被自动隐藏（不留空分隔符）
local function recording_macro()
        local reg = vim.fn.reg_recording()
        if reg == '' then
                return ''
        end
        return 'REC @' .. reg
end

local function tab_number()
        return string.format('%d/%d', vim.fn.tabpagenr(), vim.fn.tabpagenr('$'))
end

-- 高亮开启时显示当前页/当前文件的匹配字段数，以及高亮字段：field:[字段] page:[N] file:[N]
vim.api.nvim_set_hl(0, 'SpaceJumpFieldHl', { fg = '#1abc9c' })
local function highlight_counts()
        local ok, sj = pcall(require, 'space_jump')
        if not ok or type(sj.highlight_counts) ~= 'function' then return '' end
        local page, file, field = sj.highlight_counts()
        if not page then return '' end
        local body = string.format('page:[%d] file:[%d]', page, file)
        if not field or field == '' then return body end
        local field_str = field:gsub('%%', function() return '%%' end)  -- 转义 statusline 的 %
        local ok_hl, hl = pcall(require, 'lualine.highlight')
        local norm = ok_hl and hl.format_highlight('x') or ''
        return norm .. '%#SpaceJumpFieldHl#field:' .. field_str .. norm .. ' ' .. body
end

vim.api.nvim_create_autocmd(
        { 'RecordingEnter', 'RecordingLeave', 'TabEnter', 'TabNew', 'TabClosed',
          'WinScrolled', 'BufEnter', 'TextChanged' },
        {
                callback = function()
                        require('lualine').refresh({ place = { 'statusline' } })
                end,
        }
)
vim.api.nvim_create_autocmd('User', {
        pattern = 'SpaceJumpHlChange',
        callback = function()
                require('lualine').refresh({ place = { 'statusline' } })
        end,
})
vim.api.nvim_create_autocmd('OptionSet', {
        pattern = 'hlsearch',
        callback = function()
                require('lualine').refresh({ place = { 'statusline' } })
        end,
})


require('lualine').setup({
        options = { theme = 'auto' },
        sections = {
                lualine_b = {
                        { tab_number, separator = { left = ' ', right = ' ' } },
                        'branch', 'diff',
                },
                lualine_c = {
                        {
                                'filename',
                                path = 3,           -- 0: 仅文件名, 1: 相对路径, 2: 绝对路径, 3: 绝对路径且 ~ 代替 home
                                file_status = true, -- 显示文件状态（修改/只读）
                                newfile_status = false,
                                symbols = {
                                        modified = '[+]',         -- 文本写入时显示
                                        readonly = '[-]',         -- 只读文件显示
                                        unnamed = 'No File Open', -- 无名称缓冲区显示
                                        newfile = '[New]',        -- 新文件显示
                                }
                        }
                },
                -- 注意：覆盖 x 段等于整段替换默认值，encoding/fileformat/filetype 必须补回来
                lualine_x = {
                        recording_macro, -- 录制中才出现
                        highlight_counts, -- 高亮开启时：page:[N] file:[N]
                        {
                                'diagnostics',
                                sources = { 'nvim_diagnostic' }, -- 只用内置 LSP，去掉默认的 coc
                                -- always_visible = true,         -- 想让 E0 W0 也常驻时打开
                                -- symbols = { error = 'E', warn = 'W', info = 'I', hint = 'H' },  -- 不用 Nerd 图标时启用
                        },
                        'encoding',
                        'fileformat',
                        'filetype',
                },
        },
})



vim.cmd('packadd indent-blankline.nvim')
require("ibl").setup({
        indent = {
                char = "▎",
        },
        scope = {
                enabled = true,
                show_start = true,
                show_end = true,
                highlight = { "Function" },
                show_exact_scope = false,
                injected_languages = true,
                -- 不指定 highlight，使用默认的 hl-IblScope 高亮组
                -- 默认是浅色，和你的 indent 颜色协调
                priority = 1024, -- 使用默认优先级
        },
})
-- ibl 自己不启动 treesitter；FileType 时确保 parser 已挂上，稍后让 ibl 重算一次
vim.api.nvim_create_autocmd("FileType", {
        callback = function(args)
                pcall(vim.treesitter.start, args.buf)
                vim.defer_fn(function()
                        if not pcall(function() require("ibl").refresh() end) then
                                pcall(vim.cmd, "IBLDisable | IBLEnable") -- 旧版本没有 refresh API 时兜底
                        end
                end, 50)
        end,
})


do
        vim.api.nvim_create_autocmd('FileType', {
                pattern = 'oil',
                callback = function()
                        -- 给 Oil 窗口单独设置 winbar
                        vim.wo.winbar = '󰊠 %{v:lua.require("oil").get_current_dir()}'
                end,
        })
        -- Oil 进入新目录时, 把 cwd 和已打开的终端都切到该目录
        local last_oil_dir
        local function sync_cwd_to_oil(bufnr)
                if vim.bo[bufnr].filetype ~= 'oil' then return end
                local dir = require('oil').get_current_dir(bufnr)
                if not dir or dir == last_oil_dir then return end -- 同一目录不重复处理
                if vim.fn.isdirectory(dir) == 0 then return end
                last_oil_dir = dir

                -- 1) 只改当前标签页的 cwd(:tcd), 其它标签页不受影响;
                --    之后在该标签页新开的 terminal 也会从这个目录启动
                pcall(vim.cmd.tcd, vim.fn.fnameescape(dir))

                -- 2) 已经存在的原生终端（term:// buffer）直接把 shell cd 过去
                for _, tbuf in ipairs(vim.api.nvim_list_bufs()) do
                        if vim.api.nvim_buf_is_loaded(tbuf)
                           and vim.bo[tbuf].buftype == 'terminal' then
                                local chan = vim.b[tbuf].terminal_job_id
                                if chan then
                                        pcall(vim.fn.ch_sendraw, chan,
                                                ('cd -- %s\n'):format(vim.fn.shellescape(dir)))
                                end
                        end
                end
        end

        vim.api.nvim_create_autocmd({ 'BufEnter', 'FileType' }, {
                desc = 'Oil: 进入新目录时同步 cwd / 终端目录',
                callback = function(args)
                        vim.schedule(function()
                                if not vim.api.nvim_buf_is_valid(args.buf) then return end
                                if vim.api.nvim_get_current_buf() ~= args.buf then return end          -- 不是当前焦点 buffer
                                local win = vim.api.nvim_get_current_win()
                                if vim.wo[win].previewwindow or vim.w[win].oil_preview then return end -- 预览窗口
                                sync_cwd_to_oil(args.buf)
                        end)
                end,
        })

        -- 进入 Oil 时光标可能停在图标列(切窗口回来不会触发 CursorMoved, oil 自带的
        -- constrain_cursor 修不到). 这里在进入 buffer / 窗口后把光标挪到文件名第一个字符.
        local function oil_place_cursor_on_name(buf, win)
                if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_win_is_valid(win) then return end
                if vim.api.nvim_win_get_buf(win) ~= buf then return end         -- 窗口里已经换成别的 buffer
                if vim.bo[buf].filetype ~= 'oil' then return end
                if vim.bo[buf].modified or vim.fn.mode() ~= 'n' then return end -- 正在重命名等编辑操作时不打扰
                local ok, oil = pcall(require, 'oil')
                if not ok then return end
                local pos = vim.api.nvim_win_get_cursor(win)
                local entry = oil.get_entry_on_line(buf, pos[1])
                if not entry or not entry.name then return end
                local line = vim.api.nvim_buf_get_lines(buf, pos[1] - 1, pos[1], true)[1]
                -- 行格式是 "/id <图标> <文件名>", 用文件名本身定位, 不受各列宽度/对齐影响;
                -- 跳过开头的 /id 列, 避免文件名像数字时匹配到 id
                local id = line and line:match('^/(%d+)')
                local col = line and line:find(entry.name, id and (#id + 2) or 1, true)
                if not col then return end
                if pos[2] ~= col - 1 then
                        vim.api.nvim_win_set_cursor(win, { pos[1], col - 1 })
                end
        end

        -- 还没渲染完的 oil buffer: 等 OilEnter(渲染完成事件) 之后再定位
        local oil_await_render = {}

        vim.api.nvim_create_autocmd('User', {
                desc = 'Oil: 首次渲染完成后把光标放到文件名处',
                pattern = 'OilEnter',
                callback = function(args)
                        -- oil 用 data = { buf = <oil buffer> } 传 buffer; User 事件的 <abuf> 只是当前 buffer
                        local buf = args.data and args.data.buf
                        if not buf or not oil_await_render[buf] then return end
                        oil_await_render[buf] = nil
                        local win = vim.api.nvim_get_current_win()
                        if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
                                vim.schedule(function() oil_place_cursor_on_name(buf, win) end)
                        end
                end,
        })


        vim.api.nvim_create_autocmd({ 'BufEnter', 'WinEnter' }, {
                desc = 'Oil: 进入时把光标放到文件名第一个字符',
                callback = function()
                        local win = vim.api.nvim_get_current_win()
                        local buf = vim.api.nvim_win_get_buf(win)
                        if vim.bo[buf].filetype ~= 'oil' then return end
                        vim.schedule(function()
                                if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_win_is_valid(win) then return end
                                if vim.api.nvim_win_get_buf(win) ~= buf then return end -- 已经切走了
                                if vim.b[buf].oil_ready then
                                        oil_place_cursor_on_name(buf, win)
                                else
                                        oil_await_render[buf] = true -- 等首次渲染完成
                                end
                        end)
                end,
        })
end
keymap.set('n', '<leader>e', function()
    if vim.bo.buftype == 'terminal' then return end   -- 终端里 .e 空操作

    -- 在 Oil 里：去父目录（等价 :Oil），但不写进 jumplist。
    -- 关键：:Oil 内部是普通 :edit，会 setpcmark() 压栈；
    --       这里自己发一条带 keepjumps 的 :edit，从源头不入栈。
    if vim.bo.filetype == 'oil' then
        local oil = require('oil')
        local url, basename = oil.get_buffer_parent_url(vim.api.nvim_buf_get_name(0), true)
        if not url then return end
        if basename then
            require('oil.view').set_last_cursor(url, basename)   -- 回到父级后光标停在刚离开的那一项
        end
        vim.cmd('keepjumps edit ' .. vim.fn.fnameescape(url))
        return
    end

    vim.cmd('Oil')
end, { desc = 'Oil: 打开当前目录' })




-- undotree
vim.g.undotree_WindowLayout = 2     -- 1=左侧, 2=右侧, 3=底部
vim.g.undotree_SplitWidth = 30      -- 窗口宽度
vim.g.undotree_DiffpanelHeight = 15 -- 差异面板高度

-- jumplist：仿 undotree 的跳转历史浮窗（左列表 + 右预览）
-- :JumplistToggle 开关（或在下方配置 toggle_key 绑快捷键）
require('jumplist').setup({
        preview = true,
        toggle_key = '<leader>j', -- <leader>j 打开/关闭 jumplist 浮窗
})





-- -- 补全快捷键
-- local cmp = require('cmp')  -- 假设用 nvim-cmp
-- local luasnip = require('luasnip')  -- 假设用 luasnip

-- cmp.setup({
--   mapping = cmp.mapping.preset.insert({
--     -- 最常用
--     ['<Tab>'] = cmp.mapping.select_next_item(),  -- 下一个
--     ['<S-Tab>'] = cmp.mapping.select_prev_item(), -- 上一个
--     ['<CR>'] = cmp.mapping.confirm({ select = true }), -- 确认选中
--     ['<C-Space>'] = cmp.mapping.complete(), -- 手动触发补全

--     -- 文档滚动
--     ['<C-d>'] = cmp.mapping.scroll_docs(4),  -- 向下滚动
--     ['<C-u>'] = cmp.mapping.scroll_docs(-4), -- 向上滚动

--     -- 取消补全
--     ['<C-e>'] = cmp.mapping.abort(),

--     -- Snippet 跳转
--     ['<C-j>'] = cmp.mapping(function(fallback)
--       if luasnip.expand_or_jumpable() then
--         luasnip.expand_or_jump()
--       else
--         fallback()
--       end
--     end, { 'i', 's' }),

--     ['<C-k>'] = cmp.mapping(function(fallback)
--       if luasnip.jumpable(-1) then
--         luasnip.jump(-1)
--       else
--         fallback()
--       end
--     end, { 'i', 's' }),
--   }),
-- })





-- keymap.set("v", "T", "P")
-- keymap.set("n", "T", "p")
-- keymap.set("i", "T", "P")

require('paste')   -- 粘贴（n/i/v 模式 T：后/前/覆盖粘贴，不污染寄存器），需先于 keymaps（其 rrl / vim.paste 钩子会用到）
require('keymaps')
require('big_alter')  -- 删除/替换/剪切/复制/覆盖/包围/包裹搜索等快捷键
require('fileds_replace')
-- require('smart_del').setup() -- 智能删除包裹字符 -- 必须晚于 keymaps，否则 w 会被 keymaps.lua:15 覆盖
-- require('center_jump').setup()
require('term_maps')
require('Oil').setup()
require('avante_cfg')
require('mcphub_cfg') -- 需在 avante_cfg 之后：mcphub 的 avante 扩展要注册到已加载的 avante




-- checkhealth
-- check health
-- :checkhealth vim.lsp 查看状态或进行故障排除
-- :checkhealth nvim-treesitter
-- :checkhealth oil
-- checkhealth telescope
