-- avante.nvim 配置
-- 通过 DMXAPI（OpenAI 兼容网关）调用模型，API Key 从环境变量 DMXAPI_API_KEY 读取

-- suggesting 模式（插入模式行内建议）不应注入 MCP 工具提示：
-- 否则模型会尝试调用 use_mcp_tool 等工具并返回非 JSON 内容，
-- 导致 suggestion.lua 报 "Error while decoding suggestions"。
local skip_mcp_prompt = false

require('avante').setup({
        provider = 'dmxapi',
        -- 自动建议单独使用快速非思考模型，避免聊天模型的长 thinking 拖慢行内建议
        auto_suggestions_provider = 'dmxapi_suggest',
        providers = {
                dmxapi = {
                        __inherited_from = 'openai',
                        endpoint = 'https://www.dmxapi.cn/v1',
                        model = 'deepseek-v4.1-flash-1214',
                        api_key_name = 'DMXAPI_API_KEY',
                        use_response_api = false,
                        support_previous_response_id = false,
                        context_window = 128000,
                },
                dmxapi_suggest = {
                        __inherited_from = 'openai',
                        endpoint = 'https://www.dmxapi.cn/v1',
                        model = 'glm-4-flash',
                        api_key_name = 'DMXAPI_API_KEY',
                        use_response_api = false,
                        support_previous_response_id = false,
                        context_window = 128000,
                        extra_request_body = {
                                temperature = 0,
                        },
                },
        },
        -- MCP Hub 集成：每轮对话把当前运行中的 MCP 服务器/工具说明追加到 system prompt
        system_prompt = function()
                if skip_mcp_prompt then return '' end
                local ok, mcphub = pcall(require, 'mcphub')
                if not ok then return '' end
                local hub = mcphub.get_hub_instance()
                return hub and hub:get_active_servers_prompt() or ''
        end,
        -- MCP Hub 集成：向 avante 注册 use_mcp_tool / access_mcp_resource 两个工具
        custom_tools = function()
                local ok, ext = pcall(require, 'mcphub.extensions.avante')
                if not ok then return {} end
                return { ext.mcp_tool() }
        end,
        -- 用已安装的 telescope 替代 native 选择器
        selector = {
                provider = 'telescope',
        },
        -- 自定义 suggesting 模板（见 avante_prompts/suggesting.avanterules）：
        -- 不含工具使用指南，且明确区分 few-shot 示例与真实文件/光标上下文
        override_prompt_dir = vim.fn.expand('~/.config/nvim/avante_prompts'),
        -- 插入模式建议频率：停手后更快触发，并保留短冷却避免重复请求
        suggestion = {
                debounce = 300,
                throttle = 800,
        },
        windows = {
                position = 'right',
                width = 40,
        },
        behaviour = {
                auto_suggestions = false, -- 开启 suggesting 模式（行内建议）
        },
        mappings = {
                submit = {
                        normal = '<CR>',
                        insert = '<S-CR>', -- 默认是 <C-s>，改为 Shift+Enter 提交
                },
                suggestion = {
                        accept = '<Tab>', -- 默认是 <M-l>，改为 Tab 流接受建议
                },
        },
})

-- 同上：generate_prompts 仅在 suggesting 模式跳过 MCP 的 custom system_prompt
local Llm = require('avante.llm')
local orig_generate_prompts = Llm.generate_prompts
Llm.generate_prompts = function(opts)
        if opts and (opts.mode or require('avante.config').mode) == 'suggesting' then
                local prev = skip_mcp_prompt
                skip_mcp_prompt = true
                local ok, res = pcall(orig_generate_prompts, opts)
                skip_mcp_prompt = prev
                if not ok then error(res, 0) end
                return res
        end
        return orig_generate_prompts(opts)
end

-- suggesting 请求里 suggestion.lua 硬编码的 a.py/fib few-shot 历史容易让小模型（如 glm-4-flash）
-- 混淆甚至回复 "Ok, I understand."；格式示例已写在 suggesting 模板中，这里直接清空历史。
local orig_stream = Llm.stream
Llm.stream = function(opts)
        if opts and opts.mode == 'suggesting' then opts.history_messages = {} end
        return orig_stream(opts)
end

-- 修复 Avante v0.5.0 卡在 generating 的问题：
-- :AvanteStop 只调用 cancel_inflight_request 取消当前 curl/工具，若侧栏请求回调因
-- chat_history 被 reload 替换而失效，on_stop 会提前 return，is_generating 永远不复位。
-- 这里在取消时强制复位所有侧栏的生成状态，确保 :AvanteStop 能解除卡死。
local orig_cancel_inflight_request = Llm.cancel_inflight_request
Llm.cancel_inflight_request = function(...)
        local ok, res = pcall(orig_cancel_inflight_request, ...)
        local avante = require('avante')
        for _, sidebar in pairs(avante.sidebars or {}) do
                if sidebar and sidebar.is_generating then
                        sidebar.is_generating = false
                        sidebar.current_state = nil
                        sidebar._history_cache_invalidated = true
                        pcall(function() sidebar:clear_state() end)
                        pcall(function() sidebar:update_content('', { scroll = false }) end)
                end
        end
        if not ok then error(res, 0) end
        return res
