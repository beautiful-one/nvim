-- lua/Oil.lua
local M = {}

-- 页内快速移动（与 keymaps.lua 的 H/L/J/K 完全同一套逻辑）
local function vmove(delta)
  local p   = vim.fn.getcurpos()                 -- {bufnum, lnum, col, off, curswant}
  local row = math.max(vim.fn.line('w0'),
              math.min(p[2] + delta, vim.fn.line('w$'),
                       vim.api.nvim_buf_line_count(0)))
  vim.fn.setpos('.', { p[1], row, p[3], p[4], p[5] })
end

local function hmove(delta)
  local p    = vim.fn.getcurpos()
  local line = vim.api.nvim_get_current_line()
  local lo   = line:find('%S') or 1              -- 首个非空白列
  local hi   = math.max(#line, lo)               -- 行尾列
  local col  = math.max(lo, math.min(p[3] + delta, hi))
  vim.fn.setpos('.', { p[1], p[2], col, p[4], 0 })
end

-- 标签页同区域内移动（与 term_maps 中的 <C-h>/<C-l> 共用同一套逻辑）
local function tab_move(dir)
  local ok, tm = pcall(require, 'term_maps')
  if ok and tm.tab_move then tm.tab_move(dir) end
end

-- ──────────────────────────────────────────────────────────────────────
-- 目录导航历史：{ 上一个目录 / [ 下一个目录（类似 <C-o> / <C-i>）
-- ──────────────────────────────────────────────────────────────────────
local dir_hist = { dirs = {}, idx = 0 }   -- idx 指向「当前目录」在 dirs 里的位置（1 基）

local function norm_dir(d)
  if not d or d == '' then return nil end
  local s = d:gsub('[/\\]+$', '')          -- 去掉结尾的 '/'（oil 的 get_current_dir 会带）
  return s ~= '' and s or d                -- 根目录原样
end

local function oil_cur_dir()
  local ok, oil = pcall(require, 'oil')
  if not ok then return nil end
  local okd, d = pcall(oil.get_current_dir)
  return okd and norm_dir(d) or nil
end

-- Oil 渲染完一个目录后调用：把「当前目录」记进历史（去重 + 砍掉前进方向）
local function record_dir()
  local d = oil_cur_dir()
  if not d then return end
  if dir_hist.dirs[dir_hist.idx] == d then return end   -- 就是当前项（含我们自己跳回来的情况）
  for i = #dir_hist.dirs, dir_hist.idx + 1, -1 do dir_hist.dirs[i] = nil end
  dir_hist.dirs[#dir_hist.dirs + 1] = d
  dir_hist.idx = #dir_hist.dirs
end

-- 跳到历史里的第 idx 个目录
local function goto_dir(idx)
  local d = dir_hist.dirs[idx]
  if not d then return end
  dir_hist.idx = idx
  local oil = require('oil')

  -- Oil 用 :edit 打开目录，:edit 本身算一次 jump，会污染 jumplist。
  -- 临时给 Oil 的 :edit 注入 :keepjumps，避免压栈。
  local orig_edit = vim.cmd.edit
  vim.cmd.edit = function(arg)
    if type(arg) == 'table' then
      arg.mods = arg.mods or {}
      arg.mods.keepjumps = true
    end
    return orig_edit(arg)
  end

  local ok = false
  if type(oil.set_current_dir) == "function" then ok = pcall(oil.set_current_dir, d) end
  if not ok then pcall(oil.open, d) end

  vim.cmd.edit = nil   -- 还原
end

-- 清空目录历史
local function clear_dir_hist()
  dir_hist.dirs, dir_hist.idx = {}, 0
end


M.setup = function()
  require('oil').setup({
    default_file_explorer = true,   -- :e 打开目录时自动用 Oil
    constrain_cursor = "name",

    keymaps = {
      -- ── 页内快速移动（本套逻辑）──
      -- ["H"]     = function() hmove(-4)  end,   -- 左移 4
      -- ["L"]     = function() hmove( 4)  end,   -- 右移 4
      -- ["J"]     = function() vmove( 4)  end,   -- 下移 4（不出页）
      -- ["K"]     = function() vmove(-4)  end,   -- 上移 4（不出页）
      -- 标签页同区域内移动（覆盖 Oil 默认的 <C-h>/<C-l>）
      ["<C-h>"] = function() tab_move(-1) end,
      ["<C-l>"] = function() tab_move(1) end,
          -- 目录导航历史（类似 <C-o> / <C-i>）
          ["{"] = function() goto_dir(dir_hist.idx - 1) end,   -- 上一个目录
          ["["] = function() goto_dir(dir_hist.idx + 1) end,   -- 下一个目录

      -- ── 原有按键（从 init.lua 迁来）──
      ["e/"] = { "actions.show_help", mode = "n" },                    -- 显示帮助
      ["p"]  = "actions.preview",                                       -- 预览文件
      ["q"]  = { "actions.close", mode = "n" },                         -- 关闭当前目录
      ["fl"] = "actions.refresh",                                       -- 刷新当前目录
      ["ep"] = { "actions.open_cwd", mode = "n" },                      -- 打开当前目录
      ["e~"] = { "actions.cd", opts = { scope = "tab" }, mode = "n" },  -- 切换到当前标签页
      ["es"] = { "actions.change_sort", mode = "n" },                   -- 切换排序
      ["eo"] = "actions.open_external",                                 -- 打开外部目录
      ["e."] = { "actions.toggle_hidden", mode = "n" },                 -- 切换隐藏文件
      ["eb"] = { "actions.toggle_trash", mode = "n" },                  -- 切换回收站

      -- 窗口操作
      ["_"] = { "<C-w>10<", mode = "n" },

      -- 禁用
      ["<C-s>"] = "<Nop>",
      ["<C-t>"] = "<Nop>",
      ["-"]     = "<Nop>",
      ["<CR>"]  = function()
        local oil = require("oil")
        local entry, dir = oil.get_cursor_entry(), oil.get_current_dir()
        if entry and dir then
          local st = vim.uv.fs_stat(dir .. entry.name) -- get_current_dir 带结尾 '/'
          if st and st.type ~= "file" and st.type ~= "directory" then
            vim.notify(("Open disabled"):format(entry.name, st.type), vim.log.levels.WARN)
            return
          end
        end
        require("oil.actions").select.callback() -- 与默认行为等价
      end,
    },
  })
  -- 记录：Oil 渲染完一个目录触发 OilEnter
  vim.api.nvim_create_autocmd('User', {
    pattern = 'OilEnter',
    callback = function() record_dir() end,
  })
  -- 记录兜底：进入 / 切换 oil buffer（含 Oil 内部换目录）时也记一笔
  vim.api.nvim_create_autocmd('BufEnter', {
    callback = function()
      if vim.bo.filetype == 'oil' then record_dir() end
    end,
  })
end

M.clear_dir_hist = clear_dir_hist

return M
