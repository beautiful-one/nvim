-- ~/.config/nvim/lua/fileds_replace.lua
-- 字段替换（原 keymaps.lua 的 rA / rl / visual :）：
--   · rA（n 模式）：全文件替换
--   · rl（n 模式）：当前行替换
--   · :（v 模式）：可视选区替换
--
-- 交互输入 old/new：
--   · 输入 old 期间：只在当前替换范围内实时高亮匹配到的字段（FieldsReplaceOld）。
--   · 按 `/` 之后输入 new：只有输入了替代字符才开始预览（用 extmark conceal
--     隐藏匹配字段 + inline 虚拟文本显示 new）；刚按 `/` 时 new 为空仍显示原文。
--     替代字符用 FieldsReplacePreview 高亮（见下方高亮配置）。
--   · <CR> 确认：用 replace_in_range 一次性真正替换（整次只占一步 undo）；
--     Esc / C-c 取消：不改缓冲区，仅还原预览。

local M = {}

local ns = vim.api.nvim_create_namespace('FieldsReplacePreview')

-- ── 高亮配置（自行修改）────────────────────────────────────
-- 高亮字体颜色写入全局变量，便于在任意位置覆盖/修改：
--   vim.g.fields_replace_old_fg     = '#db4b4b' -- 原始文本匹配高亮字体色
--   vim.g.fields_replace_preview_fg = '#1abc9c' -- 替换文本预览高亮字体色
vim.g.fields_replace_old_fg = vim.g.fields_replace_old_fg or '#000000'
vim.g.fields_replace_preview_fg = vim.g.fields_replace_preview_fg or '#000000'

local SEARCH_BG  = '#d62828'   -- 原始文本匹配高亮底色（匹配字段）
local PREVIEW_BG = '#38b000'   -- 替换文   本预览高亮底色（inline 虚拟文本）
-- 方案 1（柔和护眼，适合编辑器）
-- 原始（删除）：#d62828 rgb(214, 40, 40)
-- 更新（新增）：#2a9d8f rgb(42, 157, 143)
-- 方案 2（和你刚才那组高亮风格统一，饱和度更高）
-- 原始（删除）：#b60000 rgb (182, 0, 0)（就是你 PICK_BG）
-- 更新（新增）：#38b000 rgb(56, 176, 0)



local function hl_spec(bg, fg)
  return { bg = bg, fg = fg }
end

-- 原始文本匹配高亮（extmark，只在当前替换范围内高亮）
vim.api.nvim_set_hl(0, 'FieldsReplaceOld', hl_spec(SEARCH_BG, vim.g.fields_replace_old_fg))

-- 替换文本预览高亮
vim.api.nvim_set_hl(0, 'FieldsReplacePreview', hl_spec(PREVIEW_BG, vim.g.fields_replace_preview_fg))

local key_ns = vim.api.nvim_create_namespace('FieldsReplacePromptKey')
local state = nil

local function feed_esc()
  local esc = vim.api.nvim_replace_termcodes('<Esc>', true, false, true)
  pcall(vim.cmd, 'normal! ' .. esc)
end