end

-- 生成过程中 reload_chat_history 会替换 self.chat_history 表，导致正在进行的请求的
-- is_current_request() 恒为 false、回调全部丢弃且 is_generating 卡死；生成期间保留当前表。
local Sidebar = require('avante.sidebar')
local orig_reload_chat_history = Sidebar.reload_chat_history
Sidebar.reload_chat_history = function(self)
        local current = self.chat_history
        local res = orig_reload_chat_history(self)
        if self.is_generating and current ~= nil and self.chat_history ~= current then
                self.chat_history = current
        end
        return res
end

-- 生成过程中新建对话/切换历史前先取消当前请求，避免旧回调失效后卡住
local orig_new_chat = Sidebar.new_chat
Sidebar.new_chat = function(self, args, cb)
        if self.is_generating then Llm.cancel_inflight_request() end
        return orig_new_chat(self, args, cb)
end

local orig_switch_to_history = Sidebar.switch_to_history_and_reconnect
Sidebar.switch_to_history_and_reconnect = function(self, ...)
        if self.is_generating then Llm.cancel_inflight_request() end
        return orig_switch_to_history(self, ...)
end

-- 修复 avante 处理终端等带 scheme 的 buffer 路径的问题：
-- term://~//pid:/usr/bin/bash 经 vim.fs.abspath 会变成 <cwd>/term:/~/...，
-- 被 is_in_project 误判为项目内文件，再 relative_path 成 term:/~/...；
-- 之后 token 统计/读文件时拼出 /home/.../term:/...，触发 ENOENT。
local Utils = require('avante.utils')

-- 修复 avante v0.5.0 的 Utils.prepend_line_numbers 行号偏移：
-- vim.iter:enumerate() 从 1 开始，再 + start_line(默认 1) 导致首行被标成 L2；
-- suggesting 模式下模型按 Ln 标签返回的 start_row/end_row 会整体偏大 1，替换错位。
Utils.prepend_line_numbers = function(lines, start_line)
        start_line = start_line or 1
        local numbered = {}
        for i, line in ipairs(lines) do
                numbered[i] = string.format('L%d: %s', start_line + i - 1, line)
        end
        return numbered
end

local function is_scheme_path(path)
        return type(path) == 'string' and path:match('^%a[%w+.-]*://') ~= nil
end

local orig_relative_path = Utils.relative_path
Utils.relative_path = function(absolute)
        if is_scheme_path(absolute) then return absolute end
        return orig_relative_path(absolute)
end

local file_utils = require('avante.utils.file')
local orig_is_in_project = file_utils.is_in_project
file_utils.is_in_project = function(filepath)
        if is_scheme_path(filepath) then return false end
        return orig_is_in_project(filepath)
end

-- 修复 avante 内置 fetch 工具请求失败时的崩溃：
-- html2md.fetch_md 失败时返回的是 Rust/mlua 的 userdata 错误对象（不是 string），
-- avante 的 llm_tools 在拼接 "Error: " .. err 时会对 userdata 抛错：
-- attempt to concatenate local 'err' (a userdata value)
local html2md = require('avante.html2md')
local orig_fetch_md = html2md.fetch_md
html2md.fetch_md = function(url)
        local res, err = orig_fetch_md(url)
        if err ~= nil then return nil, tostring(err) end
        return res, nil
end

-- 选中代码按 <leader>ae 打开的编辑输入浮窗（PromptInput）默认是半透明的：
-- avante 的 ftplugin/AvantePromptInput.lua 会把该窗口的 winblend 设为 5，
-- 提交提示小浮窗（show_shortcuts_hints）又会设为 10，导致能透出背后的代码残影。
-- 这里在创建/刷新浮窗后把 winblend 复位为 0，使其背景使用不透明的 NormalFloat。
local PromptInput = require('avante.ui.prompt_input')

local function disable_winblend(winid)
        if winid and vim.api.nvim_win_is_valid(winid) then
                vim.api.nvim_set_option_value('winblend', 0, { win = winid })
        end
end

local orig_prompt_input_open = PromptInput.open
function PromptInput:open()
        orig_prompt_input_open(self)
        disable_winblend(self.winid)
        disable_winblend(self.shortcuts_hints_winid)
end

local orig_show_shortcuts_hints = PromptInput.show_shortcuts_hints
function PromptInput:show_shortcuts_hints()
        orig_show_shortcuts_hints(self)
        disable_winblend(self.shortcuts_hints_winid)
end
