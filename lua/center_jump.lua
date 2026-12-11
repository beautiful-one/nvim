-- 全局：任何"真正入栈"的跳转之后把光标行居中（自动 zz）
-- 覆盖：/ ? n N * #  gg G % ' 标记  <C-o> <C-i>  LSP 跳转  telescope 选中
-- 例外：撤销 / 重做 / 纯编辑不居中；cA 这类"内部跳转再回到原位"用 M.suspend 包起来
--
-- 判定（v2）：只看 getjumplist() 的【长度 n】和【当前索引 idx】，不解读条目内容。
--   真跳转前 Vim 会用 setpcmark() 把原位置压栈，压栈后索引总停在栈顶：
--     (1) 入栈      → idx == n 且 n 或 idx 与上次不同
--     (2) 栈内导航  → <C-o> / <C-i> / :jumps 只改 idx，n 不变
--   撤销 / 重做 / 普通编辑只会让 mark_adjust() 调整【已有条目】的行号，
--   既不新增条目也不改 idx → 天然被排除（再用 changedtick 兜一层）。
--   v1 用"长度 + 索引 + 栈顶行号"做指纹，撤销改了栈顶行号就被当成跳转，
--   正是"撤销之后 j / k 凭空 zz"的根源。
local M = {}

-- 调试开关：:lua require('center_jump').debug = true
-- 复现一次后把弹出的信息贴回来，就能定位残余误判
M.debug = false

-- 上次记录的基线
local S = {
  win = 0,    -- 窗口：jumplist 是窗口局部的，换窗口本身不算跳转
  buf = 0,
  line = 0,   -- 光标行
  tick = 0,   -- b:changedtick：编辑 / 撤销 / 重做会让它变
  n = 0,      -- jumplist 长度
  idx = 0,    -- jumplist 当前索引
}

local depth = 0   -- >0 表示正处在 M.suspend() 里，期间的跳转一律不居中

local function jumplist()
  -- vim.fn.getjumplist() 在 Lua 里只返回「一个」表 { list, idx }。
  -- 写成 `local list, idx = vim.fn.getjumplist()` 会得到 list=整张表、idx=nil，
  -- 于是 #list 恒为 2、is_jump 永远为假，自动居中彻底失效。这里显式取第 1/2 项。
  local res = vim.fn.getjumplist()
  local list = (type(res) == 'table' and type(res[1]) == 'table') and res[1] or {}
  local idx = (type(res) == 'table') and res[2] or 0
  if type(idx) ~= 'number' then idx = 0 end
  return #list, idx
end

-- 把基线对齐到"当前"状态（不居中）
function M.sync()
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()
  local n, idx = jumplist()
  S = {
    win = win,
    buf = buf,
    line = vim.api.nvim_win_get_cursor(win)[1],
    tick = vim.api.nvim_buf_get_changedtick(buf),
    n = n,
    idx = idx,
  }
end

-- 不居中地执行 fn（cA 之类的组合操作）；结束后对齐基线，
-- 免得内部 gg / G 的压栈记录滞留到下一次 j / k
function M.suspend(fn)
  depth = depth + 1
  local ok, err = pcall(fn)
  depth = depth - 1
  if depth == 0 then M.sync() end
  if not ok then error(err, 0) end
end

-- 真跳转判定：只认"有新记录入栈"和"栈内索引移动"
local function is_jump(n, idx)
  if n == 0 then return false end          -- :clearjumps 之类的清空
  if idx == n then                          -- 入栈后索引一定停在栈顶
    return n ~= S.n or idx ~= S.idx
  end
  return n == S.n and idx ~= S.idx          -- <C-o> / <C-i>：只动索引
end

-- 光标行已经在窗口正中时 zz 是纯空操作，跳过可以避免一切无谓抖动
local function already_centered(win)
  local h = vim.api.nvim_win_get_height(win)
  if h < 3 then return true end
  return math.abs(vim.fn.winline() - (h + 1) / 2) <= 1.5
end

function M.setup()
    M.sync()

    vim.api.nvim_create_autocmd("CursorMoved", {
        group = vim.api.nvim_create_augroup("UserCenterJump", { clear = true }),
        callback = function()
            local win = vim.api.nvim_get_current_win()
            local buf = vim.api.nvim_get_current_buf()
            local line = vim.api.nvim_win_get_cursor(win)[1]
            local tick = vim.api.nvim_buf_get_changedtick(buf)
            local n, idx = jumplist()

            local prev = S
            local win_changed = win ~= prev.win
            -- 同窗口同 buffer 内 changedtick 变了 = 这次移动是编辑 / 撤销 / 重做带的
            local edited = not win_changed and buf == prev.buf and tick ~= prev.tick
            local jumped = not win_changed and depth == 0 and not edited and is_jump(n, idx)

            -- 先更新基线，再决定居不居中
            S = { win = win, buf = buf, line = line, tick = tick, n = n, idx = idx }

            if M.debug and (jumped or edited or n ~= prev.n or idx ~= prev.idx) then
                pcall(vim.notify, string.format(
                    "[center_jump] buf=%d line=%d→%d n=%d→%d idx=%d→%d edited=%s depth=%d zz=%s",
                    buf, prev.line, line, prev.n, n, prev.idx, idx,
                    tostring(edited), depth, tostring(jumped)), vim.log.levels.INFO)
            end

            if not jumped then return end
            if vim.fn.win_gettype() ~= "" then return end -- cmdwin / prompt / 浮窗
            if already_centered(win) then return end
            vim.cmd("normal! zz")
        end,
    })

    -- 兜底：光标没挪、jumplist 却被动改过（例如某处直接调 API 改栈），
    -- 就在下一次按键之前静默对齐，避免在随后的 j / k 上补一个 zz
    if vim.on_key then
        vim.on_key(function()
            if depth > 0 then return end
            pcall(function()
                local win = vim.api.nvim_get_current_win()
                if win ~= S.win then return end
                if vim.api.nvim_win_get_cursor(win)[1] ~= S.line then return end
                local n, idx = jumplist()
                if n == S.n and idx == S.idx then return end
                M.sync()
            end)
        end, vim.api.nvim_create_namespace("UserCenterJumpOnKey"))
    end
end




return M
