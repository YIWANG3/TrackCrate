# 在 TrackCrate 里使用本机 Agent

从主面板底部的 **选择 Agent** 或 **设置 → AI 与工具** 选择一个客户端。首次使用默认关闭。启动时会查找已安装的应用、命令及别名，装好新客户端后点 **重新检测**。检测只查本地路径，不会安装软件、启动 Agent 或读取账号令牌。

点 **检查登录** 可以检查当前客户端。有些客户端需要联网确认账号、获取模型清单或创建空会话。检查时不会发出模型提问。发送搜歌资料前还会再检查一次。如果选择的命令消失、登录方式不明、额度不足或调用失败，TrackCrate 会停下，不会切到另一家服务或付费 API。

## 自动调用条件

| 客户端 | 账号检查和调用条件 | 功能 |
| --- | --- | --- |
| Codex | 用 ChatGPT 登录，命令行确认登录，执行时固定 ChatGPT 通道 | 文字、图片、网页搜索 |
| Claude Code | Claude 官方订阅登录，拒绝 API Key、第三方云和代理登录 | 文字、图片、网页搜索 |
| DeepSeek Harness（`dsh`） | [ACP 模式](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/bundle/acp-app/README.md) 必须列出 [DeepSeek 账号模型](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/llm/llm-deepseek-account/README.md)。只在本次会话选择 `deepseek-account`，并核对回执 | 文字 |
| OpenCode | [登录列表](https://opencode.ai/docs/cli/commands/) 需返回唯一的 ChatGPT 或 GitHub Copilot OAuth 连接。通过[策略](https://opencode.ai/docs/policies/)限制提供商，核对会话选中的模型。旧版、混合凭据或无法区分凭据类型时停用 | 文字 |
| Antigravity CLI（`agy`） | [官方 CLI](https://antigravity.google/docs/cli/reference/) 能报告账号额度并有余量。拒绝 Cloud 项目和自定义 API 模型，本次会话关闭额外积分 | 文字、图片 |
| GitHub Copilot CLI | 通过 [SDK 的登录状态接口](https://github.com/github/copilot-sdk/blob/main/nodejs/src/client.ts) 确认用户或账号登录，拒绝自备提供商配置，再启动 [ACP](https://docs.github.com/en/copilot/reference/copilot-cli-reference/acp-server) | 文字 |
| Gemini CLI | 本机设置已选择 [Google 登录](https://geminicli.com/docs/get-started/authentication/)，无系统覆盖、相关环境文件或替代认证设置。会话使用[拒绝工具的策略](https://geminicli.com/docs/reference/policy-engine/) | 文字 |
| Kiro CLI | `whoami` 能报告个人或组织登录，使用支持[非信任工作区](https://kiro.dev/docs/cli/acp/)的 V3 客户端 | 文字 |

**手动交接** 适用于 WorkBuddy、CodeBuddy、Grok Bot、Grok Build、Cursor 等，也可选择 **其他 Agent**。点 **复制提问** 后，在你选择的客户端里确认账号和费用，自行发送并粘贴 JSON 回复。这个模式不会自动读取剪贴板、操控其他应用或替你发送。客户端在列表里只说明找到了文件，有些桌面应用不附带对应的 CLI。

**费用和隐私**　TrackCrate 不保存账号令牌，也不提供模型 API Key 入口。客户端自行管理登录、历史记录、网络请求和账号额度。订阅本身可能允许超额计费，必要时在对应账号中关闭。

搜索单曲时，支持网页搜索的客户端会自动收到搜索词，去找抖音视频，使用订阅额度。首次使用和切换客户端后都无需确认。在 **更多条件 → 来源** 取消勾选抖音即可关闭网页搜歌。只支持文字的客户端不能搜索抖音，仍可直接粘贴链接。TikTok 不经过 Agent，只提供去网页搜索的链接。描述找歌、按线索找歌和核对歌单也会直接发送，不再弹窗，每次提交最多调用一次。不想用 Agent 时，在 **找法** 里选 **直接搜索**。

**图片**　在 **更多条件** 里添加图片后，每次找歌都会把它发给所选的客户端。发送的是缩到长边 2000 像素以内的 JPEG 副本，不带文件名和拍摄地点，本机的临时文件在请求结束后删除。Codex 用 `--image` 接收，Claude Code 用 `stream-json` 消息接收，其他客户端按 ACP 声明的 `promptCapabilities.image` 判断，没有声明就停下并提示换一个 Agent，不会发出提问。手动交接时点 **复制图片** 自己贴过去。Claude Code 和 Antigravity CLI 已用真实请求验证，Codex 只核对过官方源码里的参数。

## 实现与验证

- [客户端清单](../Sources/TrackCrate/Agents.swift) 统一维护命令、别名和应用名，参考 [Orca 的命令发现逻辑](https://github.com/stablyai/orca/blob/c9ad22ad544335a6e18ff2b71163c0b0b595ffd3/src/shared/agent-launch/catalog/tui-agent-detection-commands.ts)。新增项默认只能手动交接。
- [订阅策略](../Sources/TrackCrate/Subscription.swift) 将登录检查和模型请求分开，参考 [Lody 的认证流程](https://github.com/LodyAI/Lody/blob/ade1561a340fb523bff2d77e542012dc0432755c/apps/cli/src/agent/acp-authentication.ts)。列出可选登录方式不能证明当前使用了订阅。TrackCrate 不会替用户发起登录。
- [会话处理](../Sources/TrackCrate/AgentSession.swift) 参考 [T3 Code 的文本生成逻辑](https://github.com/pingdotgg/t3code/blob/add5baf00a41474f31ef42a864c888211a6eb225/packages/provider-acp-registry/src/server/textGeneration.ts)。每次请求使用独立临时目录和新会话，拒绝 ACP 权限请求，不提供文件、终端或 MCP 服务。只组合当前会话的回复文本，忽略思考内容和其他会话。客户端内置工具、插件和历史记录仍受客户端自身设置影响。
- `make test-finder` 通过[模拟进程](../Tests/AgentTests.swift)验证断链、错误登录、模型选择、授权拒绝、超时、中断和取消。新增自动适配时要提供可核实的账号通道、明确的能力范围和拒绝错误通道的测试。
