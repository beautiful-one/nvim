local M          = {}

--智能删除包裹字符
-- ===========================================================================
--  normal mode  x     ：光标落在包裹字符上时，连同它的配对字符一起删掉
--  insert mode <BS>   ：对光标左边的字符做同样的事
--
--  config.delete_content:
--    false -> 只删一对边界字符，保留内容
--    true  -> 连边界和中间的内容一起删
-- ===========================================================================

-- ---------------------------------------------------------------------------
--  1. 配置（改这里）
-- ---------------------------------------------------------------------------
local config     = {
        delete_content = false, -- false = 只删配对；true = 连内容一起删
        set_mappings   = true,
        mappings       = {
                normal = "w",
                insert = "<BS>",
        },
}

-- ---------------------------------------------------------------------------
--  2. 配对字符表
-- ---------------------------------------------------------------------------
local PAIR_OPEN  = { ["("] = ")", ["["] = "]", ["{"] = "}", ["<"] = ">" }
local PAIR_CLOSE = { [")"] = "(", ["]"] = "[", ["}"] = "{", [">"] = "<" }
local QUOTES     = { ['"'] = true, ["'"] = true, ["`"] = true }

local function char_at(line, i) -- i 是 0 基字节下标
        return line:sub(i + 1, i + 1)
end

-- ---------------------------------------------------------------------------
--  2.5 UTF-8 字符边界工具
-- ---------------------------------------------------------------------------

