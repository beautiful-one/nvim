-- treesitter 文本对象
vim.cmd('packadd nvim-treesitter-textobjects')
require('nvim-treesitter-textobjects').setup {
        select = {
                -- 自动向前跳转到文本对象（类似 targets.vim）
                lookahead = true,
                -- 选择模式：字符(v) / 行(V) / 块(<c-v>)
                selection_modes = {
                        ['@parameter.outer'] = 'v',
                        ['@function.outer'] = 'V',
                },
                include_surrounding_whitespace = false,
        },
        move = {
                -- 移动时记录到 jumplist
                set_jumps = true,
        },
}

-- select：am / im（函数），ac / ic（类），as（作用域）
vim.keymap.set({ 'x', 'o' }, 'om', function() -- 选中整个函数（含声明与函数体）
        require('nvim-treesitter-textobjects.select').select_textobject('@function.outer', 'textobjects')
end)
vim.keymap.set({ 'x', 'o' }, 'm', function() -- 选中函数内部（不含首尾）
        require('nvim-treesitter-textobjects.select').select_textobject('@function.inner', 'textobjects')
end)
vim.keymap.set({ 'x', 'o' }, 'oc', function() -- 选中整个类
        require('nvim-treesitter-textobjects.select').select_textobject('@class.outer', 'textobjects')
end)
vim.keymap.set({ 'x', 'o' }, 'c', function() -- 选中类内部
        require('nvim-treesitter-textobjects.select').select_textobject('@class.inner', 'textobjects')
end)
vim.keymap.set({ 'x', 'o' }, 'os', function() -- 选中当前作用域（locals 查询组）
        require('nvim-treesitter-textobjects.select').select_textobject('@local.scope', 'locals')
end)

-- swap
vim.keymap.set('n', 's.', function() -- 与下一个参数交换
        require('nvim-treesitter-textobjects.swap').swap_next('@parameter.inner')
end)
vim.keymap.set('n', 's,', function() -- 与上一个参数交换
        require('nvim-treesitter-textobjects.swap').swap_previous('@parameter.inner')
end)

-- move：旧的 下一个/上一个 文本对象映射（未使用，暂时注释保留）
-- vim.keymap.set({ 'n', 'x', 'o' }, ']m', function() -- 跳到下一个函数开头
--         require('nvim-treesitter-textobjects.move').goto_next_start('@function.outer', 'textobjects')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, ']]', function() -- 跳到下一个类开头
--         require('nvim-treesitter-textobjects.move').goto_next_start('@class.outer', 'textobjects')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, ']o', function() -- 跳到下一个循环开头
--         require('nvim-treesitter-textobjects.move').goto_next_start({ '@loop.inner', '@loop.outer' }, 'textobjects')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, ']s', function() -- 跳到下一个作用域开头
--         require('nvim-treesitter-textobjects.move').goto_next_start('@local.scope', 'locals')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, ']z', function() -- 跳到下一个折叠区开头
--         require('nvim-treesitter-textobjects.move').goto_next_start('@fold', 'folds')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, ']M', function() -- 跳到下一个函数结尾
--         require('nvim-treesitter-textobjects.move').goto_next_end('@function.outer', 'textobjects')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, '][', function() -- 跳到下一个类结尾
--         require('nvim-treesitter-textobjects.move').goto_next_end('@class.outer', 'textobjects')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, '[m', function() -- 跳到上一个函数开头
--         require('nvim-treesitter-textobjects.move').goto_previous_start('@function.outer', 'textobjects')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, '[[', function() -- 跳到上一个类开头
--         require('nvim-treesitter-textobjects.move').goto_previous_start('@class.outer', 'textobjects')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, '[M', function() -- 跳到上一个函数结尾
--         require('nvim-treesitter-textobjects.move').goto_previous_end('@function.outer', 'textobjects')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, '[]', function() -- 跳到上一个类结尾
--         require('nvim-treesitter-textobjects.move').goto_previous_end('@class.outer', 'textobjects')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, ']d', function() -- 跳到下一个条件语句（起始/结尾取近者）
--         require('nvim-treesitter-textobjects.move').goto_next('@conditional.outer', 'textobjects')
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, '[d', function() -- 跳到上一个条件语句（起始/结尾取近者）
--         require('nvim-treesitter-textobjects.move').goto_previous('@conditional.outer', 'textobjects')
-- end)

-- 当前函数/类 开头/结尾：fk = 开头，fj = 结尾
-- 若光标在类中的成员函数内：先跳当前函数头/尾；已在函数头/尾则跳当前类头/尾。
-- 若类中还嵌套类：已在当前类头/尾时逐层向外跳到外层类头/尾。
local ts_range = vim.treesitter._range or require('nvim-treesitter-textobjects._range')

