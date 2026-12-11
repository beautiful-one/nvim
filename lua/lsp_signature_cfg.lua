-- lsp_signature：输入 ( 自动弹出函数签名，高亮当前参数（类似 IDEA 的参数提示）
-- 依赖内置 LSP（vim.lsp.enable）；nvim 0.11+ 下 setup 会自己注册 LspAttach，
-- 自动挂载到所有支持 signatureHelp 的客户端，无需手动 on_attach
cfg = {
  bind = true,                          -- 必须为 true，否则边框配置不生效
  floating_window = true,               -- true=浮窗显示；false=仅虚拟文本
  transparency = 0,                    -- 签名浮窗透明度（winblend 0-100，越大越透明；同时会淡化浮窗里的字符）
  doc_lines = 10,                       -- 显示多少行文档注释（0=不显示）
  max_height = 12,                      -- 浮窗最大高度
  max_width = function() return math.max(math.floor(vim.api.nvim_win_get_width(0) * 0.8), 60) end, -- 浮窗最大宽度（默认是窗口宽度的 80%），支持函数或数字（数字最小 60）
  wrap = true,                          -- 文本过长时换行
  timer_interval = 20,                  -- 轮询间隔(ms)，默认 200：调低可减少输入 ( 后的提示延迟，代价是请求更频繁
  hi_parameter = "LspSignatureActiveParameter", -- 当前参数高亮组
  handler_opts = { border = "single" }, -- 边框: double/rounded/single/shadow/none
  hint_enable = false,                  -- 虚拟文本提示开关（false=关闭行尾的类型/参数名提示）
  hint_prefix = "",                  -- 提示前缀（终端不支持 emoji 可能乱码）
  hint_scheme = "String",
  close_timeout = 4000,                 -- 输入完最后一个参数后自动关闭
  fix_pos = false,                      -- true=不自动关闭直到参数输完
  always_trigger = false,               -- 是否总是触发
  toggle_key = nil,                     -- 插入模式切换开关，如 '<M-x>'
  select_signature_key = nil,           -- 重载时切换签名，如 '<M-n>'
  move_cursor_key = nil,                -- 光标移到浮窗，如 '<M-p>'
  zindex = 200,                         -- 浮窗层级（防被补全菜单遮挡）
  extra_trigger_chars = {},             -- 额外触发字符，如 {"(", ","}
}
require('lsp_signature').setup(cfg)


-- 让签名浮窗里的“字符”比背景更透明。
-- Neovim 的透明是分层的：
--   · 浮窗背景（NormalFloat / 边框）的混合强度由 winblend（即上面的 transparency）决定；
--   · 文字的混合强度由它所在高亮组的 blend 属性决定，blend 会覆盖 winblend；
--   · :hi link 的组会继承目标组的 blend。
-- 因此给语法高亮组显式设 blend，就能“只让文字更透、框的透明度不变”。
-- blend 只在设置了 winblend/pumblend 的浮窗/菜单里生效，普通窗口不受影响。
local SIGNATURE_CHAR_BLEND = 0 -- 0-100，越大文字越透明；100≈文字颜色向背后颜色混合 50%
local signature_char_groups = {
  "Type", "Identifier", "Function", "Statement", "Keyword", "Operator",
  "Comment", "String", "Number", "Boolean", "Float", "Constant", "Special",
  "PreProc", "Todo", "Error", "Title", "Underlined", "Added", "Removed", "Changed",
}
local function apply_signature_char_blend()
  for _, name in ipairs(signature_char_groups) do
    local hl = vim.api.nvim_get_hl(0, { name = name })
    -- 跳过链接组（链接会在渲染时套用目标组的 blend）和不存在的组
    if not hl.link and next(hl) ~= nil then
      hl.blend = SIGNATURE_CHAR_BLEND
      vim.api.nvim_set_hl(0, name, hl)
    end
  end
end

apply_signature_char_blend()
vim.api.nvim_create_autocmd("ColorScheme", { callback = apply_signature_char_blend })


-- 当前参数高亮：跟随 colorscheme，比插件默认的 Search（黄底）更柔和
-- 必须在 LspAttach 之前定义，插件只在组未定义时才回退到 Search
vim.api.nvim_create_autocmd("ColorScheme", {
  callback = function()
    local visual = vim.api.nvim_get_hl(0, { name = "Visual" })
    vim.api.nvim_set_hl(0, "LspSignatureActiveParameter", { bg = visual.bg })
  end,
})


-- 补全“匹配字段”的配色（如输入 t._da 时的 _da）
-- 由 PmenuMatch/PmenuMatchSel 控制（options 里已开 completeopt+=fuzzy，匹配字符会单独高亮）。
-- colorscheme 在本文件之后才加载，所以必须在 ColorScheme 事件里重新施加，否则会被配色覆盖。
local PICK_BG = "#b60000" -- rgb(182, 0, 0)
local PICK_FG = "#e1d55a" -- rgb(225, 213, 90)

-- 覆盖背景/前景，保留目标组其它属性（加粗等）
local function override_hl(name, bg, fg)
  local hl = vim.api.nvim_get_hl(0, { name = name, link = false }) -- link=false 取解析后的属性
  hl.link = nil
  hl.bg = bg
  hl.fg = fg
  vim.api.nvim_set_hl(0, name, hl)
end

local function apply_completion_highlights()
  override_hl("PmenuMatch", PICK_BG, PICK_FG)    -- 普通项里的匹配字符
  override_hl("PmenuMatchSel", PICK_BG, PICK_FG) -- 选中项里的匹配字符
end

apply_completion_highlights()
vim.api.nvim_create_autocmd("ColorScheme", { callback = apply_completion_highlights })

-- n 模式：按 ek 查看函数签名（一次性预览，行为对齐内置 hover）
-- 触发范围：实参区、函数名、调用括号 ( )
--   · 服务端只认 "(" 之后的 position，所以停在函数名 / 左括号上时改用“探测位置”
--     发送请求（只替换请求参数里的 position，光标本身不动，浮窗仍出现在原光标处）
-- · 有签名时弹出；再按一次 ek、移动光标、或开始输入都会关闭
--   预览期间会屏蔽插件的 CursorHold 逻辑，否则停在函数名/括号上时会在
--   updatetime 之后被插件当成“不该显示”自动关掉
-- · 没有支持 signatureHelp 的 LSP 时给提示，避免按键像“失灵”
-- 注意：e 作为前缀会让单独按 e 延迟 timeoutlen(500ms) 才生效，
-- 你已在 keymaps.lua 用 sl 代替跳词尾（keymap.set({ 'n', 'v' }, 'sl', 'e')），所以不冲突

-- 光标停在函数名 / 调用括号上时，返回应发给服务端的探测位置：{"行号(1 基)", "0 基 byte 列"}，
-- 即调用左括号之后；返回 nil 表示按原样请求即可（光标已在实参区，或不在调用处）。
local function signature_probe_position()
  local lnum, col = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  local n = #line
  if n == 0 or col >= n then
    return nil
  end

  -- 标识符字符（把非 ASCII 字节也算进来，兼容 Unicode 函数名）
  local function is_word_char(c)
    return c ~= "" and (c:match("^[%w_]$") ~= nil or c:byte() >= 0x80)
  end
  local function skip_spaces(i)
    while i <= n and line:sub(i, i):match("%s") do
      i = i + 1
    end
    return i
  end

  local char = line:sub(col + 1, col + 1)
  local paren -- 调用左括号的 0 基列

  if char == "(" then
    -- 左括号本身就是调用符
    paren = col
  elseif char == ")" then
    -- 右括号：向前找同行配对的左括号（跨行调用不处理，服务端本来就能识别）
    local depth = 0
    for i = col + 1, 1, -1 do
      local c = line:sub(i, i)
      if c == ")" then
        depth = depth + 1
      elseif c == "(" then
        depth = depth - 1
        if depth == 0 then
          paren = i - 1
          break
        end
      end
    end
  elseif is_word_char(char) then
    -- 函数名：跳过标识符 / 空白 / C++ 模板实参，看后面是否紧跟左括号
    local i = col + 1
    while i <= n and is_word_char(line:sub(i, i)) do
      i = i + 1
    end
    i = skip_spaces(i)
    if i <= n and line:sub(i, i) == "<" then
      local depth = 0
      while i <= n do
        local c = line:sub(i, i)
        if c == "<" then
          depth = depth + 1
        elseif c == ">" then
          depth = depth - 1
          if depth == 0 then
            break
          end
        elseif c == ";" or c == "{" or c == "}" or c == '"' or c == "'" then
          return nil -- 扣不到配对的模板实参，多半是比较运算
        end
        i = i + 1
      end
      if depth ~= 0 then
        return nil
      end
      i = skip_spaces(i + 1)
    end
    if i > n or line:sub(i, i) ~= "(" then
      return nil
    end
    paren = i - 1
  else
    return nil
  end

  if not paren then
    return nil
  end
  return { lnum, paren + 1 }
end

-- 上一轮“等浮窗”的轮询是否已经过期（防止它把下一次的浮窗误认成自己的）
local sig_watch_gen = 0

-- 本次“一次性预览”的状态：请求已发出（还没认领到浮窗）/ 认领到的浮窗
local sig_peek_pending = false
local sig_peek_win = nil
local function sig_peek_guarding()
  if sig_peek_pending then
    return true
  end
  return sig_peek_win ~= nil and vim.api.nvim_win_is_valid(sig_peek_win)
end

-- 插件的 CursorHold 逻辑会误关我们的预览：
-- 它在光标空闲后调用 check_lsp_cap() 判断光标是否还在 “( / ,” 这类语境里，
-- 并且会按“触发位置”再发一次签名请求；
-- 而预览常常停在函数名 / 调用括号上，两条路径都会判定为“不该显示”，
-- 于是在 updatetime（0.x 秒）后把浮窗关掉。预览存在期间跳过这两个入口即可，
-- 它们（插入模式的自动更新/关闭）在预览关闭后依然生效。
do
  local plugin = require('lsp_signature')
  local orig_update = plugin.on_UpdateSignature
  if type(orig_update) == "function" then
    plugin.on_UpdateSignature = function(...)
      if sig_peek_guarding() then
        return
      end
      return orig_update(...)
    end
  end
  local orig_should_close = plugin.check_signature_should_close
  if type(orig_should_close) == "function" then
    plugin.check_signature_should_close = function(...)
      if sig_peek_guarding() then
        return
      end
      return orig_should_close(...)
    end
  end
end

vim.keymap.set("n", "ek", function()
  local has_sig = false
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
    if client.server_capabilities.signatureHelpProvider then
      has_sig = true
      break
    end
  end
  if not has_sig then
    vim.notify("当前 buffer 没有支持签名提示的 LSP", vim.log.levels.WARN)
    return
  end

  local sig = require('lsp_signature')
  local zindex = cfg.zindex or 200

  -- 用 zindex 认领签名浮窗，避免误伤其他插件（如 hover）的浮窗
  local function sig_float_win()
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      local c = vim.api.nvim_win_get_config(w)
      if c.relative ~= "" and c.zindex == zindex then
        return w
      end
    end
  end

  -- 浮窗已经显示：再按一次 ek 只做关闭（与光标停在哪无关）
  if sig_float_win() then
    sig_watch_gen = sig_watch_gen + 1 -- 让上一轮残留的轮询立即失效
    sig_peek_pending, sig_peek_win = false, nil
    sig.toggle_float_win()
    -- 插件内部状态万一失同步（winnr 失效），兜底直接关掉认领到的浮窗
    local w = sig_float_win()
    if w and vim.api.nvim_win_is_valid(w) then
      pcall(vim.api.nvim_win_close, w, true)
    end
    return
  end

  local buf, pos = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)
  local wins, win_count = {}, 0
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    wins[w] = true
    win_count = win_count + 1
  end

  local probe = signature_probe_position()
  local helper = require('lsp_signature.helper')
  local can_probe = probe ~= nil
    and helper.make_position_params ~= nil
    and helper.lsp_with ~= nil
    and sig.signature_handler ~= nil

  sig_watch_gen = sig_watch_gen + 1
  local gen = sig_watch_gen
  sig_peek_pending = true -- 从发请求到认领浮窗之间也算“预览进行中”

  if can_probe then
    -- 只改请求里的 position：光标不动，浮窗仍然落在原光标处
    local line = vim.api.nvim_get_current_line()
    local prefix = line:sub(1, probe[2])
    local base = helper.make_position_params()
    local params
    if type(base) == "function" then
      params = function(client)
        local p = base(client, buf)
        p.position = { line = probe[1] - 1, character = vim.str_utfindex(prefix, client.offset_encoding) }
        return p
      end
    else
      params = vim.deepcopy(base)
      params.position = { line = probe[1] - 1, character = vim.str_utfindex(prefix, "utf-16") }
    end
    vim.lsp.buf_request(0, "textDocument/signatureHelp", params, helper.lsp_with(sig.signature_handler, {
      check_completion_visible = true,
      trigger_from_lsp_sig = true,
      toggle = true,
      line_to_cursor = prefix,
      border = (cfg.handler_opts or {}).border,
    }))
  else
    sig.toggle_float_win()
  end

  -- 同步少了一个窗口 = 本次是“关闭”，不需要再监听光标
  if #vim.api.nvim_list_wins() < win_count then
    sig_peek_pending = false
    return
  end

  -- 浮窗要等 LSP 异步返回后才创建：轮询找到它（最多 2s）
  local tries = 0
  local function watch()
    if gen ~= sig_watch_gen then
      return -- 这次按键已经结束 / 另一次按键接管，轮询作废
    end
    tries = tries + 1
    local target
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      local c = vim.api.nvim_win_get_config(w)
      if not wins[w] and c.relative ~= "" and c.zindex == zindex then
        target = w
        break
      end
    end

    if target and vim.api.nvim_win_is_valid(target) then
      local cur = vim.api.nvim_win_get_cursor(0)
      if vim.api.nvim_get_current_buf() ~= buf or cur[1] ~= pos[1] or cur[2] ~= pos[2] then
        -- 浮窗出来前光标已经移走：直接收掉
        sig_peek_pending, sig_peek_win = false, nil
        sig.toggle_float_win()
        return
      end
      sig_peek_pending, sig_peek_win = false, target -- 预览期间屏蔽插件的 CursorHold 逻辑
      -- 与内置 hover 一致：光标移动 / 插入字符时关闭
      vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "InsertCharPre" }, {
        once = true,
        desc = "签名浮窗：光标移动后自动关闭",
        callback = function()
          sig_peek_pending, sig_peek_win = false, nil
          if vim.api.nvim_win_is_valid(target) then
            sig.toggle_float_win() -- 用插件 API 关闭，顺带清理内部状态
          end
        end,
      })
      return
    end

    if tries < 100 then
      vim.defer_fn(watch, 20)
    else
      sig_peek_pending = false
    end
  end
  watch()
end, { silent = true, desc = "签名浮窗：打开/关闭 (ek, 函数名/括号均可)" })


