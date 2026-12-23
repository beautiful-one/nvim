--复制提示,闪烁复制内容
vim.api.nvim_create_autocmd("TextYankPost", {
  group = vim.api.nvim_create_augroup("YankHL", { clear = true }),
  callback = function()
    if vim.v.event.operator ~= "y" then return end
    vim.highlight.on_yank({ higroup = "Visual", timeout = 100 })
  end,
})



-- 换行禁止插入注释前缀（所有文件类型：c/cpp/java/... 的 ftplugin 会 setlocal fo+=croql）
vim.api.nvim_create_autocmd("FileType", {
  pattern = "*",
  desc = "换行 / o / O 时不自动续注释符",
  callback = function()
    -- 必须用 opt_local，vim.opt 是全局的
    vim.opt_local.formatoptions:remove({ "r", "o" })
  end,
})


-- 诊断信息
vim.diagnostic.config({
  severity_sort = true, -- 按严重程度排序：error → warning → info → hint
  update_in_insert = false,          -- 插入模式不刷诊断，打字不卡
  float = {source = true }, --并显示诊断来源（比如 clangd
  jump = { float = true }  -- 跳转到诊断时顺带弹出报错信息
})


-- 横向文本不拆行
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "markdown", "text", "gitcommit" }, --作用范围
  callback = function()
    vim.opt_local.wrap = true
    vim.opt_local.linebreak = true --按词折行
    -- vim.opt_local.spell = true --拼写检查
  end,
})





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
-- 只把 () [] {} 当作“已有包裹”识别；<> 在代码中容易和比较 / 模板混淆，默认不识别。
-- 需要识别尖括号时，把 ["<"] = ">" 和 [">"] = "<" 加进下面两张表即可。
local bracket_open = { ["("] = ")", ["["] = "]", ["{"] = "}" }
local bracket_close = { [")"] = "(", ["]"] = "[", ["}"] = "{" }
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
-- rs 预览：把将要被替换的一对包裹字符用 Visual 组高亮（观感等同可视模式选中）
local rs_hl_ns = vim.api.nvim_create_namespace("rs_wrap_preview")
vim.api.nvim_set_hl(0, "RsWrapPair", { link = "Visual", default = true })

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







-- ===========================================================================
--  quickfix / location list 窗口的 <CR>：预览条目，焦点不离开列表
--    <CR> = 只让上方窗口显示该引用，光标留在列表里
--    o    = 原生行为（跳过去，焦点离开列表）
-- ===========================================================================
local function is_list_win(winid)
  local wi = vim.fn.getwininfo(winid)[1]
  return wi ~= nil and (wi.quickfix == 1 or wi.loclist == 1)
end

local function preview_entry()
  local list_win = vim.api.nvim_get_current_win()
  local nr = vim.fn.line(".")                     -- 列表里的第几条

  -- 目标窗口：优先"进入列表前"的那个窗口，否则同 tab 里任意非列表窗口
  local target = vim.fn.win_getid(vim.fn.winnr("#"))
  if target == 0 or target == list_win or is_list_win(target) then
    target = nil
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if w ~= list_win and not is_list_win(w) then target = w; break end
    end
  end
  if not target then return end

  local wi = vim.fn.getwininfo(list_win)[1]

  -- 注意：这一整段是在 target 窗口里执行的（它临时成为当前窗口）
  vim.api.nvim_win_call(target, function()
    if wi.loclist == 1 then
      vim.fn.setloclist(0, {}, " ", vim.fn.getloclist(list_win, { items = 0, title = 0 }))
      vim.cmd("silent ll " .. nr)
    else
      vim.cmd("silent cc " .. nr)
    end
    vim.cmd("normal! zz")        -- 关键：显式重算 topline，视口才跟着走
  end)
  -- :cc/:ll 会让 jumplist 变（从而保留 <C-o> 回退），但 CursorMoved 在
  -- nvim_win_call 里不会触发，指纹会滞后；这里主动同步，避免回上方窗口时补 zz
  require('center_jump').sync()

  -- 返回后焦点自动回到列表窗口，列表光标不动
end
vim.api.nvim_create_autocmd("FileType", {
  pattern = "qf",
  group = vim.api.nvim_create_augroup("UserQfPreview", { clear = true }),
  callback = function(ev)
    vim.keymap.set("n", "<CR>", preview_entry,
      { buffer = ev.buf, silent = true, desc = "preview entry (stay in list)" })
  end,
})
