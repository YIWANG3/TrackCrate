# TrackCrate

TrackCrate is a macOS 26+ menu bar app for finding a particular recording, downloading it and remembering where you heard it. The interface is in Simplified Chinese. This describes the development build. The [published version](https://github.com/YIWANG3/TrackCrate/releases/latest) may differ.

## Try the Mac build

With Xcode 26 or later installed, run `make run` in this checkout. For a manual launch, open `.build/TrackCrate.app`. The waveform icon reopens the panel. Choose a floating window or a top-of-screen panel in **设置 → 通用**. **界面深浅** there makes the windows lighter or darker.

Searching and downloading need `yt-dlp`, FFmpeg and `ffprobe`. Playing Ogg Opus files needs `ffplay`, which Homebrew's FFmpeg includes. Codex or Claude Code is optional. Download only media you have permission to save.

## 搜索和下载

**一个输入框，一个按钮。** 输入歌名、描述，或粘贴链接、歌单，按 **⌘Return**。搜索只列结果，点了才下载。

| 输入 | 按钮 | 接下来 |
| --- | --- | --- |
| 歌名，例如 `十年 陈奕迅` | 搜索 | 列出 YouTube 上最多 8 个版本。点某条的 **下载** 就下载那一条，点 **＋** 只记进曲库，不下载。 |
| 一段描述 | 搜索 | 先由 Agent 整理出歌名，再列出版本。发送前会让你确认。 |
| 歌单、B 站链接或 BV 号 | 搜索 | 每首歌选好一个推荐版本。看过后点 **下载 n 首**，不想要的取消勾选，不对的点 **换版本**。 |
| YouTube 链接 | 下载 | 链接已经指明是哪一条，直接下载。 |

- **Agent 核对**　歌单会把整批歌放进同一次请求。标着“待确认”的歌，Agent 不确定版本。单首歌默认不调用 Agent，需要时点 **请 Codex 推荐**。没有 Agent 也能用，歌单会先选搜索结果的第一条。
- **没下载成的歌**　原因写在那一行，勾选会保留，再点一次下载就是重试。
- **只记下 (⌘D)**　把链接或勾选的歌记进曲库，标为“未下载”，来源和时间点一起保存。
- **超过单批上限的歌单**　先勾选要找的歌，再搜索。上限在 **设置 → 通用** 里改。
- **B 站视频**　“…”菜单里可以识别画面上的歌名，或直接下载视频的原音轨。

## 曲库

曲库里既有下载好的歌，也有只记下的歌。右上角显示当前曲库的名字，点它可以切换、新建或打开曲库。点旁边的 **歌曲 (⌘L)**，浮窗向下展开歌曲列表，再点一次或按 **Esc** 收起。

| 想做什么 | 怎么操作 |
| --- | --- |
| 找曲库里的歌 | 展开列表后，在同一个输入框输入歌名、歌手、专辑、年份、风格或备注。空格分隔的关键词要全部命中，兼容简繁体。 |
| 按来源回查 | 输入视频链接、BV 号、歌单里的时间点或视频标题。 |
| 播放或暂停 | 点三角形或歌名。收起列表或切换曲库会停止播放。 |
| 下载记下的歌 | 点那一行的 **下载**。有 YouTube 链接就直接下载，没有就先搜索。 |
| 改歌名、备注和版本 | 点曲库名 → **整理曲库…**。 |
| 移除一首歌 | 在整理窗口移除。音频文件会留在文件夹里，不会再自动加回曲库。 |

### 文件放在哪里

一个曲库是一个 `.tccatalog` 文件，记录歌曲信息。音频放在它的音乐文件夹里。第一次使用时，曲库建在 `~/Desktop/Music/我的曲库.tccatalog`，音乐文件夹是 `~/Desktop/Music/BGM`，里面已有的歌会自动加进来。新建曲库时，音乐文件夹建在曲库旁边，名字相同。可以在 **设置 → 通用** 里换成别的文件夹。

- 每次展开列表都会检查文件夹。放进去的歌会加进曲库，改名或移动过的歌保留原来的备注。
- 每首下载的歌旁边有一个 `track.json`，保存来源平台、ID、链接、频道、编码、时长，以及它在哪个歌单的第几分钟出现过。
- 曲库用 SQLite 存储，表结构与 AfterFrame 的图库一致，供 AfterFrame 直接读取。AfterFrame 那边还需要加上读取入口。详见[格式说明](docs/tccatalog-format.zh-CN.md)。

## Smart search

**智能找歌** is in the catalog window (**整理曲库…**) and works from clues instead of a name. For a first try, enter a timestamp such as **03:42**, paste a tracklist into **补充线索** and click **查找候选**. TrackCrate checks the time against the surrounding cues and searches the open catalog and Apple Music. **找曲库** searches locally. **核对歌单** looks up eight distinct cues at a time. **下一批** starts the next batch. **从截图识别** extracts text locally using Vision. This version does not identify music by listening to a recording.

Paste a YouTube or Bilibili video link or a BV identifier and choose **读取视频线索** to retrieve public text. Bilibili can supply the title, description and a timestamped comment. On multi-part videos the lookup uses the specific part title. YouTube chapters and descriptions use yt-dlp in simulation mode with media downloads disabled. The app tries public title metadata if the extractor is unavailable. Resolve any timeline warning before picking a version.

To compare recordings, put the song and artist in **目录关键词** and the version, venue or year in the main request field. TrackCrate can also separate a song name in 《》 and the preceding artist from a Chinese request. It ranks the returned catalog metadata locally. Once a title and artist match, unrelated titles stay collapsed and out of agent previews until expanded. To find other tracks, choose **找相似** on a saved recording or select **参考曲目**. Artist searches send the selected artist names to Apple. The list of references is shown before any model call.

**交给 Agent 核对** opens a review sheet. Choose an installed CLI, check what will be sent and uncheck unwanted candidates. Local notes are opt-in. The app accepts only candidate IDs from the submitted set and resolves links itself. **继续查** runs a suggested catalog search. A second review and explicit submission are required for another agent call.

### Subscription access

Sign into Codex with ChatGPT or Claude Code with a Claude subscription in the official CLI. Use **设置 → AI 与工具 → 检查登录** to check the login without making a model request. TrackCrate does not store credentials or offer a model API key field.

Each call checks the selected CLI's login again. An unknown login, a detected alternate billing configuration or an unsupported CLI stops the request. There is no automatic retry through another account, provider or paid API. Usage limits and any enabled extra credits are managed by the provider. Review the provider's account settings before using an agent if you want to avoid additional charges.

## Storage and privacy

- Catalogs and music stay on this Mac, in the places described above. Removing a song from a catalog leaves its file intact.
- Searching sends the song name to YouTube through `yt-dlp`. Matching a saved song to a version in **整理曲库…** and **智能找歌** send search terms to Apple.
- The smart search review shows the text and candidate data going to the selected agent. Original screenshots and audio are excluded. The panel asks before each agent request and makes at most one per search. A playlist is searched first, then checked as a whole in that request. Input that needs an agent to read, such as prose or a link with a description, uses the request for that step, so its versions are not checked. Media operations contact the relevant media providers.

## Development

- `make test` runs offline catalog, subscription, matching, parser and download tests. `make -j4 test test-ui` runs everything in parallel. Media validation uses a silent fixture. The subscription tests use synthetic responses.
- `make test-catalog-live` runs an opt-in [20-query ranking benchmark](docs/catalog-benchmark.zh-CN.md) against US catalog metadata. This makes no agent requests.
- `make test-ui` checks window sizing, the song list, search results, batches, reopening, the catalog window and notch transitions. With FFmpeg installed it runs searches and downloads against fake command line tools and plays silent Opus files.
- `make build` compiles and ad hoc signs `.build/TrackCrate.app`. Its version is the one in `Resources/Info.plist` and the commit it was built from, such as `0.1.0-0dc3c5d`. `-dirty` means that there were uncommitted changes.
- `make release` builds an optimized universal app in `.build/release/`. It uses ad hoc signing by default. Set `SIGN_IDENTITY` to a Developer ID Application identity for distribution signing. Notarization is a separate step.

See the [Mac plan and verification notes](docs/mac-product-plan.zh-CN.md) for the intended workflows and remaining evaluation.
