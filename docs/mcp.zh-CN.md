# 用 MCP 连接 TrackCrate

## 第一次连接

1. 把 TrackCrate 放在准备长期使用的位置。打开 **设置 → MCP**，选择访问权限。初始设置为「写入前询问」。
2. 在需要使用的客户端旁点 **配置并开启**。如果服务已经开启，按钮显示 **一键配置**。只会写入选中客户端的用户配置，检测本身不启动客户端。
3. 在客户端重新加载 MCP 服务或重启客户端。如果客户端要求信任本地服务，请核对命令路径。列表中的「已配置」只表示配置文件匹配。
4. 试着说「用 TrackCrate 列出我的歌单，再查一下曲库里有哪些歌的备注包含『旅行』」。首次执行工具时，客户端可唤起同一位置的 TrackCrate。

也可以说「列出我自己发布的那首歌的几个候选版本，给我看标题、频道和链接，选好再加入下载队列」。下载只适用于你有权保存的内容。完成后可以让客户端用任务返回的曲目 ID 新建歌单或追加到已有歌单。

点 **移除** 只删除与当前命令和参数匹配的 `trackcrate` 条目。修改过的同名条目会保留。移动 App 前请先移除配置，移动后重新添加。若不再使用 MCP，请同时关闭服务。只移除配置不会断开已经运行的客户端。

## 权限与数据范围