-- ===========================================================================
--  纯文本替换核心：在 [l1,c1]..[l2,c2] 范围内把 old 换成 new
--  kind: "v" 字符选择 / "V" 整行 / "b" 块选择
-- ===========================================================================
local function replace_in_range(kind, l1, c1, l2, c2, old, new)
  local pat  = old:gsub('([%^%$%(%)%%%.%[%]%*%+%-%?])', '%%%1')  -- 当纯文本匹配
  local repl = new:gsub('%%', '%%%%')
  local total, first = 0, true

  for ln = l1, l2 do
    local text = vim.fn.getline(ln)
    local from, to
    if kind == 'b' then
      from, to = math.min(c1, c2), math.min(math.max(c1, c2), #text)
    elseif kind == 'V' then
      from, to = 1, #text
    else
      from = (ln == l1) and c1 or 1
      to   = math.min((ln == l2) and c2 or #text, #text)
    end

    if from >= 1 and from <= to and to <= #text then
      local head, seg, tail = text:sub(1, from - 1), text:sub(from, to), text:sub(to + 1)
      local n
      seg, n = seg:gsub(pat, repl)
      if n > 0 then
        if not first then pcall(vim.cmd, 'undojoin') end   -- 整次操作只占一步 u
        vim.fn.setline(ln, head .. seg .. tail)
        first, total = false, total + n
      end
    end
  end
  return total
end

-- 在 scope 范围内收集 old 的全部字面量匹配：{ 行(1基), 起始0基字节, 结束0基字节(右开) }
local function collect_matches(buf, scope, old)
  local out = {}
  if old == '' then return out end
  for ln = scope.l1, scope.l2 do
    local text = vim.api.nvim_buf_get_lines(buf, ln - 1, ln, false)[1] or ''
    local from, to
    if scope.kind == 'b' then
      from, to = math.min(scope.c1, scope.c2), math.min(math.max(scope.c1, scope.c2), #text)
    elseif scope.kind == 'V' then
      from, to = 1, #text
    else
      from = (ln == scope.l1) and scope.c1 or 1
      to   = math.min((ln == scope.l2) and scope.c2 or #text, #text)
    end

    if from >= 1 and from <= to and to <= #text then
      local seg = text:sub(from, to)
      local init = 1
      while true do
        local s, e = seg:find(old, init, true)
        if not s then break end
        out[#out + 1] = { ln, from + s - 2, from + e - 1 }
        init = e + 1
      end
    end
  end
  return out
end

local function clear_preview(buf)
  if buf and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_clear_namespace, buf, ns, 0, -1)
  end
end


-- 预览替换显示需要 conceallevel=2（且光标行也允许 conceal）
local function set_conceal(st, on)
  local win = st.win
  if on and not st.conceal_on then
    st.conceal_on = true
    vim.wo[win].conceallevel = 2
    vim.wo[win].concealcursor = 'nvic'
  elseif not on and st.conceal_on then
    st.conceal_on = false
    vim.wo[win].conceallevel = st.old_cl
    vim.wo[win].concealcursor = st.old_cc
  end
end

-- 根据当前输入刷新预览：old 阶段在 scope 内高亮匹配；'/' 后输入了 new 才 conceal + inline
local function render_preview(st, old, new, has_slash)
  local buf = st.buf
  clear_preview(buf)
  if old == '' then
    set_conceal(st, false)
    return
  end
  local matches = collect_matches(buf, st.scope, old)
  -- 刚按 `/` 时 new 还没输入，不隐藏/删除原文；只高亮范围内的匹配
  if not has_slash or new == '' then
    set_conceal(st, false)
    for _, m in ipairs(matches) do
      vim.api.nvim_buf_set_extmark(buf, ns, m[1] - 1, m[2], {
        end_col = m[3],
        hl_group = 'FieldsReplaceOld',
      })
    end
    return
  end

  set_conceal(st, true)
  for _, m in ipairs(matches) do
    local row1, sc, ec = m[1], m[2], m[3]
    vim.api.nvim_buf_set_extmark(buf, ns, row1 - 1, sc, {
      end_col = ec,
      conceal = '',
    })
    vim.api.nvim_buf_set_extmark(buf, ns, row1 - 1, sc, {
      virt_text = { { new, 'FieldsReplacePreview' } },
      virt_text_pos = 'inline',
    })
  end
end

local function schedule_redraw()
  -- 注意：vim.fn.input() 阻塞期间 vim.schedule() 不会执行，必须同步 redraw 才能实时看到高亮/预览
  pcall(vim.cmd, 'redraw')
end

-- 解析当前命令行输入并刷新预览
local function update_from_cmdline()
  if not state or not state.active then return end
  local raw = vim.fn.getcmdline()
  local slash = raw:find('/')
  local old, new, has_slash
  if slash then
    old, new, has_slash = raw:sub(1, slash - 1), raw:sub(slash + 1), true
  else
    old, new, has_slash = raw, '', false
  end
  render_preview(state, old, new, has_slash)
  schedule_redraw()
end

vim.api.nvim_create_autocmd('CmdlineChanged', {
  group = vim.api.nvim_create_augroup('FieldsReplaceCmdline', { clear = true }),
  callback = function()
    if state and state.active then update_from_cmdline() end
  end,
  desc = 'fileds_replace: 实时预览 old/new 输入',
})

-- 统一接口：按 scope 执行一次交互式替换
-- scope = { kind='v'|'V'|'b', l1, c1, l2, c2, name, prompt }
function M.replace(scope)
  if not vim.bo.modifiable then return end
  local buf = vim.api.nvim_get_current_buf()
  local win = vim.api.nvim_get_current_win()
  local view = vim.fn.winsaveview()

  local st = {
    active = true, buf = buf, win = win, scope = scope,
    old_cl = vim.wo[win].conceallevel,
    old_cc = vim.wo[win].concealcursor,
    conceal_on = false,
  }
  state = st

  -- input() 按 Esc 也会返回已输入文本，用 on_key 区分「Esc 取消」和「回车确认」
  local cancelled = false
  vim.on_key(function(key)
    local k = vim.fn.keytrans(key)
    if k == '<Esc>' or k == '<C-C>' then
      cancelled = true
    else
      cancelled = false
    end
  end, key_ns)

  local ok, raw = pcall(vim.fn.input, { prompt = scope.prompt or 'old/new: ', default = '' })
  vim.on_key(nil, key_ns)

  st.active = false
  clear_preview(buf)
  set_conceal(st, false)

  if not ok or cancelled then
    state = nil
    pcall(vim.cmd, 'redraw')
    return
  end

  local rawstr = raw or ''
  local slash = rawstr:find('/')
  local old, new = '', ''
  if slash then
    old = rawstr:sub(1, slash - 1)
    new = rawstr:sub(slash + 1)
  end
  if slash == nil or old == '' then
    state = nil
    vim.notify('format: old/new  (e.g. re/1)', vim.log.levels.WARN)
    pcall(vim.cmd, 'redraw')
    return
  end

  local total = replace_in_range(scope.kind, scope.l1, scope.c1, scope.l2, scope.c2, old, new)

  vim.fn.winrestview(view)                        -- 光标与视口回到执行前
  -- 替换后行可能变短：把光标列夹回行内，免得光标悬在行尾之外
  local row  = vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_get_current_line()
  local col  = math.min(vim.api.nvim_win_get_cursor(0)[2], math.max(#line - 1, 0))
  vim.api.nvim_win_set_cursor(0, { row, col })

  state = nil
  pcall(vim.cmd, 'redraw')
  vim.notify(('replaced %d (%s)'):format(total, scope.name or 'range'), vim.log.levels.INFO)
end

-- 对外便捷接口：全文件 / 当前行 / 可视选区
function M.file_replace()
  local l1 = 1
  local l2 = vim.api.nvim_buf_line_count(0)
  M.replace({ kind = 'V', l1 = l1, c1 = 1, l2 = l2, c2 = 0,
              name = 'whole file', prompt = 'old/new(file): ' })
end

function M.line_replace()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  M.replace({ kind = 'V', l1 = row, c1 = 1, l2 = row, c2 = 0,
              name = 'line', prompt = 'old/new(line): ' })
end

function M.visual_replace()
  local mode = vim.fn.mode()                      -- 'v' / 'V' / '\22'
  local sp, ep = vim.fn.getpos('v'), vim.fn.getpos('.')
  feed_esc()                                      -- 先退出 visual，input() 在 normal 态运行
  -- 与 keymaps.lua 的 x 模式 <Esc> 一致：退出 visual 后光标回到选区起点（原位），
  -- 这样在后面的输入框里按 Esc 取消时也停在原位
  if sp[2] > 0 then
    pcall(vim.api.nvim_win_set_cursor, 0, { sp[2], math.max(sp[3] - 1, 0) })
  end

  local l1, c1, l2, c2 = sp[2], sp[3], ep[2], ep[3]
  if l1 > l2 or (l1 == l2 and c1 > c2) then
    l1, c1, l2, c2 = l2, c2, l1, c1
  end
  local kind = 'v'
  if mode == 'V' then kind = 'V'
  elseif mode:sub(1, 1) == '\22' then kind = 'b' end

  M.replace({ kind = kind, l1 = l1, c1 = c1, l2 = l2, c2 = c2,
              name = 'visual', prompt = 'old/new(visual): ' })
end

M.replace_in_range = replace_in_range

-- 映射（原 keymaps.lua）
vim.keymap.set('n', 'rA', M.file_replace,
  { silent = true, desc = 'replace in file (old/new) 实时预览' })
vim.keymap.set('n', 'rl', M.line_replace,
  { silent = true, desc = 'replace in current line (old/new) 实时预览' })
vim.keymap.set('v', ':', M.visual_replace,
  { silent = true, desc = 'replace in visual selection (old/new) 实时预览' })

return M
