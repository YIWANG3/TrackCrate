# TrackCrate

TrackCrate is a macOS 26+ menu bar app for finding a particular recording, downloading it and remembering where you heard it. The interface follows macOS in English or Simplified Chinese. Choose **Settings → General → Language** or **设置 → 通用 → 语言** to override it. Chrome follows its own UI language. This describes the development build. The [published version](https://github.com/YIWANG3/TrackCrate/releases/latest) may differ.

## Try the Mac build

On an Apple Silicon Mac with Xcode 26+, Python 3 and uv, run `make standalone` to build `.build/bundled/TrackCrate.app`. The first build fetches the pinned dependencies. This app includes a private Python runtime, yt-dlp, Deno, bilibili-cli, FFmpeg and ffprobe. It prefers these tools over system installations. Move the entire app together. Run `make verify-standalone` to check local transfers with silence, tool versions and code signing. The default signature is ad hoc. This target is separate from the universal build, which uses external tools.

For a smaller development build with Xcode 26 or later installed, run `make run` in this checkout. For a manual launch, open `.build/TrackCrate.app`. The waveform icon reopens the panel. Choose a floating window or a top-of-screen panel in **设置 → 通用**. **界面深浅** there makes the windows lighter or darker.

For the external-tool build, install FFmpeg and `ffprobe` for archiving. YouTube and TikTok use `yt-dlp`. Bilibili uses [bilibili-cli](https://github.com/jackwener/bilibili-cli/tree/0bb2470d44fb26b794d4e160411f36ea7c07d832) independently. A [local agent](#subscription-access) is optional. Download only media you have permission to save.

For Bilibili in the development app, install [uv](https://docs.astral.sh/uv/) and run `make setup-bili`. That creates an isolated Python 3.13 environment in `.build/bili-env`. An app copied outside this checkout needs a separate CLI installation. Install it with the command below and click **设置 → AI 与工具 → 重新检测**.

```sh
uv tool install --python 3.13 --with bilibili-api-python==17.1.4 --with aiohttp==3.14.3 'bilibili-cli @ https://github.com/jackwener/bilibili-cli/archive/0bb2470d44fb26b794d4e160411f36ea7c07d832.zip'
```

This revision includes the [ranged download fix](https://github.com/jackwener/bilibili-cli/pull/40) missing from the PyPI 0.6.2 build. To update an existing installation, use the same command, also available under **设置 → AI 与工具 → bili-cli → 复制安装命令**. The app locates the Python environment through the `bili` executable. It uses the package's search and download functions to keep thumbnails and select the highest available public audio quality. The stock `bili audio` speech preset caps ordinary audio at 64 kbps. A missing tool affects only its own platforms.

## Chrome 一键保存音轨

在 B 站、YouTube、抖音或 TikTok 的视频页，点工具栏里的 **TrackCrate**，或按 **⌥⇧M**。App 会把这条视频的完整音轨存进当前曲库，保留原编码和来源。请只保存自己创作或有权下载的内容。

1. 退出旧版，打开本次构建的 `.build/TrackCrate.app`。在 **设置 → 通用 → 浏览器扩展** 开启 **Google Chrome**，访达会选中 `TrackCrate for Chrome` 文件夹。
2. 在 Chrome 打开 `chrome://extensions`，开启 **开发者模式**。点 **加载已解压的扩展程序**，选择上一步的文件夹，也可以把文件夹拖入扩展页。
3. 从工具栏的扩展菜单固定 TrackCrate。若快捷键已被占用，可在 `chrome://extensions/shortcuts` 修改。

页面右上角显示下载状态。看到“已加入下载队列”或“正在下载音轨”就可以关掉标签页。App 中的 **队列** 可以查看或停止任务。重复点击会复用正在处理的单条任务，已下载的音轨会提示“音轨已在曲库中”。

支持 B 站单 P 的 BV 视频、YouTube 播放页和 Shorts、抖音和 TikTok 视频详情页。YouTube 歌单只保存当前一条。抖音和 TikTok 信息流会尝试从可见播放器所在的卡片识别视频，无法确定时请打开视频详情页。没有音轨、多分 P、需要登录或平台验证的内容无法直接保存。

扩展仅在点击或按快捷键时读取当前页，通过 Chrome Native Messaging 向本机 App 发送平台和视频 ID。不读取 Cookie、不录制标签页声音、不调用 Agent，也无需开启 MCP。首次连接会导出扩展到 `~/Library/Application Support/TrackCrate/TrackCrate for Chrome`，并在 Chrome 的 `NativeMessagingHosts` 目录注册当前 App。关闭开关可断开连接。移动或更新 App 后，在新位置重新开启开关，然后在 Chrome 扩展页重新加载。

## 搜索和下载

**一个输入框，一个按钮。** 输入歌名、描述，或粘贴链接、歌单，按 **Return** 提交，**⌘Return** 换行。搜索只列结果，点了才下载。

| 输入 | 按钮 | 接下来 |
| --- | --- | --- |
| 歌名，例如 `十年 陈奕迅` | 搜索 | 从 YouTube 和 B 站列出最多 12 个版本，支持网页搜索的 Agent 还能补充抖音的版本。TikTok 要登录才能搜，点结果下方的 **去 TikTok 搜** 在浏览器里找，再把视频链接贴回来下载。点封面在浮窗里试听，点行尾的圆圈下箭头下载该版本，点书签图标只记进曲库，不下载。 |
| 一段描述，例如 `想找适合雪山航拍的歌，要有女声` | 请 Codex 找歌 | Agent 推荐几首歌，和直接搜索一样列出封面、标题、来源和时长，每首单独试听、记下或下载。鼠标停在歌上可以看推荐理由。描述会直接发送，不再弹窗确认。 |
| 歌单、B 站链接或 BV 号 | 搜索 | 每首歌选好一个推荐版本。取消勾选不需要的曲目，点 **换版本** 调整，再点右下角的下载图标。B 站视频里只有一首歌，或读不出歌名时，视频本身也列出来，可以直接下载。 |
| B 站多分 P 视频 | 试听或下载 | 在搜索结果里点封面，分 P 直接展开在这一行下面，并从第一首开始试听。每首单独试听、记下或下载，可以连着点几首排队。**全部下载** 会下载还没有的分 P，并按顺序放进一个同名歌单。粘贴这种视频的链接时，按分 P 顺序列出，勾选部分或全部下载，带 ?p=N 的链接只预选第 N 首。超过单批上限时自动分批，取消后保留已完成的曲目。 |
| YouTube 歌单链接 | 读取歌单 | 列出歌单里的歌，最多 200 首，不用搜索。勾选后下载，会存进一个同名歌单。 |
| YouTube、抖音、TikTok 链接，包括 App 里分享出来的短链接和文字 | 下载图标 | 链接已经指明是哪一条，直接下载，不看 **来源** 里勾了哪些平台。 |

- **Agent 核对**　歌单会把整批歌放进同一次请求。标着“待确认”的歌，Agent 不确定版本。单首歌不核对，版本由你试听后挑选。没有 Agent 也能用，歌单会先选搜索结果的第一条。
- **更多条件 (⌘J)**　见下一节。收起后，按钮上会显示设了几个条件。
- **试听**　不用先下载，声音直接从那个平台播放，底部的播放条可以拖进度。开始前要等几秒。B 站几小时的长视频按小段取，播到哪里取到哪里。指向一条结果，点右边的箭头打开原视频。
- **下载进度**　歌曲行底色从左向右填充，右侧显示百分比。文件大小未知时显示转圈，传输结束后显示「处理中」。下载或排队时，窗口顶部会显示 **队列**。
- **下载完成**　点文件夹图标在访达中查看，右键可复制完整文件名。搜到的结果会留着。点 **收起结果** 或按 **Esc** 先收起来，点 **展开结果** 就能回来；关键词和条件没变时，点 **搜索** 也是直接展开，不会重新搜。改了关键词才会清掉。播放不受影响。
- **存进歌单**　歌单和多首结果下面可以选一个歌单。下载或只记下的歌会按原来的顺序放进去。
- **没下载成的歌**　原因写在那一行，勾选会保留，再点一次下载就是重试。
- **只记下 (⌘D)**　把链接或勾选的歌记进曲库，标为“未下载”，来源和时间点一起保存。
- **超过单批上限的歌单**　先勾选要找的歌，再搜索。上限在 **设置 → 通用** 里改。
- **B 站视频**　“…”菜单里可以识别画面上的歌名，或直接下载视频的原音轨。

## 曲库

点浮窗右上角的唱片盒图标进入 **我的曲库**。点左上方的曲库名，可以切换、新建或打开曲库。设置在屏幕顶部的 **TrackCrate → 设置…**，快捷键 **⌘,**。

| 想做什么 | 怎么操作 |
| --- | --- |
| 找曲库里的歌 | 按 **⌘F**，输入歌名、歌手、专辑、年份、标签、来源或备注。常见标签中英文都能搜到，例如 `jazz` 和 `爵士`。 |
| 播放或暂停 | 点封面或双击歌曲。点播放条右侧的 **… → 停止播放** 可收起播放条。 |
| 下载记下的歌 | 点行尾下载图标。有音源链接时直接下载，否则先搜索。 |
| 找类似的歌 | 右键点 **找类似的歌…**。 |
| 改歌名和备注，关联文件 | 右键点 **编辑信息…**，或按 **⌘I** 查看歌曲信息。 |
| 换一个版本 | 右键点 **更换版本**，回到浮窗选一个。点 **取消** 结束换版本。歌名、备注、来源和旧文件都会保留。 |
| 移除一首歌 | 在整理窗口移除。音频文件会留在文件夹里，不会再自动加回曲库。 |

### 曲库窗口

左侧栏可以查看未下载的歌、管理歌单。拖动侧栏或歌曲信息的边缘可以调整宽度，双击恢复。点左下角 **找歌** 回到浮窗。

- **播放**　点封面或双击一首歌。列表上方的 **播放** 从这个列表连着播，旁边的菜单选播放顺序。指向歌曲，点行尾的 **…** 或右键查看歌曲操作。
- **排序**　点列表上方的排序菜单（↑↓），选择歌名、艺人、专辑或时长，可勾选 **倒序**。选 **默认顺序** 恢复原来的顺序。
- **歌单**　点 **新建歌单** 或 **＋**。把歌拖到歌单上，或右键选 **加入歌单**。一首歌可以在多个歌单里，没下载的也可以。在歌单的默认顺序下清空筛选，拖动歌曲可以调整顺序，按 **Delete** 移出歌单，歌仍在曲库里。
- **歌曲信息 (⌘I)**　显示标签、版本、来源、文件和备注。备注直接在那里写，会自动保存。
- **播放顺序**　在列表上方或播放条左侧选 **顺序播放**、**随机播放** 或 **单曲循环**，两处是同一个设置，下次打开时保留。正在播放时切换不会打断当前这首。顺序播放到列表末尾停下。随机播放每轮把每首歌放一遍，然后换个顺序继续。
- **列表信息**　窗口够宽时，歌名旁边显示标签、来源、文件、加入日期和时长。点表头按那一列排序，再点一次倒序，第三次恢复。窗口较窄时，艺人和标签显示在歌名下面。
- **艺人**　视频网站通常只给标题和频道名。选好 Agent 后，没有艺人的歌会根据标题和频道自动补上，没有把握的留空。你写过的艺人不会被改掉，在 **编辑信息…** 里可以更正。
- **标签**　选好 Agent 后，新歌和还没有标签的歌会自动得到曲风、情绪、场景、人声和语言等标签。点一个标签就筛选出同类的歌，**+** 手动添加，右键移除。自己加的标签不会被 Agent 改掉。右键歌曲可以重新识别，也可以选中多首一起识别。在 **设置 → AI 与工具** 关闭自动识别。

### 文件放在哪里

一个曲库是一个 `.tccatalog` 文件，记录歌曲信息。音频放在它的音乐文件夹里。第一次使用时，曲库建在 `~/Desktop/Music/我的曲库.tccatalog`，音乐文件夹是 `~/Desktop/Music/BGM`，里面已有的歌会自动加进来。新建曲库时，音乐文件夹建在曲库旁边，名字相同。可以在 **设置 → 通用** 里换成别的文件夹。

- 打开曲库窗口时会检查音乐文件夹。放进去的歌会加进曲库，改名或移动过的歌保留原来的备注。
- 下载时把歌名和艺人写进音频文件，和曲库里显示的一致，别的播放器和 AfterFrame 也能看到。之后在曲库里改名不会改动文件，以前下载的文件也不会补写。
- 每首下载的歌旁边有一个 `track.json`，保存来源平台、ID、链接、频道、编码、时长，以及它在哪个歌单的第几分钟出现过。
- 曲库用 SQLite 存储，表结构与 AfterFrame 的图库一致，供 AfterFrame 直接读取。在 AfterFrame 0.5.31 之后的版本里点 **文件 → 从其他图库导入与同步…**，选 TrackCrate，就能导入歌曲、标签和歌单。详见[格式说明](docs/tccatalog-format.zh-CN.md)。

## 更多条件

找歌只有浮窗这一个入口。点 **更多条件**，输入框下面会展开这些选项：

| 条件 | 作用 |
| --- | --- |
| 找法 | **直接搜索** 用原话去搜。**请 Codex 找** 会读懂描述，再列出歌曲。不选时按输入自动决定：简单的歌名直接搜，成句的描述或一行多首歌请 Agent。主按钮会写明这次用哪一种。 |
| 来源 | YouTube、B 站和抖音，默认全选，会记住你的选择。YouTube 和 B 站直接搜。搜单曲时，支持网页搜索的 Agent 会自动接收搜索词去找抖音视频，使用订阅额度，首次搜索和切换 Agent 后都不再弹窗。取消勾选抖音即可停用网页搜歌。贴链接时不用选。 |
| 版本 | 原版、现场、伴奏或翻唱。会加进搜索词，标题标明是这个版本的排在前面，其他版本排在后面，不会删掉。 |
| 10 分钟内 | 去掉合集、串烧和循环播放的长视频。 |
| 参考 | 点 **相似歌曲…** 从曲库选最多三首参考曲。点 **添加图片** 传一张专辑封面、播放器截图、歌单截图或视频画面，找歌时 Agent 会看图，和输入框里的文字一起判断，两者说的不是一首歌时以文字为准。图片会发给所选的 Agent，发送前缩到长边 2000 像素以内，不带文件名和拍摄地点。只有人像的封面，Agent 会反问，在输入框补上歌手和专辑名就行，例如 `周杰伦 JAY`。输入框里已经搜过的文字会清掉，还没搜的会保留。点缩略图可以移除图片。 |
| 时间点 | 输入视频链接后出现。填上听到歌的时间，例如 `03:42`，只找那一刻的歌。先读视频的简介、章节和评论，里面写了歌名就不用 Agent。点 **只记下** 时，时间点会一起保存。 |

- 画面文字、评论或歌单直接粘贴到主输入框。按描述找歌时，Agent 只负责报歌名，版本来自勾选的平台。搜到的标题里没有这首歌名时，鼠标停在歌上会提示先试听。
- Agent 找到的抖音链接会先到原平台核对。结果下方显示找到的版本数、搜索限制或链接校验情况。点带箭头的文字可以在浏览器里继续搜，也可以点 **重试**。
- YouTube 和 B 站独立搜索，先有结果就可以试听。歌单里的相同查询共用一次搜索，每个时间点仍然保留。成功的结果在内存中复用两分钟。
- 遇到限流、验证或网络超时，只暂停受影响的平台。其他平台照常工作。B 站的搜索、试听、下载和画面识别都使用 bilibili-cli，不自动切换到 yt-dlp。
- 归档保留音频原编码。每首完成后立即更新曲库里的这首歌，远程封面在后台保存。用曲库刷新功能同步其他应用增删的文件。
- 时间点附近没有明确歌名时，会查找公开字幕，截取前后 30 秒内的口播供 Agent 判断。字幕只作线索，无法用声音识别歌曲。

### Subscription access

Choose an agent in the panel or **设置 → AI 与工具**. On launch and **重新检测**, TrackCrate looks for known commands and applications without launching them. A new installation starts with no agent selected. You can also choose **不使用 Agent**. The examples above use Codex.

**检查登录** checks the selected client without sending a model prompt. Codex and Claude Code support text, images and web searches. Antigravity CLI looks at images too, the others do when they say so. DeepSeek Harness, OpenCode, Antigravity CLI, GitHub Copilot CLI, Gemini CLI and Kiro CLI support text requests when the installed version can verify the account route. See the [client requirements and integration notes](docs/agents.zh-CN.md).

TrackCrate checks again for each request. It has no API key field and never retries through a different account, client or paid API. Usage limits and any enabled extra credits are managed by the provider. The client may retain session history. Web searches run automatically for selected sources, including on first use and after switching to another supported agent.

Choose **手动交接** for WorkBuddy, Grok Bot or other clients without a verifiable account route. Copy the prepared question, send it in the client of your choice and paste the JSON response back. TrackCrate sends nothing automatically in this mode.

## 本机 MCP 服务

在 **设置 → MCP** 选一个已检测的客户端，点 **配置并开启**，然后在客户端重新加载 MCP 服务。也可以复制命令路径或 JSON 手动接入。[接入说明与工具清单](docs/mcp.zh-CN.md) 包含各客户端配置位置和调用示例。

客户端可搜索歌曲、管理当前曲库与歌单，或把有权保存的音源加入 App 的下载队列。服务默认关闭。启用后，客户端能读取曲目资料和备注。下载与修改默认在 Mac 上逐次确认，可以切换为只读。工具调用不会再启动一个 Agent。

## Storage and privacy

- Catalogs and music stay on this Mac, in the places described above. Removing a song from a catalog leaves its file intact.
- Searching sends the song name to YouTube through `yt-dlp` and to Bilibili through `bilibili-cli`, as an anonymous visitor. Bilibili runs with an isolated temporary home directory. The two-minute cache keeps search results and public video details in memory. It excludes stream addresses and subtitle text. For Douyin the selected agent searches the web for the song name. TikTok is not searched, the panel only links to its search page. Untick a site under **来源** to leave it out. Listening to a version streams it from its site, and pictures come from there too. Pictures of songs from Bilibili, Douyin and TikTok are saved as `cover.jpg` beside the song.
- For Douyin, preview and download use the same muted, temporary public player. When no supported media URL appears, TrackCrate checks public metadata with yt-dlp if installed. Login-required content can still be unavailable. No sign-in or browser data is used for any site. Filling in **时间点** for a video link reads its public text from Bilibili or YouTube. When other clues are insufficient, a short excerpt of nearby public captions may be included in the agent request.
- For a single song, the selected web-capable agent automatically receives the search phrase and looks for videos on Douyin. This uses your subscription quota. Untick 抖音 under **更多条件 → 来源** to turn off web search.
- Songs without tags or an artist are sent to the selected agent in the background, up to 40 in one request and 200 each time the app runs. The request holds their titles, artists, albums, the genres in their files, the channel that posted the video when no artist is known, and the names of tags in use. Notes, links and audio stay here. This uses your subscription quota. Turn it off with **自动识别艺人和标签** in the settings.
- Other agent tasks start without a confirmation too: a description, clues for a song, or a playlist to check. They send your text, the image you added, the names of reference songs you picked, and public text or search results about the videos in question. The main button names the agent before you press it, and **找法 → 直接搜索** keeps a description away from it. The image goes out as a smaller copy without its name or the place it was taken. Audio, notes and links from the catalog are never part of it. A playlist is searched first, then checked as a whole in one request. Input that needs an agent to read, such as prose or a link with a description, uses that request for interpretation, so its versions are not checked. Media operations contact the relevant media providers.

## Development

- `make icons` rebuilds the [light and dark icon sheet](docs/icons.zh-CN.md). The action icons are the system's [SF Symbols](https://developer.apple.com/sf-symbols/), except for playing in order, which the app draws.
- `make test-interface` checks the icon resources, live language changes, plural forms and title preservation.

- `make test` runs offline catalog, agent discovery, subscription, ACP, matching, parser and download tests. `make -j4 test test-ui` runs the Swift suites in parallel. Media validation uses a silent fixture. The subscription tests use synthetic responses.
- `make test-bili` runs offline checks with the actual Python package after `make setup-bili`. It tests quality selection, search fields, metadata reuse, selection by part and CID, rejection of ambiguous uploads and local transfer.
- `make test-catalog-live` runs an opt-in [20-query ranking benchmark](docs/catalog-benchmark.zh-CN.md) against US catalog metadata. This makes no agent requests.
- `make test-ui` checks local MCP discovery, configuration, a separate stdio process, permissions, the shared queue, window controls, Return and Command-Return, window sizing, search results, batches, reopening, the catalog window and notch transitions. With FFmpeg installed it runs searches and downloads against fake command line tools and plays silent files with a muted player.
- `make extension` assembles the unpacked extension in `.build/TrackCrate-Chrome`. The Mac build also bundles it. `make test-browser` uses Node.js 22.7+ and Swift to check the extension, native messaging, and audio-only archiving with fake sites and local FFmpeg. On runners that prohibit binding a Unix socket, `TRACKCRATE_TEST_SOCKETPAIR=1 make test-browser` checks the same messages over a socket pair without testing the named listener.
- GitHub runs `make test`, `make test-browser` and `make test-ui` for every pull request and every push to `main`, and builds the app with Xcode 26.1.
- `make build` compiles and ad hoc signs `.build/TrackCrate.app`. Its version includes the version from `Resources/Info.plist` and the commit it was built from, such as `1.1.0-0dc3c5d`. `-dirty` means that there were uncommitted changes.
- `make release` builds an optimized universal app in `.build/release/`. It uses ad hoc signing by default. Set `SIGN_IDENTITY` to a Developer ID Application identity for distribution signing. Notarization is a separate step.

See the [Mac plan and verification notes](docs/mac-product-plan.zh-CN.md) for the intended workflows and remaining evaluation.