-- 补全菜单：菜单弹出时按 K 选择下一个字段（相当于 <C-n>）
-- 菜单未弹出时 K 仍是普通字母，不影响输入大写 K
vim.keymap.set("i", "K", function()
  if vim.fn.pumvisible() == 1 then
    return "<C-n>"
  end
  return "K"
end, { expr = true, desc = "补全菜单：选下一个 (K)" })


-- ============================================================================
-- 文件功能说明与工作原理
-- ============================================================================
--
-- 【一句话概括】
-- 基于 lsp_signature.nvim 提供“输入时自动提示函数签名”的能力，并在其之上做了
-- 两项增强：浮窗文字比背景更透明、n 模式可用 ek 做一次性签名预览；另外把插入
-- 模式的 K 映射为补全菜单的“选下一个”。
--
-- 【功能清单】
-- 1. 自动签名提示（cfg + setup）
--    · 挂载到所有支持 signatureHelp 的 LSP 客户端（nvim 0.11+ 由插件自动注册
--      LspAttach，无需手写 on_attach）。
--    · 输入 ( 或逗号等触发字符后弹出浮窗，展示函数签名并高亮当前参数；
--      timer_interval=20 降低轮询延迟，代价是请求更频繁。
--    · hint_enable=false：关闭行尾虚拟文本提示，只用浮窗。
--    · zindex=200：抬高浮窗层级，避免被补全菜单盖住。
--
-- 2. 浮窗位置（使用插件/nvim 默认）
--    · 未做定位补丁：位置交给插件与 nvim 的 make_floating_popup_options，
--      默认“尽量显示在当前行上方”（floating_window_above_cur_line 默认为 true），
--      下方空间不足时才改到下方。
--
-- 3. 文字透明度补丁（apply_signature_char_blend）
--    · 给常见语法高亮组显式设置 blend，使浮窗内文字比背景更透明。
--      winblend 只控制浮窗背景，blend 会覆盖 winblend，因此二者可独立调节。
--    · 跳过链接组（link）和不存在的组；并在 ColorScheme 时重新应用。
--
-- 4. 高亮配色（PmenuMatch / PmenuMatchSel）
--    · 补全匹配字段使用 rgb(182, 0, 0) 底色、rgb(225, 213, 90) 文字色；
--    · 签名当前参数仍沿用原来的“跟随 colorscheme 的 Visual 底色”；
--    · 随 ColorScheme 重新施加，避免被配色覆盖。
--
-- 5. 一次性签名预览（n 模式 ek）
--    · 在实参区/函数名/括号上按 ek 弹出签名；再按 ek、移动光标或输入字符即关闭
--      （行为对齐内置 hover）。
--    · 停在函数名/左括号上时，服务端需要 “(” 之后的 position，于是
--      signature_probe_position 计算出“探测位置”，只替换请求里的 position，
--      光标不动、浮窗仍出现在原光标处。
--    · 预览期间临时包装插件的 on_UpdateSignature / check_signature_should_close，
--      阻止其 CursorHold 逻辑把预览当成“不该显示”而自动关闭。
--    · 用 sig_watch_gen 代次号 + sig_peek_pending/sig_peek_win 状态来认领异步
--      返回的浮窗、防止旧轮询误认新浮窗、管理预览生命周期。
--    · 没有支持 signatureHelp 的客户端时 vim.notify 提示，避免按键像失灵。
--
-- 6. 补全菜单 K 映射（插入模式）
--    · pumvisible()==1 时 K 等同 <C-n>（选下一个候选）；否则原样输入 K。
--
-- 【工作原理 / 关键流程】
-- A. 自动提示流程
--    LspAttach → 插件检查 signatureHelpProvider → 绑定 InsertCharPre/CursorMovedI
--    → 输入触发字符 → 定时器按 timer_interval 轮询 → 发送
--    textDocument/signatureHelp → 回调 signature_handler 渲染浮窗（位置交给 nvim 默认逻辑）
--    → close_timeout 后或条件不满足时关闭。
--
-- B. ek 预览流程
--    按键 → 检查是否存在 signatureHelp 客户端（无则提示并返回）
--         → 若浮窗已存在（按 zindex 认领）则关闭、清理状态并使旧轮询失效
--         → 记录当前窗口集合/光标/缓冲区快照
--         → signature_probe_position 判断是否需要探测位置
--              · 需要：构造带探测 position 的 params，发 buf_request，走插件 handler
--              · 不需要：直接 sig.toggle_float_win()
--         → watch() 每 20ms 轮询最多 100 次（约 2s），找出“新出现且 zindex 匹配”
--           的浮窗；期间光标若移动/换 buffer 则收掉；认领成功后注册一次性
--           CursorMoved/CursorMovedI/InsertCharPre 自动关闭。
--
-- C. 状态与并发安全
--    · sig_watch_gen：每次 ek 自增，旧 watch 发现代次不符即退出，避免两次按键
--      的轮询互相干扰。
--    · sig_peek_pending：从发请求到认领浮窗之间的“进行中”标记，期间也屏蔽插件
--      CursorHold 逻辑。
--    · sig_peek_win：已认领的浮窗；只要它仍有效，预览就被视为进行中。
--    · sig_float_win()：按 zindex 识别签名浮窗，避免误关 hover 等其他浮窗。
--
-- 【依赖与注意】
--    · 依赖 lsp_signature.nvim。
--    · ek 以 e 为前缀，会让单独按 e 延迟到 timeoutlen；已用 sl 代替跳词尾规避。
-- ============================================================================
