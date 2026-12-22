-- LSP：内置补全（0.11+）+ buffer 局部映射
local group = vim.api.nvim_create_augroup("UserLspAttach", { clear = true })

-- 补全/签名总开关：:cpt（小写别名，内部命令是 :Cpt）切换；1=开，0=关
if vim.g.cpt_enabled == nil then
  vim.g.cpt_enabled = 1
end

-- 启用 fuzzy 补全匹配：p->d 能模糊匹配 _day（而不是只前缀匹配），
-- 且匹配字符会高亮显示（PmenuMatch），kind 也用文本名称。
if not vim.o.completeopt:match("fuzzy") then
  vim.opt.completeopt:append("fuzzy")
end

-- 补全菜单透明（pumblend 0-100，值越大越透明）：
-- 注意 nvim 的混合是整格（背景 + 字符一起）淡入背后内容，
-- 字符的淡化幅度约为该值的一半，所以想看清菜单后面的代码 / 让字符也“透”一点，
-- 就把这个值调大（40=明显，60+ 很透）。
vim.o.pumblend = 40

-- 补全菜单最多显示 8 行（超出时在菜单内滚动）
vim.o.pumheight = 8

-- 补全菜单的“持续性”增强（针对内置补全，通用所有语言/操作符）：
-- 1) 菜单可见时（pumvisible≠0），每次输入标识符字符都手动重新请求补全并更新菜单，
--    实现实时前缀过滤（如 p->_m 实时变 _month）。
--    注意：内置 vim.lsp.completion.get() 在菜单可见且服务器返回 isIncomplete=false 时
--    会直接拒绝请求（trigger() 里的拦截），clangd 就是返回 false，所以必须手动
--    发 textDocument/completion 请求 + vim.fn.complete() 更新菜单。
-- 2) 菜单关闭后，只要光标前处于“可补全位置”（见 in_completion_pos），就重新触发补全。
--    可补全位置规则（对所有 triggerCharacter 统一，不再区分紧贴型/宽松型）：
--    · 从光标往前找到最近的 triggerCharacter（来自 LSP completionProvider.triggerCharacters）；
--      triggerChar 到光标之间只允许 标识符字符 / 空格 / Tab / 非 ASCII 字符
--      （因为 < 原来就允许空格，现在 . : -> 等也统一生效，空格多少都保持上下文）；
--    · 当前行没有有效的 triggerCharacter 时不算可补全位置（不再对行首首字符额外触发）；
--    · 遇到分号 / 右括号等终结字符视为上下文断开，不触发并关闭菜单。
-- 3) 触发时机：输入字符（InsertCharPre）、退格/删除（TextChangedI）、
--    进入插入模式（InsertEnter）。

-- 补全菜单出现时机的额外触发字符数组（当前为空；以后可在此追加额外触发字符）
local EXTRA_TRIGGER_CHARS = {}

-- 统一的 trigger 字符集合：额外数组 + 各 LSP 客户端 completionProvider.triggerCharacters
local function completion_trigger_chars()
  local triggers = {}
  for _, c in ipairs(EXTRA_TRIGGER_CHARS) do
    triggers[c] = true
  end
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
    local chars =
      vim.tbl_get(client.server_capabilities, "completionProvider", "triggerCharacters") or {}
    for _, c in ipairs(chars) do
      triggers[c] = true
    end
  end
  return triggers
end

-- 判断光标前是否处于“可补全位置”
local function in_completion_pos()
  local triggers = completion_trigger_chars()

  local pos = vim.api.nvim_win_get_cursor(0)
  local before = vim.api.nvim_get_current_line():sub(1, pos[2])

  local function is_word_char(c)
    return c ~= "" and (c:match("[%w_]") ~= nil or c:byte() >= 0x80)
  end
  local function is_space_char(c)
    local b = c:byte()
    return b == 32 or b == 9 -- 空格 / Tab
  end
  local function only_word_or_space(s)
    for k = 1, #s do
      local c = s:sub(k, k)
      if not (is_word_char(c) or is_space_char(c)) then
        return false
      end
    end
    return true
  end

  local n = #before
  local i = n
  while i >= 1 do
    local c = before:sub(i, i)
    if triggers[c] then
      local rest = before:sub(i + 1)
      -- 所有 trigger character 统一使用宽松规则：允许标识符 / 空格 / Tab / 非 ASCII
      return only_word_or_space(rest)
    end
    if not (is_word_char(c) or is_space_char(c)) then
      break -- 遇到终结字符：上下文已断开，不再触发
    end
    i = i - 1
  end

  return false
