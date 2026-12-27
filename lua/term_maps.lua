-- ~/.config/nvim/lua/term_maps.lua
-- 底行模式命令缩写：:vnewt / :tnewt / :vnew / :tnew / :getp / :getpn / :w in|de|lv
-- 终端改为 Neovim 原生方式创建（termopen），不再依赖 toggleterm 插件
local map = vim.keymap.set
local keymap = vim.keymap

local M = {}

-- ──────────────────────────────────────────────────────────────────────
-- 新 tab / 新窗口 该继承哪个目录
--   优先：当前 buffer 所在目录（真实文件 buffer）
--   其次：当前窗口生效的 cwd（:tcd / :lcd / 全局）—— Oil、终端等无名 buffer 走这里
--   想严格「只继承上一个标签页的 cwd」，把下面的 if 整段删掉，只留 return vim.fn.getcwd()
-- ──────────────────────────────────────────────────────────────────────
local function source_dir()
  local name = vim.api.nvim_buf_get_name(0)
  if vim.bo.buftype == '' and name ~= '' then
    local dir = vim.fn.fnamemodify(name, ':p:h')
    if vim.fn.isdirectory(dir) == 1 then return dir end
  end
  return vim.fn.getcwd()
end

-- 把当前标签页的 cwd 设为 dir
-- (:tcd 是 tab 局部的；新建 tab 不会继承上一个 tab 的局部目录，必须显式设)
local function set_tab_dir(dir)
  if dir and dir ~= '' and vim.fn.isdirectory(dir) == 1 then
    pcall(vim.cmd.tcd, vim.fn.fnameescape(dir))
  end
end

-- 打开 Oil 到指定目录（不依赖当前 cwd）
local function oil_open(dir)
  pcall(function() require('Oil').clear_dir_hist() end)   -- 打开前先清目录历史
  if not pcall(function() require('oil').open(dir) end) then
    vim.cmd('Oil')
  end
end

-- :vnew / :tnew 的辅助函数。
-- 这里用 vim.cmd 直接执行，不经过命令行输入，所以不会再触发同名缩写（不会递归）。
function M.oil_vsplit()
  local dir = source_dir()                    -- 先记下当前位置（新建窗口后再取就晚了）
  local tab = vim.api.nvim_get_current_tabpage()
  local src = vim.api.nvim_get_current_win()  -- 来源窗口，登记给 <A-j>
  vim.cmd('rightbelow vnew')                  -- 垂直向右新建空窗口
  set_tab_dir(dir)                            -- 本标签页 cwd 对齐，新窗口随之
  oil_open(dir)
  M.track_prev_win(src, tab)                  -- 放最后：避免被 Oil 打开过程中的窗口切换覆盖
end

function M.oil_tabnew()
  local dir = source_dir() -- 新 tab 默认用全局 cwd，所以要手动继承
  vim.cmd('tabnew')        -- 右侧新建标签页
  set_tab_dir(dir)         -- 关键：把新 tab 的 cwd 设为原位置
  oil_open(dir)
end

-- ──────────────────────────────────────────────────────────────────────
-- 原生终端（替代 toggleterm 的 :TermNew）
--   M.term_open('vertical')   → 右方分屏终端
--   M.term_open('horizontal') → 下方分屏终端
--   M.term_open('tab')        → 末尾新建标签页终端（打 t:term_tab 标记）
local function shell_argv()
  if vim.fn.executable('bash') == 1 then
    return { 'bash', '-l' } -- List 形式：直接 exec，不经过 &shell 包一层
  end
  return { vim.o.shell }
