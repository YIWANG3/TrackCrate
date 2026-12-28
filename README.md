# TrackCrate

TrackCrate is a macOS 26+ menu bar app for finding a particular recording, downloading it and remembering where you heard it. The interface is in Simplified Chinese. This describes the development build. The [published version](https://github.com/YIWANG3/TrackCrate/releases/latest) may differ.

## Try the Mac build

With Xcode 26 or later installed, run `make run` in this checkout. For a manual launch, open `.build/TrackCrate.app`. The waveform icon reopens the panel. Choose a floating window or a top-of-screen panel in **设置 → 通用**. **界面深浅** there makes the windows lighter or darker.

Install FFmpeg and `ffprobe` for archiving. YouTube and TikTok use `yt-dlp`. Bilibili uses [bilibili-cli](https://github.com/jackwener/bilibili-cli/tree/0bb2470d44fb26b794d4e160411f36ea7c07d832) independently. A [local agent](#subscription-access) is optional. Download only media you have permission to save.

For Bilibili in the development app, install [uv](https://docs.astral.sh/uv/) and run `make setup-bili`. That creates an isolated Python 3.13 environment in `.build/bili-env`. An app copied outside this checkout needs a separate CLI installation. Install it with the command below and click **设置 → AI 与工具 → 重新检测**.

```sh
uv tool install --python 3.13 --with bilibili-api-python==17.1.4 --with aiohttp==3.14.3 'bilibili-cli @ https://github.com/jackwener/bilibili-cli/archive/0bb2470d44fb26b794d4e160411f36ea7c07d832.zip'
```

This revision includes the [ranged download fix](https://github.com/jackwener/bilibili-cli/pull/40) missing from the PyPI 0.6.2 build. To update an existing installation, use the same command, also available under **设置 → AI 与工具 → bili-cli → 复制安装命令**. The app locates the Python environment through the `bili` executable. It uses the package's search and download functions to keep thumbnails and select the highest available public audio quality. The stock `bili audio` speech preset caps ordinary audio at 64 kbps. A missing tool affects only its own platforms.

## 搜索和下载

**一个输入框，一个按钮。** 输入歌名、描述，或粘贴链接、歌单，按 **⌘Return**。搜索只列结果，点了才下载。

| 输入 | 按钮 | 接下来 |
| --- | --- | --- |
| 歌名，例如 `十年 陈奕迅` | 搜索 | 从 YouTube 和 B 站列出最多 12 个版本，有网页搜索权限的 Agent 还能补充抖音和 TikTok 的版本。点 **试听** 先在浮窗里听，点 **下载** 就下载那一条，点 **＋** 只记进曲库，不下载。 |
| 一段描述，例如 `想找适合雪山航拍的歌，要有女声` | 请 Codex 找歌 | Agent 列出几首歌和推荐理由。试听后勾选要下载的。发送前会让你确认。 |
| 歌单、B 站链接或 BV 号 | 搜索 | 每首歌选好一个推荐版本。看过后点 **下载 n 首**，不想要的取消勾选，不对的点 **换版本**。B 站视频里只有一首歌，或读不出歌名时，视频本身也列出来，可以直接下载。 |
| YouTube 歌单链接 | 读取歌单 | 列出歌单里的歌，最多 200 首，不用搜索。勾选后下载，会存进一个同名歌单。 |
| YouTube、抖音、TikTok 链接，包括 App 里分享出来的短链接和文字 | 下载 | 链接已经指明是哪一条，直接下载，不看 **来源** 里勾了哪些平台。 |

- **Agent 核对**　歌单会把整批歌放进同一次请求。标着“待确认”的歌，Agent 不确定版本。单首歌默认不调用 Agent，需要时点 **请 Codex 推荐**。没有 Agent 也能用，歌单会先选搜索结果的第一条。
- **更多条件 (⌘J)**　见下一节。收起后，按钮上会显示设了几个条件。
- **试听**　不用先下载，声音直接从那个平台播放，底部的播放条可以拖进度。开始前要等几秒。右边的箭头打开原视频。
- **存进歌单**　歌单和多首结果下面可以选一个歌单。下载或只记下的歌会按原来的顺序放进去。
- **没下载成的歌**　原因写在那一行，勾选会保留，再点一次下载就是重试。
- **只记下 (⌘D)**　把链接或勾选的歌记进曲库，标为“未下载”，来源和时间点一起保存。
- **超过单批上限的歌单**　先勾选要找的歌，再搜索。上限在 **设置 → 通用** 里改。
- **B 站视频**　“…”菜单里可以识别画面上的歌名，或直接下载视频的原音轨。

## 曲库

曲库里既有下载好的歌，也有只记下的歌。右上角显示当前曲库的名字，点它可以切换、新建或打开曲库。点旁边的 **歌曲 (⌘L)**，浮窗向下展开歌曲列表，再点一次或按 **Esc** 收起。

| 想做什么 | 怎么操作 |
| --- | --- |
| 找曲库里的歌 | 展开列表后，在同一个输入框输入歌名、歌手、专辑、年份、风格或备注。空格分隔的关键词要全部命中，兼容简繁体。没有完全匹配时列出最接近的几首。 |
| 按来源回查 | 输入视频链接、BV 号、歌单里的时间点或视频标题。 |
| 播放或暂停 | 点三角形或歌名，后面的歌会接着放。底部播放条、键盘上的播放键和菜单栏图标都能暂停。切换曲库会停止播放。 |
| 下载记下的歌 | 点那一行的 **下载**。有版本的链接就直接下载，没有就先搜索。 |
| 找类似的歌 | 指向一首歌，点 ✦。 |
| 改歌名和备注，关联文件 | 点曲库名 → **整理曲库…**。 |
| 换一个版本 | 在整理窗口右键一首歌，点 **更换版本**，回到浮窗选一个。浮窗会显示“给「歌名」换版本”，这时改关键词或条件再搜，选中的仍存进这首歌，点 × 取消。歌名、备注和来源不变，旧文件会保留。 |
| 移除一首歌 | 在整理窗口移除。音频文件会留在文件夹里，不会再自动加回曲库。 |

### 曲库窗口

点曲库名 → **整理曲库…**。左边是全部歌曲、未下载的歌和歌单，中间是歌曲，底部是播放条。这个窗口只管理曲库，找新歌在浮窗里。

- **播放**　点封面或双击一首歌。歌单页有 **播放** 和 **随机播放**。
- **排序**　点列名按歌名、艺人、专辑或时长排，点第三次恢复原来的顺序。
- **歌单**　点 **＋** 新建。把歌拖到歌单上，或右键选 **加入歌单**。一首歌可以在多个歌单里，没下载的也可以。在歌单里拖动可以调整顺序，按 **Delete** 移出歌单，歌仍在曲库里。
- **歌曲信息 (⌘I)**　显示版本、来源、文件和备注。备注直接在那里写，会自动保存。

### 文件放在哪里

一个曲库是一个 `.tccatalog` 文件，记录歌曲信息。音频放在它的音乐文件夹里。第一次使用时，曲库建在 `~/Desktop/Music/我的曲库.tccatalog`，音乐文件夹是 `~/Desktop/Music/BGM`，里面已有的歌会自动加进来。新建曲库时，音乐文件夹建在曲库旁边，名字相同。可以在 **设置 → 通用** 里换成别的文件夹。

- 每次展开列表都会检查文件夹。放进去的歌会加进曲库，改名或移动过的歌保留原来的备注。
- 下载时把歌名和艺人写进音频文件，和曲库里显示的一致，别的播放器和 AfterFrame 也能看到。之后在曲库里改名不会改动文件，以前下载的文件也不会补写。
- 每首下载的歌旁边有一个 `track.json`，保存来源平台、ID、链接、频道、编码、时长，以及它在哪个歌单的第几分钟出现过。
- 曲库用 SQLite 存储，表结构与 AfterFrame 的图库一致，供 AfterFrame 直接读取。在 AfterFrame 0.5.31 之后的版本里点 **文件 → 从其他图库导入与同步…**，选 TrackCrate，就能导入歌曲、标签和歌单。详见[格式说明](docs/tccatalog-format.zh-CN.md)。

## 更多条件

找歌只有浮窗这一个入口。点 **更多条件**，输入框下面会展开这些选项：

| 条件 | 作用 |
| --- | --- |
| 找法 | **直接搜索** 用原话去搜。**请 Codex 找** 会读懂描述，再列出歌曲。不选时按输入自动决定：简单的歌名直接搜，成句的描述或一行多首歌请 Agent。主按钮会写明这次用哪一种。 |
| 来源 | YouTube、B 站、抖音和 TikTok，默认全选，会记住你的选择。YouTube 和 B 站直接搜。抖音和 TikTok 不让外人搜，由 Codex 或 Claude Code 上网找，要十几秒，用你的订阅额度，只在搜一首歌时用。贴链接时不用选。 |
| 版本 | 原版、现场、伴奏或翻唱。会加进搜索词，标题标明是这个版本的排在前面，其他版本排在后面，不会删掉。 |
| 10 分钟内 | 去掉合集、串烧和循环播放的长视频。 |
| 像这首 | 从曲库选最多三首参考曲，请 Agent 推荐类似的歌。只发送歌手和歌名。 |
| 时间点 | 输入视频链接后出现。填上听到歌的时间，例如 `03:42`，只找那一刻的歌。先读视频的简介、章节和评论，里面写了歌名就不用 Agent。点 **只记下** 时，时间点会一起保存。 |
| 线索 | 粘贴画面文字、评论或歌单，也可以从截图识别文字。识别在本机完成，图片不会发送。 |

- 按描述找歌时，Agent 只负责报歌名，版本来自勾选的平台。搜到的标题里没有这首歌名时，会标上“待确认”，请先试听。
- Agent 上网找到的抖音和 TikTok 链接，会逐条到原平台核对，打不开的不列出来。它每次找到的可能不一样。
- YouTube 和 B 站独立搜索，先有结果就可以试听。歌单里的相同查询共用一次搜索，每个时间点仍然保留。成功的结果在内存中复用两分钟。
- 遇到限流、验证或网络超时，只暂停受影响的平台。其他平台照常工作。B 站的搜索、试听、下载和画面识别都使用 bilibili-cli，不自动切换到 yt-dlp。
- 归档保留音频原编码。每首完成后立即更新曲库里的这首歌，远程封面在后台保存。用曲库刷新功能同步其他应用增删的文件。
- 时间点附近没有明确歌名时，会查找公开字幕，截取前后 30 秒内的口播供 Agent 判断。字幕只作线索，无法用声音识别歌曲。

### Subscription access

Choose an agent in the panel or **设置 → AI 与工具**. On launch and **重新检测**, TrackCrate looks for known commands and applications without launching them. A new installation starts with no agent selected. You can also choose **不使用 Agent**. The examples above use Codex.

**检查登录** checks the selected client without sending a model prompt. Codex and Claude Code support both text and web searches. DeepSeek Harness, OpenCode, Antigravity CLI, GitHub Copilot CLI, Gemini CLI and Kiro CLI support text requests when the installed version can verify the account route. See the [client requirements and integration notes](docs/agents.zh-CN.md).

TrackCrate checks again for each request. It has no API key field and never retries through a different account, client or paid API. Usage limits and any enabled extra credits are managed by the provider. The client may retain session history. Switching agents resets permission to search the web.

Choose **手动交接** for WorkBuddy, Grok Bot or other clients without a verifiable account route. Copy the prepared question, send it in the client of your choice and paste the JSON response back. TrackCrate sends nothing automatically in this mode.

## 本机 MCP 服务

在 **设置 → MCP** 选一个已检测的客户端，点 **配置并开启**，然后在客户端重新加载 MCP 服务。也可以复制命令路径或 JSON 手动接入。[接入说明与工具清单](docs/mcp.zh-CN.md) 包含各客户端配置位置和调用示例。

客户端可搜索歌曲、管理当前曲库与歌单，或把有权保存的音源加入 App 的下载队列。服务默认关闭。启用后，客户端能读取曲目资料和备注。下载与修改默认在 Mac 上逐次确认，可以切换为只读。工具调用不会再启动一个 Agent。

## Storage and privacy

- Catalogs and music stay on this Mac, in the places described above. Removing a song from a catalog leaves its file intact.
- Searching sends the song name to YouTube through `yt-dlp` and to Bilibili through `bilibili-cli`, as an anonymous visitor. Bilibili runs with an isolated temporary home directory. The two-minute cache keeps search results and public video details in memory. It excludes stream addresses and subtitle text. For Douyin and TikTok the selected agent searches the web for the song name. Untick a site under **来源** to leave it out. Listening to a version streams it from its site, and pictures come from there too. Pictures of songs from Bilibili, Douyin and TikTok are saved as `cover.jpg` beside the song.
- Douyin only says where a video is inside its own player. The player it offers to other sites is opened out of sight, muted, without your cookies, and can't open other apps. No sign-in or browser data is used for any site. Filling in **时间点** for a video link reads its public text from Bilibili or YouTube. When other clues are insufficient, a short excerpt of nearby public captions may be included in the agent request shown for review.
- The panel shows the text going to the selected agent and asks before each request. Screenshots, audio, notes and links from the catalog are never part of it. It makes at most one per search, and a second one when it also looks for a single song on Douyin and TikTok. That one can be allowed for good, which **设置 → AI 与工具** takes back. A playlist is searched first, then checked as a whole in that request. Input that needs an agent to read, such as prose or a link with a description, uses the request for that step, so its versions are not checked. Media operations contact the relevant media providers.

## Development

- `make test` runs offline catalog, agent discovery, subscription, ACP, matching, parser and download tests. `make -j4 test test-ui` runs the Swift suites in parallel. Media validation uses a silent fixture. The subscription tests use synthetic responses.
- `make test-bili` runs offline checks with the actual Python package after `make setup-bili`. It tests quality selection, search fields, metadata reuse, multipart rejection and local transfer.
- `make test-catalog-live` runs an opt-in [20-query ranking benchmark](docs/catalog-benchmark.zh-CN.md) against US catalog metadata. This makes no agent requests.
- `make test-ui` checks local MCP discovery, configuration, a separate stdio process, permissions, the shared queue, window sizing, the song list, search results, batches, reopening, the catalog window and notch transitions. With FFmpeg installed it runs searches and downloads against fake command line tools and plays silent files with a muted player.
- GitHub runs `make test` and `make test-ui` for every pull request and every push to `main`, and builds the app with Xcode 26.1.
- `make build` compiles and ad hoc signs `.build/TrackCrate.app`. Its version includes the version from `Resources/Info.plist` and the commit it was built from, such as `1.1.0-0dc3c5d`. `-dirty` means that there were uncommitted changes.
- `make release` builds an optimized universal app in `.build/release/`. It uses ad hoc signing by default. Set `SIGN_IDENTITY` to a Developer ID Application identity for distribution signing. Notarization is a separate step.

See the [Mac plan and verification notes](docs/mac-product-plan.zh-CN.md) for the intended workflows and remaining evaluation.