end

-- 防抖定时器（减少退格/追加字符时的频繁请求，避免列表闪烁）
local manual_request_timer

-- 计算补全起始列（0-based）：光标前最后一个非标识符字符的位置
local function word_boundary_col()
  local pos = vim.api.nvim_win_get_cursor(0)
  local before = vim.api.nvim_get_current_line():sub(1, pos[2])
  local n = #before
  if n == 0 then
    return 0
  end
  for i = n, 1, -1 do
    local c = before:sub(i, i)
    if not (c:match("%w") or c == "_") then
      return i
    end
  end
  return 0
end

-- 从 completion 结果中构建补全项；typed 是当前已输入的前缀
-- opts.start_col 可选：complete() 的起始列（0-based），用于回退请求时从操作符后开始替换；
-- 缺省时用光标前的单词边界。cursor_col 始终用真实光标位置，保证前缀过滤正确。
local function build_matches(result, client_id, client, typed, opts)
  opts = opts or {}
  local pos = vim.api.nvim_win_get_cursor(0)
  local line = vim.api.nvim_get_current_line()
  -- 单词边界（0-based）：opts.start_col 优先（回退场景），否则用光标前的边界
  local wb
  if opts.start_col ~= nil then
    wb = opts.start_col
  else
    local before = line:sub(1, pos[2])
    wb = #before
    if wb > 0 then
      for i = wb, 1, -1 do
        local c = before:sub(i, i)
        if not (c:match("%w") or c == "_") then
          wb = i
          break
        end
      end
    end
  end
  local matches, sb = vim.lsp.completion._convert_results(
    line,
    pos[1] - 1,
    pos[2],
    client_id,
    wb,
    nil,
    result,
    client.offset_encoding
  )
  -- 客户端子串过滤：typed 不是前缀时（如 y 匹配 _year），_convert_results 已过滤掉；
  -- 这里基于 filterText/插入文本做子串匹配补回，并加 equal=1 防止 nvim 本地再过滤
  if typed ~= "" and #matches == 0 then
    local candidates = result.items or {}
    local filtered = {}
    for _, it in ipairs(candidates) do
      local text = it.textEdit and it.textEdit.newText or it.filterText or it.label
      if type(text) == "string" and text:find(typed, 1, true) then
        -- label 可能带前导空格（如 " _year"），显示用 label，插入用干净文本
        local word = text
        if type(it.label) == "string" then
          local clean = it.label:gsub("^%s+", "")
          if clean ~= "" then
            word = clean
          end
        end
        table.insert(filtered, {
          word = word,
          abbr = type(it.label) == "string" and it.label or word,
          menu = it.detail or "",
          kind = vim.lsp.protocol.CompletionItemKind[it.kind] or "Unknown",
          kind_hlgroup = "@parameter",
          equal = 1,
        })
      end
    end
    if #filtered > 0 then
      matches = filtered
      sb = wb
    end
  end
  return matches, sb or wb
end

