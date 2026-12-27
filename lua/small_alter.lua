--复制提示,闪烁复制内容
vim.api.nvim_create_autocmd("TextYankPost", {
  group = vim.api.nvim_create_augroup("YankHL", { clear = true }),
  callback = function()
    if vim.v.event.operator ~= "y" then return end
    vim.highlight.on_yank({ higroup = "Visual", timeout = 150 })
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
