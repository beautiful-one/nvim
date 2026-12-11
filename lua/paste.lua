-- 粘贴统一配置：n / i / x 三种模式下 V 的行为
--  - n：p 语义向后插入，== 格式化粘贴块，光标保持原位不动（原有实现）
--  - i：向前插入（原生 <C-r><C-o>），光标落在粘贴内容末尾，始终留在插入模式
--  - x：覆盖选区，== 格式化替换进来的块，光标落在块尾
-- 所有路径都不污染无名寄存器 / 系统剪贴板。
-- 终端 bracketed paste（vim.paste）由 keymaps.lua 的钩子调用本文件的
-- _G.overwrite_paste_selection，走同一套覆盖粘贴逻辑。

-- 粘贴（p 语义，向后插入）并格式化粘贴块，光标保持原位不动
local function paste_and_format()
  if not vim.bo.modifiable then return end
  if vim.fn.getreg('"') == '' then return end
  local linewise = (vim.fn.getregtype('"') == 'V')
  local n = #vim.fn.getreg('"', 1, 1)
  if n == 0 then n = 1 end

  -- 记住原光标位置，最后原样还原：无论粘贴 / == 怎么改行，光标都不动。
  -- （不用 extmark 追踪：光标停在行首缩进里时 == 会把缩进重排掉，extmark 列被挤到 0；
  --   空行上 col 0 的 extmark 重力模糊，粘贴后漂到行尾 —— 两处都会让光标跳走。）
  local cur0 = vim.api.nvim_win_get_cursor(0)
  local row0 = cur0[1]

  vim.cmd('normal! p')

  local s = linewise and (row0 + 1) or row0
  local e = math.min(s + n - 1, vim.api.nvim_buf_line_count(0))

  vim.cmd(('silent %d,%dnormal! =='):format(s, e))

  -- 原样还原：行号必在（p 只插入不删行）；列超出时 nvim_win_set_cursor 自动夹到行尾
  pcall(vim.api.nvim_win_set_cursor, 0, { cur0[1], cur0[2] })
end

vim.keymap.set("n", "V", paste_and_format, { desc = "粘贴（p 语义，向后插入）并格式化粘贴块，光标不动" })

-- i 模式：向前插入，光标落在粘贴内容末尾，且始终留在插入模式。
-- 直接用 Vim 原生插入粘贴，插入点、光标落点、模式都由 Vim 保证，
-- 不需要先 <Esc> 再改缓冲（那样在映射回调里用 feedkeys('x') 执行插入类按键并不可靠）。
--  - 字符/块寄存器：<C-r><C-o> 字面插入（不触发自动缩进，等同"普遍粘贴"）
--  - 行寄存器    ：<C-r>    原样插入（<C-r><C-o> 会把整行块放到光标所在行之前）
-- 用排队喂键（'n'，不立即执行）：等映射返回后，按键在插入模式下被正常处理。
vim.keymap.set("i", "V", function()
  if not vim.bo.modifiable then return end
  if vim.fn.getreg('"') == '' then return end
  local keys = (vim.fn.getregtype('"') == 'V') and '<C-r>"' or '<C-r><C-o>"'
  vim.api.nvim_feedkeys(
    vim.api.nvim_replace_termcodes(keys, true, false, true), 'n', false)
end, { desc = "粘贴（向前插入）并保持插入模式，光标落在粘贴内容末尾" })


