-- 粘贴统一配置（T）：
--   n: T 向后粘贴（p 语义，光标后），光标不动
--   i: T 向前粘贴（插入点前，字面粘贴）
--   v: T 覆盖替换选区（不改变寄存器）
-- 三种模式粘贴后都会对粘贴内容所在的所有行自动格式化（复用 keymaps.lua 的 _G.reflow_range）。
-- 所有路径都不污染无名寄存器 / 系统剪贴板。
--
-- 粘贴源：系统剪贴板 +（options.lua 里配了带缓存的 win32yank provider）。
-- 想改回 Neovim 无名寄存器，把 REG 改成 '"'。
local REG = '+'

local map = vim.keymap.set

-- 复用 keymaps.lua 的格式化入口；若尚未加载则跳过
local function reflow(s, e, opts)
  if s <= e and _G.reflow_range then
    _G.reflow_range(s, e, opts)
  end
end

-- ──────────────────────────────────────────────────────────────────────────
-- 覆盖粘贴：v 模式 T / 终端 bracketed paste（vim.paste）共用
-- 直接改缓冲区，不碰任何寄存器；结束后对粘贴内容所在行做格式化。
do
  local MAXCOL = 0x7fffffff   -- 用常量而不是 math.maxinteger：Neovim 是 LuaJIT/Lua 5.1
  local ESC = vim.api.nvim_replace_termcodes('<Esc>', true, false, true)

  local function overwrite_selection(text, deferred)
    local buf = vim.api.nvim_get_current_buf()
    if not vim.bo[buf].modifiable then return false end

    local src = text or vim.fn.getreg(REG)
    if src == '' then return false end

    -- 选区类型用 nvim_get_mode()：visualmode() 在仍处于可视模式时不可靠
    local raw = vim.api.nvim_get_mode().mode     -- v / V / \22 / s / S / \19
    local vmode
    if raw:sub(1, 1) == '\22' or raw:sub(1, 1) == '\19' then
      vmode = '\22'                              -- 块选择（含 select 块）
    elseif raw == 'V' or raw == 'S' then
      vmode = 'V'                                -- 行选择
    else
      vmode = 'v'                                -- 字符选择
    end

    local a, b = vim.fn.getpos('v'), vim.fn.getpos('.')
    if a[2] == 0 or b[2] == 0 then
      local last = vim.fn.visualmode()
      if last == 'V' or last == '\22' or last == 'v' then vmode = last end
      a, b = vim.fn.getpos("'<"), vim.fn.getpos("'>")
    end
    if a[2] == 0 or b[2] == 0 then return false end

    local ar, ac = a[2], a[3] - 1                -- 转成 0 基列
    local br, bc = b[2], b[3] - 1

    local sr, er, sc, ec
    if vmode == 'V' then
      sr, er = math.min(ar, br), math.max(ar, br)
      sc, ec = 0, 0
    elseif ar < br or (ar == br and ac <= bc) then
      sr, sc, er, ec = ar, ac, br, bc
    else
      sr, sc, er, ec = br, bc, ar, ac
    end

    -- 默认 selection=inclusive，这里兼容一下 exclusive，免得多覆盖一个字符
    if vim.o.selection == 'exclusive' and vmode ~= 'V' then
      ec = (ec >= MAXCOL) and (MAXCOL - 1) or (ec - 1)
    end

    local crow, ccol, tail, fmt_s, fmt_e
    local ok, err = pcall(function()
      if vmode == 'V' then
        -- ── 行选择：整行替换 ──────────────────────────────────────────
        local lines = vim.split(src, '\n', { plain = true })
        if #lines > 1 and lines[#lines] == '' then table.remove(lines) end
        if #lines == 0 then lines = { '' } end
        vim.api.nvim_buf_set_lines(buf, sr - 1, er, false, lines)
        fmt_s, fmt_e = sr, sr + #lines - 1
        crow, ccol = sr, 0

      elseif vmode == '\22' then
        -- ── 块选择：逐行替换同一列区间 ────────────────────────────────
        local left, right
        if ec >= MAXCOL then
          left, right = sc, MAXCOL
        elseif sc >= MAXCOL then
          left, right = ec, MAXCOL
        else
          left, right = math.min(sc, ec), math.max(sc, ec)
        end

        local pieces = vim.split(src, '\n', { plain = true })
        local out = {}
        for i = 1, er - sr + 1 do
          local row   = sr + i - 1
          local line  = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
          local piece = pieces[i] or ''
          local l     = math.min(left, #line)
          if right >= MAXCOL then
            out[#out + 1] = line:sub(1, l) .. piece
          else
            local r = math.min(right, #line)
            if l > r then
              out[#out + 1] = line:sub(1, l) .. piece .. line:sub(l + 1)
            else
              out[#out + 1] = line:sub(1, l) .. piece .. line:sub(r + 2)
            end
          end
        end
        vim.api.nvim_buf_set_lines(buf, sr - 1, er, false, out)
        fmt_s, fmt_e = sr, er
        crow = sr
        ccol = math.min(left, math.max(#(out[1] or '') - 1, 0))

      else
        -- ── 字符选择：首行前缀 + 寄存器内容 + 末行后缀 ────────────────
        local l1 = vim.api.nvim_buf_get_lines(buf, sr - 1, sr, false)[1] or ''
        local l2 = vim.api.nvim_buf_get_lines(buf, er - 1, er, false)[1] or ''
        sc = math.min(sc, #l1)

        local tail_start
        if ec >= MAXCOL then
          tail_start = #l2 + 1                   -- 覆盖到行尾（不含换行）
        else
          ec = math.min(ec, #l2)
          tail_start = ec + 2                    -- 丢掉 0 基的 ec 这个字符及其之前
        end

        local head = l1:sub(1, sc)
        tail = l2:sub(tail_start)
        local body = head .. src .. tail

        local lines = vim.split(body, '\n', { plain = true })
        vim.api.nvim_buf_set_lines(buf, sr - 1, er, false, lines)

        local nl = select(2, src:gsub('\n', ''))
        fmt_s, fmt_e = sr, sr + nl
        crow = fmt_e
        ccol = nil                              -- 格式化后按行尾 - #tail 算
      end
    end)

    if not ok then
      vim.notify('覆盖粘贴失败：' .. tostring(err), vim.log.levels.ERROR)
      return false
    end

    -- 离开可视模式（<Esc> 不写寄存器）
    local function finish()
      local m = vim.fn.mode()
      if m == 'v' or m == 'V' or m == 's' or m == 'S'
        or m:sub(1, 1) == '\22' or m:sub(1, 1) == '\19' then
        vim.api.nvim_feedkeys(ESC, 'nx', false)
      end
    end

    local function reposition()
      local last = vim.api.nvim_buf_get_lines(buf, crow - 1, crow, false)[1] or ''
      local cc = ccol
      if vmode == 'v' then
        cc = math.max(0, math.min(#last - #(tail or ''), math.max(#last - 1, 0)))
      end
      pcall(vim.api.nvim_win_set_cursor, 0, { crow, math.min(cc or 0, math.max(#last - 1, 0)) })
    end

    local function run()
      finish()
      reflow(fmt_s, fmt_e)
      reposition()
    end

    -- vim.paste 回调里直接 feedkeys 不安全，退出可视模式 + 格式化 + 光标定位交回事件循环
    if deferred then
      vim.schedule(run)
    else
      run()
    end
    return true
  end

  -- v 模式 T：覆盖选区 + 格式化
  map('v', 'T', function()
    if not vim.bo.modifiable then return end
    if vim.fn.getreg(REG) == '' then return end
    overwrite_selection(nil, false)
  end, { desc = '覆盖替换选区并格式化（不改变寄存器）' })

  -- 供 keymaps.lua 里的 vim.paste（终端 bracketed paste）复用
  _G.overwrite_paste_selection = function(text) return overwrite_selection(text, true) end
end

-- ──────────────────────────────────────────────────────────────────────────
-- n 模式：向后粘贴（p 语义），光标不动，格式化粘贴内容所在行
map('n', 'T', function()
  if not vim.bo.modifiable then return end
  if vim.fn.getreg(REG) == '' then return end

  local pos = vim.api.nvim_win_get_cursor(0)   -- {行, 0 基列}
  local rt = vim.fn.getregtype(REG)
  local n = #vim.fn.getreg(REG, 1, 1)
  if n == 0 then n = 1 end

  vim.cmd('normal! "' .. REG .. 'p')

  local linewise = (rt == 'V')
  local s = linewise and (pos[1] + 1) or pos[1]
  local e = math.min(s + n - 1, vim.api.nvim_buf_line_count(0))

  -- 还原光标；p 只改当前行或在其下方插行，原行号必在，列越界时夹到行尾
  local line = vim.api.nvim_buf_get_lines(0, pos[1] - 1, pos[1], false)[1] or ''
  vim.api.nvim_win_set_cursor(0, { pos[1], math.min(pos[2], math.max(#line - 1, 0)) })

  reflow(s, e)
end, { desc = '粘贴（向后，光标后，光标不动，自动格式化）' })

-- ──────────────────────────────────────────────────────────────────────────
-- i 模式：向前粘贴（插入点前，字面粘贴），格式化粘贴内容所在行
map('i', 'T', function()
  if not vim.bo.modifiable then return end
  local src = vim.fn.getreg(REG)
  if src == '' then return end

  local rt = vim.fn.getregtype(REG)
  local lines = vim.fn.getreg(REG, 1, 1)
  if #lines == 0 then lines = { '' } end

  local pos = vim.api.nvim_win_get_cursor(0)
  local row, col = pos[1], pos[2]

  local s, e, crow, suffix
  if rt == 'V' then
    -- 行选择：插到当前行上方；原行下移，光标停原行行首（与 <C-r><C-o> 一致）
    vim.api.nvim_buf_set_lines(0, row - 1, row - 1, false, lines)
    s, e = row, row + #lines - 1
    crow = row + #lines
  else
    -- 字符/块选择：在插入点插入文本；多行时首行接前缀、末行接后缀
    local line0 = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
    col = math.min(col, #line0)
    suffix = line0:sub(col + 1)
    vim.api.nvim_buf_set_text(0, row - 1, col, row - 1, col, lines)
    s, e = row, row + #lines - 1
    crow = row + #lines - 1
  end

  local function place_cursor()
    local last = vim.api.nvim_buf_get_lines(0, crow - 1, crow, false)[1] or ''
    local c = (rt == 'V') and 0 or math.max(0, #last - #(suffix or ''))
    pcall(vim.api.nvim_win_set_cursor, 0, { crow, c })
  end

  place_cursor()
  reflow(s, e, { keepmode = true })
  place_cursor()
end, { desc = '粘贴（向前，插入点前，字面粘贴，自动格式化）' })