- **只读** 可搜索网络、查看当前曲库、曲目备注、歌单和队列。启用服务即允许同一 macOS 用户下能运行本 App 的本地程序调用这些查询。客户端可能把返回的数据传给它使用的模型。
- **写入前询问** 每次下载、取消任务、编辑曲目或歌单都要在 Mac 上确认。拒绝后不会写入。
- **直接写入** 授权上述本机程序直接改动当前曲库和队列。移除整首曲目或整个歌单仍然要单独确认。移除曲目保留磁盘文件，删除歌单保留曲目。
- MCP 调用不会请求 TrackCrate 中选定的 Agent，也不需要配置模型密钥。在线搜索和下载会联系所选平台，依赖与 App 相同。外部客户端本身的模型使用和收费由该客户端控制。
- 服务使用 [MCP 标准输入输出](https://modelcontextprotocol.io/specification/latest/basic/transports/stdio)。每个客户端启动一个 `--mcp` 进程，通过当前用户私有的 Unix 套接字把工具调用交给同一可执行文件启动的 App。没有 HTTP 端口、跨设备接入、任意命令或文件路径参数。
- 查询和写入针对当前打开的曲库。下载任务由 App 串行执行，客户端退出或关闭 MCP 不取消已接收的任务。可在浮窗或曲库的队列菜单停止。队列和最近任务只保存在本次 App 进程内，已保存的曲目和歌单会持久化。客户端断开时，尚未获准的写入会自动关闭确认框。

## 客户端

| 检测到的客户端 | 用户配置位置或方式 |
| --- | --- |
| [Codex](https://developers.openai.com/codex/mcp/) | 用已安装的 `codex mcp` 管理 `$CODEX_HOME/config.toml`，默认在 `~/.codex` |
| [Claude Code](https://code.claude.com/docs/en/mcp) | `~/.claude.json` |
| [Claude Desktop](https://modelcontextprotocol.io/docs/develop/connect-local-servers) | `~/Library/Application Support/Claude/claude_desktop_config.json` |
| [VS Code](https://code.visualstudio.com/docs/agents/reference/mcp-configuration) / Insiders | `~/Library/Application Support/Code/User/mcp.json` 或 `Code - Insiders` 对应文件，使用 `servers` |
| [Antigravity](https://antigravity.google/docs/mcp/) | `~/.gemini/config/mcp_config.json`，兼容旧版 `~/.gemini/antigravity/mcp_config.json` |
| [Cursor / Grok Build](https://docs.grok.com/build/agents-window/mcp) | `~/.cursor/mcp.json` |
| [Gemini CLI](https://geminicli.com/docs/tools/mcp-server/) | `~/.gemini/settings.json` |
| [OpenCode](https://opencode.ai/docs/mcp-servers/) | `~/.config/opencode/opencode.jsonc` 或已有的 `opencode.json`，使用 `mcp` 和命令数组 |
| [GitHub Copilot CLI](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-mcp-servers) | `~/.copilot/mcp-config.json` |
| [Kiro](https://kiro.dev/docs/mcp/configuration/) | `~/.kiro/settings/mcp.json` |
| [Kimi Code](https://moonshotai.github.io/kimi-cli/en/configuration/data-locations.html) | `~/.kimi/mcp.json` |
| [Qwen Code](https://qwenlm.github.io/qwen-code-docs/en/users/features/mcp/) | `~/.qwen/settings.json` |
| [CodeBuddy Code](https://www.codebuddy.ai/docs/cli/mcp) | `~/.codebuddy/.mcp.json`，兼容已有旧文件 |

客户端使用自定义目录、工作区配置或独立配置中心时，请使用 **复制路径** 和参数 `--mcp`，或 **复制 JSON**。常见格式如下，实际路径以设置页为准。不要用整段示例覆盖已有配置。

```json
{
  "mcpServers": {
    "trackcrate": {
      "command": "/Applications/TrackCrate.app/Contents/MacOS/TrackCrate",
      "args": ["--mcp"]
    }
  }
}
```

[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/subsystems/mcp.md) 和 [WorkBuddy](https://open.workbuddy.cn/docs/connector) 在客户端中手动添加本地服务。[Grok Bot](https://docs.grok.com/grok-bot/mcp) 的命令在云端执行，无法直接启动 Mac 上的 TrackCrate。

## 工具

| 名称 | 参数与行为 |
| --- | --- |
| `search_music` | 必填 `query`。可选 `site` 为 `youtube`、`bilibili` 或 `all`，`limit` 上限 20。返回候选链接和未响应的平台。 |
| `search_library` / `get_track` | 按可选的 `query` 查曲库。用 `track_id` 读详情、标签和所属歌单。 |
| `save_track` / `update_track` | 新增必填 `title`，可带 `artist`、`album`、音源 `url`。更新时提供 `track_id` 及要改的标题、歌手、专辑或 `note`。 |
| `remove_track` | 用 `track_id` 从曲库和歌单移除曲目。 |
| `download` | 提供 YouTube、B 站、抖音、TikTok 完整视频 `url` 或已有可下载音源的 `track_id`，二选一。返回 `job_id`。 |
| `download_status` / `cancel_download` | 按 `job_id` 查询或取消。查询时省略 ID 可看近期任务，`source` 为 `app`、`mcp` 或 `browser`。成功的任务返回 `track_ids`。 |
| `list_playlists` / `get_playlist` | 列出歌单。用 `playlist_id` 按顺序查看曲目。 |
| `create_playlist` / `rename_playlist` / `delete_playlist` | 创建时传 `name` 和可选的 `track_ids`。重命名传 `playlist_id` 和 `name`，删除只传 `playlist_id`。 |
| `add_to_playlist` / `remove_from_playlist` / `move_in_playlist` | 传 `playlist_id` 和 `track_ids`。排序时传 `before_id` 移到指定曲目前，省略则移到末尾。 |

ID 均为工具返回的 UUID。列表查询支持 `offset` 和 `limit`（默认 30，上限 100），返回 `items`、`total` 和可选的 `next_offset`。任务状态包括 `queued`、`running`、`cancelling`、`completed`、`partial`、`cancelled` 和 `failed`。任务失败时在 App 中查看具体错误。

## 离线验证

`make test-ui` 用临时用户配置、临时曲库和独立 stdio 子进程验证协议与权限。安装 FFmpeg 后还会用模拟平台和静音文件验证共享下载队列。运行 `TRACKCRATE_TEST_CODEX=1 make test-ui` 可额外用本机 Codex CLI 测试临时 `CODEX_HOME` 下的添加和移除流程。

`TRACKCRATE_TEST_MODAL=1 make test-ui` 还会短暂显示一次测试确认框，随后断开测试连接，验证窗口自动关闭且曲库没有被修改。