-- 手动重新请求补全并更新菜单（绕过内置 trigger() 的 isIncomplete 拦截）
local function manual_complete_request()
  if manual_request_timer then
    manual_request_timer:stop()
    manual_request_timer:close()
    manual_request_timer = nil
  end
  manual_request_timer = vim.uv.new_timer()
  manual_request_timer:start(60, 0, vim.schedule_wrap(function()
    manual_request_timer = nil
    if vim.g.cpt_enabled == 0 then
      return
    end
    local pos = vim.api.nvim_win_get_cursor(0)
    local line = vim.api.nvim_get_current_line()
    local before = line:sub(1, pos[2])
    local typed = before:match("[%w_]+$") or ""

    -- 用 client 参数构造位置（避免 position_encoding 警告）
    local clients = vim.lsp.get_clients({ bufnr = 0, method = "textDocument/completion" })
    if #clients == 0 then
      return
    end
    local client = clients[1]
    local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
    vim.lsp.buf_request(0, "textDocument/completion", params, function(err, result, ctx)
      if err or not result or not result.items then
        return
      end
      local cl = vim.lsp.get_client_by_id(ctx.client_id)
      if not cl then
        return
      end
      local matches, start_col = build_matches(result, ctx.client_id, cl, typed)
      if #matches > 0 then
        vim.fn.complete(start_col + 1, matches)
      else
        -- 服务器对当前前缀返回空（如 p->y 中 y 不是 _year 前缀）：
        -- 回退到操作符后的位置请求全部字段，再做子串匹配。
        -- 关键：不移动光标，直接把请求参数的 position 改为操作符后的列，避免光标闪烁
        local back_col = word_boundary_col()
        if back_col < pos[2] then
          local params2 = vim.lsp.util.make_position_params(0, cl.offset_encoding)
          params2.position.character = back_col
          vim.lsp.buf_request(0, "textDocument/completion", params2, function(err2, result2, ctx2)
            if err2 or not result2 or not result2.items then
              return
            end
            local cl2 = vim.lsp.get_client_by_id(ctx2.client_id)
            if not cl2 then
              return
            end
            local m2, s2 = build_matches(result2, ctx2.client_id, cl2, typed, { start_col = back_col })
            if #m2 > 0 then
              vim.fn.complete(s2 + 1, m2)
            else
              -- 回退也无匹配（输入的字符不在任何字段中）：关闭列表
              vim.fn.complete(s2 + 1, {})
            end
          end)
        end
      end
    end)
  end))
end

local function close_completion()
  if vim.fn.pumvisible() ~= 0 then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-e>", true, false, true), "n", false)
  end
end

local function completion_refine()
  local in_pos = in_completion_pos()
  if vim.fn.pumvisible() ~= 0 then
    if in_pos then
      -- 菜单可见且仍在可补全上下文：手动重新请求，实现实时前缀过滤/退格更新
      manual_complete_request()
    else
      -- 上下文已断开（例如删掉 trigger 字符、输入分号等）：关闭菜单
      close_completion()
    end
    return
  end
  -- 菜单已关闭但仍在可补全上下文（退格 / 空格 / Esc 后进入插入等）：重新触发
  if in_pos then
    vim.lsp.completion.get()
  end
end

local function completion_refine_cb()
  -- 只处理启用了内置补全且有 LSP 客户端的 buffer
  if vim.g.cpt_enabled == 0 then
    return
  end
  if vim.lsp.completion and vim.lsp.completion.get and #vim.lsp.get_clients({ bufnr = 0 }) > 0 then
    completion_refine()
  end
end

-- InsertCharPre 在字符插入前触发，此时 vim.v.char 是即将输入的字符。
-- 这里只在输入标识符字符时做插入前的刷新；空格、trigger 字符等统一交给
-- TextChangedI 的 completion_refine 按 in_completion_pos 判断（宽松上下文允许空格）。
local function completion_on_insert_char_pre()
  local char = vim.v.char
  if char ~= nil and char ~= "" and not char:match("[%w_]") then
    return
  end
  completion_refine_cb()
end

-- 只创建一次 augroup（clear=true 在已有同名组时会把旧 autocmd 清掉）
local completion_group = vim.api.nvim_create_augroup("UserCompletionRefine", { clear = true })

vim.api.nvim_create_autocmd("InsertCharPre", {
  group = completion_group,
  callback = completion_on_insert_char_pre,
})

-- 退格/删除字符后（TextChangedI），只要字段前缀仍在就重新弹出补全
vim.api.nvim_create_autocmd("TextChangedI", {
  group = completion_group,
  callback = completion_refine_cb,
})

-- 进入插入模式（按 i/a 等）时，光标若在“标识符.”之后（如 t.| 光标在点后）
-- 也立即弹出补全列表，不用先输入字符
vim.api.nvim_create_autocmd("InsertEnter", {
  group = completion_group,
  callback = completion_refine_cb,
})