end


  function M.term_open(kind)
    local dir = source_dir()                   -- 先记下当前位置：新 tab 会退回全局 cwd
    local tab = vim.api.nvim_get_current_tabpage()
    local src = vim.api.nvim_get_current_win() -- 来源窗口（仅分屏用；'tab' 分支换页了，不用）
    if kind == 'tab' then
                vim.cmd('tabnew')
      vim.cmd('tabmove $')       -- 永远放到末尾：保证 term 区在右侧连续
      vim.t.term_tab = 1         -- 打标记（tab 局部变量，:tabmove 会跟着一起走）
      set_tab_dir(dir)           -- 新 tab 手动继承 cwd
    elseif kind == 'vertical' then
      vim.cmd('rightbelow vsplit') -- 右方分屏
    else
      vim.cmd('belowright split') -- 下方分屏
    end

    local buf = vim.api.nvim_get_current_buf()
    local reusable = vim.bo[buf].buftype == ''
        and vim.api.nvim_buf_get_name(buf) == ''
        and not vim.bo[buf].modified
    if not reusable then
      buf = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_win_set_buf(0, buf)
    end

    vim.fn.termopen(shell_argv(), { cwd = dir }) -- shell 直接在 dir 里启动
    vim.bo[buf].bufhidden = 'hide'
    if kind ~= 'tab' then
      M.track_prev_win(src, tab) -- 同一 tab 里新开的分屏终端：<A-j> 立刻可用
    end
    vim.cmd('startinsert')
  end

  -- 新建标签页继承「上一个标签页的 cwd」（Vim 默认会用全局 cwd，这里补上）
  local last_tab_dir = nil
  vim.api.nvim_create_autocmd('TabLeave', {
    callback = function() last_tab_dir = vim.fn.getcwd() end, -- 离开时还指向旧 tab
  })
  vim.api.nvim_create_autocmd('TabNewEntered', {
    callback = function()
      if last_tab_dir and vim.fn.isdirectory(last_tab_dir) == 1 then
        pcall(vim.cmd.tcd, vim.fn.fnameescape(last_tab_dir))
      end
    end,
  })



  -- getp / getpn：复制当前路径并在底行回显
  --   getpn = 当前路径本体：Oil/目录 → 该目录；文件 → 文件完整路径
  --   getp  = 去掉最后一级：Oil/目录 → 父级目录；文件 → 文件所在目录
  local function strip_slash(p)
    if p == '/' or p:match('^%a:[/\\]$') then return p end -- 根目录不动
    return (p:gsub('[/\\]+$', ''))
  end

  local function path_ctx()
    local buf  = vim.api.nvim_get_current_buf()
    local name = vim.api.nvim_buf_get_name(buf)

    if vim.bo[buf].filetype == 'oil' then
      local ok, oil = pcall(require, 'oil')
      local dir = ok and oil.get_current_dir() or nil
      if dir then
        local pn = strip_slash(dir) -- oil 的 dir 带结尾 '/'
        return { pn = pn, p = vim.fn.fnamemodify(pn, ':h') }
      end
    elseif vim.bo[buf].buftype == '' and name ~= '' then
      local full = vim.fn.fnamemodify(name, ':p')
      if vim.fn.isdirectory(full) == 1 then -- 普通目录 buffer
        local pn = strip_slash(full)
        return { pn = pn, p = vim.fn.fnamemodify(pn, ':h') }
      end
      return { pn = full, p = vim.fn.fnamemodify(full, ':h') }
    end

    -- 无名 buffer / terminal / help：退回窗口 cwd
    local cwd = strip_slash(vim.fn.getcwd())
    return { pn = cwd, p = vim.fn.fnamemodify(cwd, ':h') }
  end

  -- 在底行显示一条消息并强制刷新。
  -- 从命令行 <CR> 的 scheduled 回调里调用时，若此刻命令行还没关掉，
  -- 先等它关闭再 echo（否则消息会被命令行收尾时的重绘冲掉）；
  -- echo 后显式 redraw，并把光标还回窗口（避免停在消息行）。
  local function echo_bottom(msg)
    if vim.fn.getcmdtype() ~= '' then
      vim.schedule(function() echo_bottom(msg) end)
      return
    end
    vim.api.nvim_echo({ { msg } }, true, {})
    pcall(vim.cmd, 'redraw')
    pcall(vim.api.nvim__redraw, { cursor = true, flush = true })
  end

  local function copy_path(kind)
    local path = path_ctx()[kind]
    if not path or path == '' then
      vim.notify('拿不到当前路径', vim.log.levels.WARN)
      return
    end
    vim.fn.setreg('+', path) -- 系统剪贴板
    vim.fn.setreg('"', path) -- 默认寄存器
    echo_bottom(path)        -- 底行刷新出复制的路径
  end


  -- 只有 1 个标签页时，vnew / tnew 先把「两区结构」补齐：
  --   当前是 nvim 页 → 末尾（右）补一个 term 页
  --   当前是 term 页 → 最前（左）补一个 nvim 页（带 Oil）
  local function only_one_tab()
    return vim.fn.tabpagenr('$') == 1
  end

  local function bootstrap_regions()
    if M.in_term_region() then
      M.oil_tabnew()     -- tabnew + Oil（先建在当前页之后）
      vim.cmd('tabmove 0') -- 再挪到第一个位置
    else
      M.term_open('tab') -- 末尾新建 term 标签页
    end
  end

  -- ──────────────────────────────────────────────────────────────────────
  -- 窗口宽度：:w in 加宽 / :w de 减窄 / :w lv 宽度调平
  --   :w 本体是 :write，不能直接建 :w 用户命令（用户命令必须大写开头），
  --   所以挂在下面的底行短语表里：整行精确匹配才拦下，:w、:w 文件名 照常写盘。
  -- ──────────────────────────────────────────────────────────────────────
  local WIN_STEP = 20                                -- 每次增减的列数

  local function win_width(delta)
    local w = vim.api.nvim_win_get_width(0)
    pcall(vim.api.nvim_win_set_width, 0, math.max(1, w + delta))
  end

  -- 本标签页各窗口宽度调平（只动宽度，不动高度）。
  -- 布局树：row = 左右并排（宽度按它分配），col = 上下堆叠（与同列窗口同宽）。
  local function win_level_widths()
    local function node_width(node)
      if node[1] == 'leaf' then return vim.api.nvim_win_get_width(node[2]) end
      local kids, n = node[2], #node[2]
      if node[1] == 'col' then
        -- 上下堆叠：各层宽度相同，取一层即可（相加会重复计算同几列）
        return node_width(kids[1])
      end
      local total = n - 1                            -- 左右并排：竖直分隔列各占 1 列
      for _, kid in ipairs(kids) do total = total + node_width(kid) end
      return total
    end

    local function first_win(node)
      if node[1] == 'leaf' then return node[2] end
      return first_win(node[2][1])
    end

    local function walk(node)
      if node[1] == 'leaf' then return end
      local kids, n = node[2], #node[2]
      if node[1] == 'row' and n > 1 then
        local avail = node_width(node) - (n - 1)
        if avail >= n then
          local each, rest = math.floor(avail / n), avail % n
          for i, kid in ipairs(kids) do
            local target = each + (i <= rest and 1 or 0)  -- 余数列给左边几个，同 wincmd =
            if node_width(kid) ~= target then
              pcall(vim.api.nvim_win_set_width, first_win(kid), target)
            end
          end
        end
      end
      for _, kid in ipairs(kids) do walk(kid) end
    end

    walk(vim.fn.winlayout())
  end


  local phrases = {
    -- nvim 区：进 Oil；term 区：开终端
    vnew  = function()
      if M.in_term_region() then
        M.term_open('vertical') -- term 区：右方分屏终端
      else
        M.oil_vsplit()        -- nvim 区：向右分屏 + Oil
      end
    end,

    tnew  = function()
      if only_one_tab() then
        bootstrap_regions()
      elseif M.in_term_region() then
        M.term_open('tab') -- term 区：末尾 term 标签页
      else
        M.oil_tabnew()   -- nvim 区：新标签页 + Oil
      end
    end,

    getpn = function() copy_path('pn') end,
    getp  = function() copy_path('p') end,

    -- 窗口宽度（w 开头）：in 加宽 20 / de 减窄 20 / lv 宽度调平
    ['w in'] = function() win_width(WIN_STEP) end,
    ['w de'] = function() win_width(-WIN_STEP) end,
    ['w lv'] = win_level_widths,
  }





  map('c', '<CR>', function()
    local line = vim.trim(vim.fn.getcmdline()) -- 允许尾部空格
    if vim.fn.getcmdtype() == ':' and phrases[line] then
      vim.schedule(phrases[line])            -- 先把命令行关掉，再执行动作
      return '\x03'                          -- Ctrl-C：取消这次输入（不把 getp 当命令执行）
    end
    return '\r'                              -- 其它命令原样回车
  end, { expr = true, desc = '底行短语命令' })



  -- -- 全模式：调整标签页顺序（只在当前区域内移动，不跨 nvim 区 / term 区）
  for _, m in ipairs({ 'n', 'v', 'i', 't' }) do
    map(m, '<C-h>', function() M.tab_move(-1) end, { desc = '当前标签页左移（仅本区内）' })
    map(m, '<C-l>', function() M.tab_move(1) end, { desc = '当前标签页右移（仅本区内）' })
  end





  -- 同区内的标签页移动（跨区不跳、首尾不环绕）
  for _, m in ipairs({ 'n', 'v', 'i', 't' }) do
    map(m, '<A-.>', function() M.section_move(1) end, { desc = '本区内下一个标签页' })
    map(m, '<A-,>', function() M.section_move(-1) end, { desc = '本区内上一个标签页' })
  end

  -- Alt + hjkl 切窗口：
  --   * 从终端模式 / 插入模式出发时先退出，避免切完还卡在输入态
  --   * 目标窗口是终端 buffer 时自动 startinsert，切回终端仍保持终端模式
  local function win_enter(target, mode)
    if not target then return end
    if mode == "t" then vim.cmd("stopinsert") end
    if target ~= vim.api.nvim_get_current_win() then
      vim.api.nvim_set_current_win(target)
    end
    if vim.bo.buftype == "terminal" or mode == "i" then
      vim.cmd("startinsert")
    end
  end

  local function win_move(dir)
    local mode = vim.api.nvim_get_mode().mode:sub(1, 1)
    if mode == "t" then vim.cmd("stopinsert") end
    vim.cmd("wincmd " .. dir)
    if vim.bo.buftype == "terminal" or mode == "i" then
      vim.cmd("startinsert")
    end
  end

  -- 当前列内最上 / 最下的普通窗口（浮窗不参与）
  -- 只考察与当前窗口水平区间重叠（同一列）的窗口，避免跨列左右跳
  local function edge_win(bottom)
    local cur = vim.api.nvim_get_current_win()
    local cur_pos = vim.api.nvim_win_get_position(cur)
    local cur_col = cur_pos[2]
    local cur_width = vim.api.nvim_win_get_width(cur)
    local cur_right = cur_col + cur_width
    local cur_center = cur_col + cur_width / 2

    local best, best_row, best_dist
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_get_config(w).relative == "" then
        local pos = vim.api.nvim_win_get_position(w)
        local row, col = pos[1], pos[2]
        local width = vim.api.nvim_win_get_width(w)
        local right = col + width
        if col < cur_right and right > cur_col then
          local dist = math.abs((col + width / 2) - cur_center)
          local better = not best
              or (bottom and (row > best_row or (row == best_row and dist < best_dist)))
              or (not bottom and (row < best_row or (row == best_row and dist < best_dist)))
          if better then best, best_row, best_dist = w, row, dist end
        end
      end
    end
    return best
  end

  local function win_move_edge(bottom)
    local mode = vim.api.nvim_get_mode().mode:sub(1, 1)
    win_enter(edge_win(bottom), mode)
  end

  local actions = {
    h = function() win_move("h") end,
    l = function() win_move("l") end,
    k = function() win_move_edge(false) end, -- 最上面窗口
    j = function() win_move_edge(true) end,  -- 最下面窗口
  }

  for _, k in ipairs({ "h", "j", "k", "l" }) do
    local lh = "<M-" .. k .. ">"
    for _, m in ipairs({ "n", "v", "i", "t" }) do
      map(m, lh, actions[k], { silent = true, desc = "Window " .. k })
    end
  end




  -- ──────────────────────────────────────────────────────────────────────
  -- <A-j>：「上一个窗口」记忆 + 跳转（类似 cd -，再按一次跳回来）
  --   不用 winnr('#') 的原因：它只在「普通切窗口命令」时更新；用 :vnew / vsplit
  --   新建窗口（尤其后面又跟一句 :Oil）后它常常过期或自指，导致 <A-j> 要等一次
  --   <A-,> 之后才生效。这里自己维护一份「窗口访问记录」，每 tab 一个。
  --   用列表而不是单个「上一个窗口」：被记住的窗口一旦被关掉 / 中间夹了浮窗，
  --   记录的 id 就悬空了，<A-j> 会因为「拿不到目标」而变成空操作。列表能顺延到
  --   下一个仍然存在的窗口，再配合 winnr('#') 兜底，基本不会再「按了没反应」。
  -- ──────────────────────────────────────────────────────────────────────
  local win_mru   = {}  -- tabpage -> { 窗口 id, ... }：越靠前 = 越近访问
  local win_leave = nil -- 最近一次离开的窗口（WinEnter 时用来推断来源）

  -- 只记「普通窗口」：浮窗（补全 / 悬浮终端 / notify 等）不进记录
  local function normal_win(win)
    if not win or win == 0 or not vim.api.nvim_win_is_valid(win) then return false end
    local rel = vim.api.nvim_win_get_config(win).relative
    return rel == nil or rel == ''
  end

  local function touch_win(tab, win)
    if not normal_win(win) then return end
    local list = win_mru[tab]
    if not list then list = {}; win_mru[tab] = list end
    for i = #list, 1, -1 do
      if list[i] == win then table.remove(list, i) end
    end
    table.insert(list, 1, win)
  end

  vim.api.nvim_create_autocmd('WinLeave', {
    callback = function()
      win_leave = vim.api.nvim_get_current_win()
    end,
  })

  vim.api.nvim_create_autocmd('WinEnter', {
    callback = function()
      local tab = vim.api.nvim_get_current_tabpage()
      local cur = vim.api.nvim_get_current_win()
      -- 先记来源，再记当前：列表头部形如 { 当前, 来源, ... }
      if win_leave and win_leave ~= cur and normal_win(win_leave)
          and vim.api.nvim_win_get_tabpage(win_leave) == tab then
        touch_win(tab, win_leave)
      end
      touch_win(tab, cur)
    end,
  })

  -- 窗口关了就从记录里摘掉，避免留下悬空 id 让 <A-j> 失效
  vim.api.nvim_create_autocmd('WinClosed', {
    callback = function(args)
      local closed = tonumber(args.match)
      for _, list in pairs(win_mru) do
        for i = #list, 1, -1 do
          if list[i] == closed then table.remove(list, i) end
        end
      end
    end,
  })

  -- 供「新建窗口」的助手调用：把来源窗口登记为 <A-j> 的上一个窗口
  function M.track_prev_win(src, tab)
    tab = tab or vim.api.nvim_get_current_tabpage()
    touch_win(tab, src)
  end

  -- 取「本 tab 里上一个窗口」：记录里第一个仍存在、且不是当前窗口的普通窗口；
  -- 都没有再退回 Vim 自己的 winnr('#')
  local function prev_win_id()
    local tab = vim.api.nvim_get_current_tabpage()
    local cur = vim.api.nvim_get_current_win()

    local list = win_mru[tab]
    if list then
      for _, w in ipairs(list) do
        if w ~= cur and normal_win(w)
            and vim.api.nvim_win_get_tabpage(w) == tab then
          return w
        end
      end
    end

    local n = vim.fn.winnr('#') -- 兜底：Vim 自己的寄存器
    if n == 0 or n == vim.fn.winnr() then return nil end
    local id = vim.fn.win_getid(n)
    return (id ~= 0 and id ~= cur) and id or nil
  end

  local function win_jump_prev()
    local target = prev_win_id()
    if not target then return end -- 只有一个窗口 / 无记录 → 空操作

    local was_term = vim.api.nvim_get_mode().mode:sub(1, 1) == 't'
    if was_term then vim.cmd('stopinsert') end -- 终端模式里先退回 normal

    -- 只切窗口；「上一个窗口」的记录由上面的 WinEnter 自动维护（来回跳 = cd -）
    vim.api.nvim_set_current_win(target)

    local buf = vim.api.nvim_get_current_buf()
    if vim.bo[buf].buftype == 'terminal' then vim.cmd('startinsert') end
  end

  for _, m in ipairs({ 'n', 'v', 'i', 't' }) do
    map(m, '<A-n>', win_jump_prev, { desc = '本标签页内：回上一个窗口（cd -）' })
  end





  -- 数字跳转
  keymap.set("n", "<leader>1", "1gt")
  keymap.set("n", "<leader>2", "2gt")
  keymap.set("n", "<leader>3", "3gt")
  keymap.set("n", "<leader>4", "4gt")
  keymap.set("n", "<leader>5", "5gt")
  keymap.set("n", "<leader>6", "6gt")
  keymap.set("n", "<leader>7", "7gt")
  keymap.set("n", "<leader>8", "8gt")
  keymap.set("n", "<leader>9", "9gt")

  -- space+tab快速切换页面
  local tab_history = {}
  local tab_history_idx = 0
  vim.api.nvim_create_autocmd("TabEnter", {
    callback = function()
      local cur = vim.fn.tabpagenr()
      if #tab_history == 0 or tab_history[#tab_history] ~= cur then
        table.insert(tab_history, cur)
        tab_history_idx = #tab_history
      end
    end,
  })


  -- ──────────────────────────────────────────────────────────────────────
  -- 标签页分成「nvim 区 / term 区」，<A-[> 只在两区之间来回跳
  --   * 每次进入标签页都记下「本区最近一次的位置」
  --   * 切换时跳到另一区最近位置；该位置已不存在就跳到距离最近的另一区标签页
  -- ──────────────────────────────────────────────────────────────────────
  local tab_last = { nvim = nil, term = nil } -- 两区各自的「最近一次」标签页号

  local function tab_group(nr)
    nr = nr or vim.fn.tabpagenr()
    if vim.fn.gettabvar(nr, 'term_tab') == 1 then return 'term' end
    -- 兜底：手工建的终端标签页（该标签页当前窗口里是 term:// buffer）
    local bufs = vim.fn.tabpagebuflist(nr)
    local buf  = bufs[vim.fn.tabpagewinnr(nr)]
    if buf and buf ~= 0 and vim.bo[buf].buftype == 'terminal' then return 'term' end
    return 'nvim'
  end
  function M.in_term_region()
    return tab_group(vim.fn.tabpagenr()) == 'term'
  end

  vim.api.nvim_create_autocmd('TabEnter', {
    desc = '记录两区最近一次所在的标签页',
    callback = function()
      local cur = vim.fn.tabpagenr()
      tab_last[tab_group(cur)] = cur
    end,
  })

  function M.section_toggle()
    local cur   = vim.fn.tabpagenr()
    local grp   = tab_group(cur)
    local other = (grp == 'term') and 'nvim' or 'term'
    local total = vim.fn.tabpagenr('$')

    -- 1) 优先回到另一区「最近一次」的位置（并确认它现在仍属于那一区，
    --    因为关掉标签页会让标号整体前移）
    local want  = tab_last[other]
    if want and want >= 1 and want <= total and tab_group(want) == other then
      vim.cmd(want .. 'tabnext')
      return
    end

    -- 2) 兜底：跳到距离最近的另一区标签页（先左后右，逐圈扩散）
    for d = 1, total do
      for _, nr in ipairs({ cur - d, cur + d }) do
        if nr >= 1 and nr <= total and tab_group(nr) == other then
          vim.cmd(nr .. 'tabnext')
          return
        end
      end
    end
  end

  -- 同区内移动当前标签页：只与相邻的同区标签页交换，跨区/到边界就不做
  function M.tab_move(dir) -- dir = 1 右移 / -1 左移
    local cur    = vim.fn.tabpagenr()
    local total  = vim.fn.tabpagenr('$')
    local target = cur + dir
    if target < 1 or target > total then return end
    if tab_group(cur) ~= tab_group(target) then return end

    local was_term = vim.api.nvim_get_mode().mode:sub(1, 1) == 't'
    if was_term then vim.cmd('stopinsert') end
    vim.cmd(dir > 0 and 'tabmove +1' or 'tabmove -1')
    if was_term then
      local buf = vim.api.nvim_get_current_buf()
      if vim.bo[buf].buftype == 'terminal' then vim.cmd('startinsert') end
    end
  end

  -- 同区内的标签页移动：只在本区里走，跨区/到边界就什么都不做（不环绕、不报错）
  function M.section_move(dir) -- dir = 1 下一个 / -1 上一个
    local cur   = vim.fn.tabpagenr()
    local grp   = tab_group(cur)
    local total = vim.fn.tabpagenr('$')
    local nr    = cur + dir

    while nr >= 1 and nr <= total do
      if tab_group(nr) == grp then
        local was_term = vim.api.nvim_get_mode().mode:sub(1, 1) == 't'
        if was_term then vim.cmd('stopinsert') end
        vim.cmd(nr .. 'tabnext')
        if was_term then
          local buf = vim.api.nvim_get_current_buf()
          if vim.bo[buf].buftype == 'terminal' then vim.cmd('startinsert') end
        end
        return
      end
      nr = nr + dir -- 跳过另一区的标签页
    end
    -- 落到这里 = 本区已经到头 → 空操作
  end

  map({ 'n', 't', 'v', 'i' }, '<A-n>', function()
    local was_term = vim.api.nvim_get_mode().mode:sub(1, 1) == 't'
    if was_term then vim.cmd('stopinsert') end -- 终端模式里先退回 normal 再切标签页
    M.section_toggle()
    if was_term then                         -- 从终端模式出发 → 到终端标签页仍可直接输入
      local buf = vim.api.nvim_get_current_buf()
      if vim.bo[buf].buftype == 'terminal' then vim.cmd('startinsert') end
    end
  end, { desc = 'nvim 区 / term 区 之间切换' })







  vim.api.nvim_create_autocmd('TermOpen', {
    callback = function()
      vim.wo.number = true
      vim.wo.relativenumber = true
      vim.wo.cursorline = true   -- 可选：高亮当前（提示符）行
    end,
  })






_G.TermMaps = M
return M
