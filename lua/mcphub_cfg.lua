-- mcphub.nvim 配置
-- mcp-hub 由 init.lua 的 PackChanged 在安装/更新插件时通过 bundled_build.lua 安装到插件目录
require('mcphub').setup({
        use_bundled_binary = true,
        -- MCP 服务器配置文件（默认路径）；不存在时首次启动会自动创建 {"mcpServers":{}}
        config = vim.fn.expand('~/.config/mcphub/servers.json'),
        -- 调用 MCP 工具前弹出确认；可在 :MCPHub 中按 ga 全局切换，或在 servers.json 中按 server/tool 配置 autoApprove
        -- Auto-approve MCP calls from the AI assistant through the built-in neovim/mcphub servers;
        -- external MCP servers still prompt for confirmation.
        -- 例外：neovim 的 edit_file / write_file 不要自动批准，否则 mcphub 会以非交互模式直接改盘保存；
        -- 不自动批准时会进入交互式 diff 界面（. 接受当前、, 拒绝当前、n/p 切换、ga/gr 全部接受/拒绝）
        auto_approve = function(params)
                if params.server_name == 'neovim' then
                        return params.tool_name ~= 'edit_file' and params.tool_name ~= 'write_file'
                end
                return params.server_name == 'mcphub'
        end,
        extensions = {
                avante = {
                        enabled = true,
                        make_slash_commands = true, -- 把 MCP prompts 注册为 avante 的 /mcp:server:prompt 斜杠命令
                },
        },
})