vim.api.nvim_create_autocmd("LspAttach", {
  group = group,
  callback = function(ev)
    local client = vim.lsp.get_client_by_id(ev.data.client_id)
    if not client then return end

    -- 内置补全：把失败暴露出来，而不是静默无效果
    -- autotrigger=false：所有“补全菜单出现时机”统一由 completion_refine / in_completion_pos
    -- 控制（避免内置 autotrigger 另立一套触发时机，也避免重复请求）
    if client:supports_method("textDocument/completion") then
      -- vim.g.cpt_enabled == 0 时保持关闭，等 :Cpt on 时再统一恢复
      local ok, err = pcall(vim.lsp.completion.enable, vim.g.cpt_enabled ~= 0, client.id, ev.buf,
          { autotrigger = false })
      if not ok then
        vim.notify(("vim.lsp.completion.enable 失败: %s"):format(err), vim.log.levels.ERROR)
      end
    else
      vim.notify(("LSP[%s] 未声明 completion，已跳过"):format(client.name), vim.log.levels.WARN)
    end

    local function map(mode, lhs, rhs, desc)
      vim.keymap.set(mode, lhs, rhs, { buffer = ev.buf, desc = desc })
    end

    map("n", "fd", vim.lsp.buf.definition,      "跳转到定义")
    map("n", "fD", vim.lsp.buf.declaration, "跳转到声明")
    map("n", "fy", vim.lsp.buf.type_definition, "跳转到类型定义")
    map("n", "fi", vim.lsp.buf.implementation,  "跳转到实现")
    -- map("n", "sr", vim.lsp.buf.references,      "跳转到引用")
    -- map("n", "FM", vim.lsp.buf.format,          "LSP: 格式化")
    map("n", "ef", vim.lsp.buf.hover,           "LSP: 悬挂文档")
    -- map("n", "eh", vim.lsp.buf.code_action,     "LSP: 代码行动")
    -- map("n", "rn", vim.lsp.buf.rename,          "LSP: 重命名")

    -- 手动触发补全：本版本无 completion.trigger，内置补全挂在 'omnifunc' 上
    map("i", "<C-Space>", "<C-x><C-o>", "LSP: 手动触发补全")
  end,
})

-- :cpt —— 一键切换「补全菜单 / 函数签名浮窗」
-- 关闭后：
--   · LSP 补全不再自动弹出（服务器触发字符、输入字符、退格、进入插入都不触发），
--     但 <C-Space> / <C-x><C-o> 手动补全仍可用；
--   · lsp_signature 不再自动弹签名浮窗（输入 ( 不弹），ek 手动预览仍可用。
-- 打开后恢复原有行为。
-- 用法：:cpt 切换；:cpt on / :cpt off 明确指定
local function cpt_set(want)
  vim.g.cpt_enabled = want and 1 or 0

  -- 1) LSP 内置补全：按 client × buffer 开/关（统一时机由 lsp.lua 控制，不用 autotrigger）
  if vim.lsp.completion then
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(bufnr) then
        for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
          if client.server_capabilities.completionProvider then
            vim.lsp.completion.enable(want, client.id, bufnr,
              want and { autotrigger = false } or nil)
          end
        end
      end
    end
  end

  -- 2) 函数签名：关掉自动弹窗（保留 ek 手动预览），并收起已打开的浮窗
  local st = _G._LSP_SIG_CFG
  if st then
    if not want and st.winnr and vim.api.nvim_win_is_valid(st.winnr) then
      require('lsp_signature').toggle_float_win()
    end
    st.floating_window = want
  end

  -- 插入模式下手动执行（如 <Cmd>Cpt<CR>）时，顺手关掉已经弹出的补全菜单
  if not want and vim.fn.pumvisible() == 1 then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-e>", true, false, true), "n", false)
  end

  vim.notify(("Complement: %s"):format(want and "on" or "off"), vim.log.levels.INFO)
end

vim.api.nvim_create_user_command("Cpt", function(opts)
  local want
  if opts.args == "on" then
    want = true
  elseif opts.args == "off" then
    want = false
  else
    want = vim.g.cpt_enabled == 0
  end
  cpt_set(want)
end, {
  nargs = "?",
  desc = "切换补全菜单与函数签名浮窗",
  complete = function()
    return { "on", "off" }
  end,
})