-- 把 0 基字节下标 idx 向左对齐到它所在字符的起始字节
local function to_char_start(line, idx)
        local i = math.min(idx, #line - 1)
        if i < 0 then return 0 end
        while i > 0 do
                local b = line:byte(i + 1) -- Lua 字符串是 1 基，所以 +1
                if b and b >= 0x80 and b < 0xC0 then -- UTF-8 续字节，继续左移
                        i = i - 1
                else
                        break
                end
        end
        return i
end

-- 光标（col = 光标左侧的字节数）左边那个“完整字符”的 0 基起始字节
local function char_start_before(line, col)
        return to_char_start(line, col - 1)
end

-- ---------------------------------------------------------------------------
--  3. 区间探测
-- ---------------------------------------------------------------------------

-- 参考实现（可选）：只有镜像字符紧挨着才算一对。默认不启用。
local function adjacent_pair(line, i)
        local c = char_at(line, i)
        if PAIR_OPEN[c] and char_at(line, i + 1) == PAIR_OPEN[c] then
                return i, i + 1
        end
        if PAIR_CLOSE[c] and i > 0 and char_at(line, i - 1) == PAIR_CLOSE[c] then
                return i - 1, i
        end
        return nil
end

-- 括号：带深度的扫描，能正确处理同种括号的嵌套
local function bracket_pair(line, i)
        local c = char_at(line, i)
        if c == "" then return nil end

        if PAIR_OPEN[c] then
                local close, depth = PAIR_OPEN[c], 0
                for j = i, #line - 1 do
                        local ch = char_at(line, j)
                        if ch == c then
                                depth = depth + 1
                        elseif ch == close then
                                depth = depth - 1
                                if depth == 0 then return i, j end
                        end
                end
        elseif PAIR_CLOSE[c] then
                local open, depth = PAIR_CLOSE[c], 0
                for j = i, 0, -1 do
                        local ch = char_at(line, j)
                        if ch == c then
                                depth = depth + 1
                        elseif ch == open then
                                depth = depth - 1
                                if depth == 0 then return j, i end
                        end
                end
        end
        return nil
end

-- 引号：奇偶启发式（左侧同种引号个数为偶 -> opener，奇 -> closer）
local function quote_pair(line, i)
        local c = char_at(line, i)
        if not QUOTES[c] then return nil end

        local n = 0
        for j = 0, i - 1 do
                if char_at(line, j) == c then n = n + 1 end
        end

        if n % 2 == 0 then
                for j = i + 1, #line - 1 do
                        if char_at(line, j) == c then return i, j end
                end
        else
                for j = i - 1, 0, -1 do
                        if char_at(line, j) == c then return j, i end
                end
        end
        return nil
end

-- 分发器 -> (a, b)，0 基、闭区间；找不到返回 nil
local function detectable_span(line, i)
        local c = char_at(line, i)
        if c == "" then return nil end
        if QUOTES[c] then return quote_pair(line, i) end
        if PAIR_OPEN[c] or PAIR_CLOSE[c] then return bracket_pair(line, i) end
        return nil
end

-- ---------------------------------------------------------------------------
--  4. 删除与新光标位置
-- ---------------------------------------------------------------------------
--  insert = true 时按插入模式语义给落点（允许停在行尾）
local function delete_span(line, a, b, i, insert)
        local newline
        if config.delete_content then
                newline = line:sub(1, a) .. line:sub(b + 2)
        else
                -- 保留 a、b 之间的内容
                newline = line:sub(1, a) .. line:sub(a + 2, b) .. line:sub(b + 2)
        end

        local target
        if config.delete_content then
                target = a
        elseif i == b then
                -- 光标原本在 closer 上/其后：留到内容末尾
                if insert then
                        target = b - 1       -- 内容之后，可继续插入
                else
                        target = to_char_start(newline, b - 2) -- 内容最后一个字符的起点
                end
        else
                target = a
        end

        return newline, target
end

-- ---------------------------------------------------------------------------
--  5. 两个入口
-- ---------------------------------------------------------------------------
local function smart_x()
        if not vim.bo.modifiable then
                return -- 不可写窗口（help/quickfix/terminal/prompt…）直接返回
        end
        if vim.v.count > 0 then
                return vim.cmd("normal! " .. vim.v.count .. "\"_x")
        end

        local line     = vim.api.nvim_get_current_line()
        local pos      = vim.api.nvim_win_get_cursor(0)
        local row, col = pos[1], pos[2]

        local a, b     = detectable_span(line, col)
        if not a then
                return vim.cmd("normal! \"_x")
        end

        local newline, target = delete_span(line, a, b, col, false)
        vim.api.nvim_set_current_line(newline)

        local maxcol = math.max(#newline - 1, 0)
        target = math.max(0, math.min(target, maxcol))
        vim.api.nvim_win_set_cursor(0, { row, target })
end

local function feed(keys)
        vim.api.nvim_feedkeys(
                vim.api.nvim_replace_termcodes(keys, true, false, true), "n", false)
end

-- col 来自 nvim_win_get_cursor 的第 2 个元素（0-based 字节下标）
local function bs_count(line, col)
        if col <= 0 then return 0 end
        local n, i = 1, col - 1
        while i > 0 do
                local b = line:byte(i + 1)
                if not b or b < 0x80 or b >= 0xC0 then break end -- 续字节 0x80~0xBF 才继续左移
                n, i = n + 1, i - 1
        end
        return n
end



local function smart_bs()
        if not vim.bo.modifiable then return end
        local pos      = vim.api.nvim_win_get_cursor(0)
        local row, col = pos[1], pos[2] -- col = 光标左侧的字节数
        local line     = vim.api.nvim_get_current_line()

        if col == 0 then
                feed('<BS>') -- 行首：真正交给原生 <BS>（会删除换行、与前一行合并）
                return
        end

        local i = char_start_before(line, col) -- 左侧“完整字符”的 0 基起始字节
        local a, b = detectable_span(line, i)
        if not a then
                feed('<BS>') -- 非配对：安全退一个字符
                return
        end

        local newline, target = delete_span(line, a, b, i, true)
        vim.api.nvim_set_current_line(newline)
        target = math.max(0, math.min(target, #newline)) -- 插入模式允许停在行尾
        vim.api.nvim_win_set_cursor(0, { row, target })
end

-- ---------------------------------------------------------------------------
--  6. 安装映射
-- ---------------------------------------------------------------------------
local M = {}

function M.setup(opts)
        config = vim.tbl_deep_extend("force", config, opts or {})
        if not config.set_mappings then return end

        vim.keymap.set("n", config.mappings.normal, smart_x,
                { silent = true, desc = "Smart delete wrapping pair" })
        vim.keymap.set("i", config.mappings.insert, smart_bs,
                { silent = true, desc = "Smart delete wrapping pair (insert)" })
end

return M