-- ──────────────────────────────────────────────────────────────────────────
-- 覆盖粘贴：x 模式 V / 终端 bracketed paste（vim.paste）共用
do
  local MAXCOL = 0x7fffffff   -- 用常量而不是 math.maxinteger：Neovim 是 LuaJIT/Lua 5.1

  -- text     ：要覆盖粘贴的内容。nil 时读无名寄存器（xmap 路径）；
  --            终端 bracketed paste 传入的文本不在任何寄存器里，必须由调用方给。
  -- deferred ：true 时把「退出可视模式 + == 重排」延到 vim.schedule，供 vim.paste 回调使用。
  local function overwrite_paste(text, deferred)
    local buf = vim.api.nvim_get_current_buf()
    if not vim.bo[buf].modifiable then
      vim.notify('覆盖粘贴：缓冲区不可修改', vim.log.levels.WARN)
      return false
    end

    -- 1) 取内容（读寄存器是只读操作，不写）
    local src = text or vim.fn.getreg('"')
    if src == '' then return false end

    -- 2) 取选区类型与范围。
    --    类型必须用 nvim_get_mode()：visualmode() 在「仍处于可视模式中」时
    --    并不可靠（实测会返回空串），拿它判断会把 V 当成字符选段。
    --    起点用 'v' 标记、终点用光标；'< / '> 只在可视模式真正结束后才更新，
    --    因此仅当取不到 'v 时才兜底。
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
      -- 不在可视模式：退回上次选区的标记，类型也取上次的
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

    -- pcall 里只改缓冲区，并记录：需要 == 的行范围 fmt_s..fmt_e、目标光标 (crow, ccol)。
    -- 与 n 模式 V 一致，覆盖粘贴进来的块也做 == 缩进格式化；
    -- == 会改行首缩进（行长会变），所以光标列放到 == 之后再算。
    local fmt_s, fmt_e
    local tail          -- 字符选择保留的行尾后缀（算光标列要用）
    local crow, ccol

    local ok, err = pcall(function()
      if vmode == 'V' then
        -- ── 行选择：整行替换 ──────────────────────────────────────────
        local lines = vim.split(src, '\n', { plain = true })
        if #lines > 1 and lines[#lines] == '' then table.remove(lines) end
        if #lines == 0 then lines = { '' } end
        vim.api.nvim_buf_set_lines(buf, sr - 1, er, false, lines)
        fmt_s, fmt_e = sr, sr + #lines - 1
        crow, ccol = fmt_e, 0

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
          local text  = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
          local piece = pieces[i] or ''
          local l     = math.min(left, #text)
          if right >= MAXCOL then
            out[#out + 1] = text:sub(1, l) .. piece          -- 覆盖到行尾
          else
            local r = math.min(right, #text)
            if l > r then
              out[#out + 1] = text:sub(1, l) .. piece .. text:sub(l + 1)
            else
              out[#out + 1] = text:sub(1, l) .. piece .. text:sub(r + 2)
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
          tail_start = #l2 + 1                 -- 覆盖到行尾（不含换行）
        else
          ec = math.min(ec, #l2)
          tail_start = ec + 2                  -- 丢掉 0 基的 ec 这个字符及其之前
        end

        local head = l1:sub(1, sc)
        tail = l2:sub(tail_start)
        local body = head .. src .. tail

        local lines = vim.split(body, '\n', { plain = true })
        vim.api.nvim_buf_set_lines(buf, sr - 1, er, false, lines)

        local nl = select(2, src:gsub('\n', ''))
        fmt_s, fmt_e = sr, sr + nl
        crow = fmt_e
        ccol = nil                              -- 等 == 之后按行尾 - #tail 算
      end
    end)

    if not ok then
      vim.notify('覆盖粘贴失败：' .. tostring(err), vim.log.levels.ERROR)
      return
    end

    -- 3) 离开可视模式（<Esc> 不写寄存器）
    local function finish()
      local m = vim.fn.mode()
      if m == 'v' or m == 'V' or m:sub(1, 1) == '\22' then
        vim.api.nvim_feedkeys(
          vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
      end
    end

    -- 4) 与 n 模式 V 一致：退出可视模式后，对粘贴进来的块做 == 缩进格式化，
    --    再按格式化后的行重算光标列。
    --    :normal 在可视模式下不可靠（== 会变成对选区的 =），所以必须先 finish()。
    local function format_and_reposition()
      vim.cmd(('silent %d,%dnormal! =='):format(fmt_s, fmt_e))
      local last = vim.api.nvim_buf_get_lines(buf, crow - 1, crow, false)[1] or ''
      local cc = ccol
      if vmode == 'v' then
        cc = math.max(0, math.min(#last - #tail, #last - 1))   -- 插入内容末尾（行尾 - 后缀）
      end
      pcall(vim.api.nvim_win_set_cursor, 0, { crow, math.min(cc, math.max(#last - 1, 0)) })
    end

    -- vim.paste 回调里直接 feedkeys 不安全，退出可视模式 + == 重排一起交回事件循环
    if deferred then
      vim.schedule(function() finish(); format_and_reposition() end)
    else
      finish()
      format_and_reposition()
    end
    return true
  end

  vim.keymap.set('x', 'V', overwrite_paste)
  -- 供 keymaps.lua 里的 vim.paste（终端 bracketed paste）复用同一套逻辑
  _G.overwrite_paste_selection = function(text) return overwrite_paste(text, true) end
end