local function range_edges(range)
        local srow, scol, erow, ecol = ts_range.unpack4(range)
        if ecol == 0 then
                erow = erow - 1
                local line = vim.api.nvim_buf_get_lines(0, erow, erow + 1, false)[1] or ''
                ecol = math.max(#line - 1, 0)
        else
                ecol = ecol - 1
        end
        return { srow + 1, scol }, { erow + 1, ecol }
end

local function textobject_range_at(query, pos)
        local ok, shared = pcall(require, 'nvim-treesitter-textobjects.shared')
        if not ok then return nil end
        local ok2, range = pcall(shared.textobject_at_point, query, 'textobjects', nil, pos)
        if ok2 then return range end
        return nil
end

local function current_textobject_range(query)
        return textobject_range_at(query, vim.api.nvim_win_get_cursor(0))
end

local function same_range(a, b)
        if not a or not b then return false end
        local asr, asc, aer, aec = ts_range.unpack4(a)
        local bsr, bsc, ber, bec = ts_range.unpack4(b)
        return asr == bsr and asc == bsc and aer == ber and aec == bec
end

local function parent_class_range(inner)
        local srow, scol = ts_range.unpack4(inner)
        local pos
        if scol > 0 then
                pos = { srow + 1, scol - 1 }
        else
                local prev_row0 = srow - 1
                if prev_row0 < 0 then return nil end
                local line = vim.api.nvim_buf_get_lines(0, prev_row0, prev_row0 + 1, false)[1] or ''
                pos = { prev_row0 + 1, math.max(#line - 1, 0) }
        end
        local outer = textobject_range_at('@class.outer', pos)
        if outer and not same_range(outer, inner) then
                return outer
        end
        return nil
end

local function jump_cursor(pos)
        if vim.api.nvim_get_mode().mode == 'no' then
                vim.cmd('normal! v')
        end
        vim.api.nvim_win_set_cursor(0, pos)
end

local function jump_current(to_end)
        local cur = vim.api.nvim_win_get_cursor(0)
        local ok_sj, sj = pcall(require, 'space_jump')
        local origin = (ok_sj and sj.cursor_pos) and sj.cursor_pos() or nil
        local targets = {}
        local fn = current_textobject_range('@function.outer')
        if fn then targets[#targets + 1] = fn end
        local cls = current_textobject_range('@class.outer')
        while cls do
                targets[#targets + 1] = cls
                cls = parent_class_range(cls)
        end
        local function at(pos)
                return cur[1] == pos[1] and cur[2] == pos[2]
        end
        for _, range in ipairs(targets) do
                local s, e = range_edges(range)
                local target = to_end and e or s
                if not at(target) then
                        jump_cursor(target)
                        if origin and ok_sj and sj.record_origin then
                                sj.record_origin(origin, to_end and 'fj跳转' or 'fk跳转')
                        end
                        return
                end
        end
end

vim.keymap.set({ 'n', 'x', 'o' }, 'fk', function()
        jump_current(false)
end, { desc = '跳到当前函数/类开头；已在开头则逐层跳到外层类开头' })

vim.keymap.set({ 'n', 'x', 'o' }, 'fj', function()
        jump_current(true)
end, { desc = '跳到当前函数/类结尾；已在结尾则逐层跳到外层类结尾' })

-- 下一个 / 上一个符号开头：function / class / method / constructor
-- 注：当前 nvim-treesitter-textobjects 查询中 method / constructor 通常归入 @function.outer；
--     保留 @method.outer / @constructor.outer 以兼容未来或自定义查询。
local SYMBOL_QUERIES = {
        '@function.outer',
        '@class.outer',
        '@method.outer',
        '@constructor.outer',
        '@function.outer',
        '@class.outer',
        '@interface',
}

local function jump_symbol(forward)
        local ok_sj, sj = pcall(require, 'space_jump')
        local origin = (ok_sj and sj.cursor_pos) and sj.cursor_pos() or nil
        local before = vim.api.nvim_win_get_cursor(0)
        local move = require('nvim-treesitter-textobjects.move')
        if forward then
                move.goto_next_start(SYMBOL_QUERIES, 'textobjects')
        else
                move.goto_previous_start(SYMBOL_QUERIES, 'textobjects')
        end
        local after = vim.api.nvim_win_get_cursor(0)
        if before[1] ~= after[1] or before[2] ~= after[2] then
                vim.cmd('normal! zz')
        end
        if origin and ok_sj and sj.record_origin then
                sj.record_origin(origin, forward and 'f,跳转' or 'f.跳转')
        end
end

vim.keymap.set({ 'n', 'x', 'o' }, 'm', function()
        jump_symbol(true)
end, { desc = '跳到下一个符号开头（function/class/method/constructor）' })

vim.keymap.set({ 'n', 'x', 'o' }, 'M', function()
        jump_symbol(false)
end, { desc = '跳到上一个符号开头（function/class/method/constructor）' })





-- 可重复移动（README 方案）：; / , 重复上一次移动，f/F/t/T 也支持 ; / ,
-- 注意：与现有配置冲突 —— , 已被 space_jump.lua 用作 mark_prev；; 已被 keymaps.lua 映射为 r。
-- 确认冲突后再取消注释并按需调整键位：
-- local ts_repeat_move = require('nvim-treesitter-textobjects.repeatable_move')
-- vim.keymap.set({ 'n', 'x', 'o' }, ';', ts_repeat_move.repeat_last_move_next) -- 重复上一次移动（下一个方向）
-- vim.keymap.set({ 'n', 'x', 'o' }, ',', ts_repeat_move.repeat_last_move_previous) -- 重复上一次移动（上一个方向）
-- vim.keymap.set({ 'n', 'x', 'o' }, 'f', ts_repeat_move.builtin_f_expr, { expr = true }) -- 让 f 可被 ; / , 重复
-- vim.keymap.set({ 'n', 'x', 'o' }, 'F', ts_repeat_move.builtin_F_expr, { expr = true }) -- 让 F 可被 ; / , 重复
-- vim.keymap.set({ 'n', 'x', 'o' }, 't', ts_repeat_move.builtin_t_expr, { expr = true }) -- 让 t 可被 ; / , 重复
-- vim.keymap.set({ 'n', 'x', 'o' }, 'T', ts_repeat_move.builtin_T_expr, { expr = true }) -- 让 T 可被 ; / , 重复
-- vim.keymap.set({ 'n', 'x', 'o' }, '<home>', function() -- 重复上一次移动，向前且到起点
--         ts_repeat_move.repeat_last_move({ forward = false, start = true })
-- end)
-- vim.keymap.set({ 'n', 'x', 'o' }, '<end>', function() -- 重复上一次移动，向后且到终点
--         ts_repeat_move.repeat_last_move({ forward = true, start = false })
-- end)
