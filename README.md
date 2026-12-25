# TrackCrate

TrackCrate is a macOS 26+ menu bar app for finding a particular recording and remembering where you heard it. The interface is in Simplified Chinese. The collection and subscription features described here are in the local Mac development build. The [published version](https://github.com/YIWANG3/TrackCrate/releases/latest) may differ.

## Try the Mac build

With Xcode 26 or later installed, run `make run` in this checkout. For a manual launch, open `.build/TrackCrate.app`. The waveform icon reopens the panel. Choose a floating window or a top-of-screen panel in **设置 → 通用**.

| From the panel | What happens |
| --- | --- |
| **⌘K** | Search Apple’s music catalog by artist, song or album. Bookmark a version from the results. |
| **⌘D** | Save a link or selected playlist entries locally, including timestamps. |
| **⌘L** | Open the collection. Use **⌘F** to filter it and edit notes or recording links. |
| **⌘J** | Find the original, look for similar tracks, recall a saved track or check a timestamped playlist. |
| **⌘Return** | Run the original panel action. Depending on the input, this may start a download. |

Search and bookmarking work independently of the media tools and agents. The original media workflow still uses `yt-dlp`, FFmpeg and `ffprobe`. Playing Ogg Opus files from the local catalog needs `ffplay`, which Homebrew's FFmpeg includes. Use it only for media you have permission to save.

## Catalog · 本地曲库

**一个浮窗，一个输入框。** 直接描述想找的歌，或粘贴链接、歌单。点右上角的 **Catalog**，浮窗向下展开，显示当前归档目录里的歌曲。再点一次或按 **Esc** 收起，输入内容会保留。浮窗和刘海模式共用这套交互。

| 想做什么 | 怎么操作 |
| --- | --- |
| 浏览归档 | 留空输入框，展开 Catalog。歌曲按文件修改时间从新到旧排列，超过五行可滚动。 |
| 检索本地歌曲 | 在同一个输入框输入歌名、歌手、专辑、年份、风格或标签。空格分隔的关键词需要全部命中。 |
| 按来源回查 | 输入视频链接、BV 号、歌单中的时间点或视频标题关键词。只匹配已有记录。 |
| 播放或暂停 | 点三角形或歌名。换歌会停止上一首，收起 Catalog 或切换目录也会停止。 |
| 在访达中定位 | 悬停在歌曲上，点右侧的文件夹图标。右键点 Catalog 可以打开整个归档目录。 |

**输入时只做本地筛选。** 例如输入 `现场 2003`，可以匹配标签为「現場」、发行年份为 2003 的曲目。检索忽略英文大小写，兼容简繁体和常见重音符号。清空输入可恢复全部歌曲。**⌘Return** 仍会执行浮窗原有的下载或识别操作，浏览与播放都无需按这个快捷键。

### 一首歌如何进入 Catalog

在 **设置 → 通用 → 归档目录** 选择一个文件夹，默认是 `~/Desktop/Music/BGM`。展开 Catalog 时，TrackCrate 会检查这个目录及其子目录中的音频文件。切换目录后只显示新目录中的歌曲。

| 信息 | 保存和使用方式 |
| --- | --- |
| 歌曲 | 新归档的 `track.json` 保存来源提供的曲名、艺人、专辑、曲序、发行日期、风格和标签等。缺少曲名时，列表使用来源标题或文件名。 |
| 音源 | 保存实际归档音频的来源平台、ID、链接、频道、查询词和归档时间，以及时长、编码、采样率和声道数。 |
| 发现线索 | 从歌单选曲时，单独保存识别方式、该行的曲名线索、时间点，以及可用的 BV 号和视频标题。再次从别的歌单发现同一音源，会追加不同的线索。 |
| 本地索引 | 读取已有的 `track.json` 和系统能识别的文件标签。独立音频也能按文件名检索。浏览不会改写旧文件，也不会联网补全缺失信息。 |

例如，从 B 站歌单的 `02:31` 识别出一首歌，最终保存的音源来自另一个视频。两条来源会分别记录，以后既可以按原歌单的 BV 号回查，也可以按最终音源的链接检索。

索引缓存位于 `~/Library/Caches/local.yiwang.trackcrate/catalog-v1.json`。每次展开会检查文件变化，复用未变的记录，移除已经不存在的文件。缓存损坏或删除后可重建。手动增删文件后，收起再展开即可刷新。

### 播放

播放只读取本地文件。系统支持的格式使用 AVAudioPlayer，Ogg Opus 等系统打不开的格式使用 FFmpeg 中的 `ffplay`，无需转码或另开窗口。若系统询问是否访问桌面，请根据归档目录的位置决定是否授权。

## Smart search

For a first try, enter a timestamp such as **03:42**, paste a tracklist into **补充线索** and click **查找候选**. TrackCrate checks the time against the surrounding cues and searches the local collection and Apple catalog. **找收藏** searches locally. **核对歌单** looks up eight distinct cues at a time. **下一批** starts the next batch. **从截图识别** extracts text locally using Vision. This version does not identify music by listening to a recording.

Paste a YouTube or Bilibili video link or a BV identifier and choose **读取视频线索** to retrieve public text. Bilibili can supply the title, description and a timestamped comment. On multi-part videos the lookup uses the specific part title. YouTube chapters and descriptions use yt-dlp in simulation mode with media downloads disabled. The app tries public title metadata if the extractor is unavailable. Resolve any timeline warning before picking a version.

To compare recordings, put the song and artist in **目录关键词** and the version, venue or year in the main request field. TrackCrate can also separate a song name in 《》 and the preceding artist from a Chinese request. It ranks the returned catalog metadata locally. Once a title and artist match, unrelated titles stay collapsed and out of agent previews until expanded. To find other tracks, choose **找相似** on a saved recording or select **参考收藏**. Artist searches send the selected artist names to Apple. The list of references is shown before any model call.

**交给 Agent 核对** opens a review sheet. Choose an installed CLI, check what will be sent and uncheck unwanted candidates. Local notes are opt-in. The app accepts only candidate IDs from the submitted set and resolves links itself. **继续查** runs a suggested catalog search. A second review and explicit submission are required for another agent call.

### Subscription access

Sign into Codex with ChatGPT or Claude Code with a Claude subscription in the official CLI. Use **设置 → AI 与工具 → 检查登录** to check the login without making a model request. TrackCrate does not store credentials or offer a model API key field.

Each call checks the selected CLI's login again. An unknown login, a detected alternate billing configuration or an unsupported CLI stops the request. There is no automatic retry through another account, provider or paid API. Usage limits and any enabled extra credits are managed by the provider. Review the provider's account settings before using an agent if you want to avoid additional charges.

## Storage and privacy

- The collection is stored locally at `~/Library/Application Support/TrackCrate/collection.json`. Deleting an entry leaves the original media intact.
- The default media archive is `~/Desktop/Music/BGM`. **本地归档** reads each track folder's `track.json`. Review the list and select the file references to link. The scan leaves the archive untouched.
- Catalog searches send search terms to Apple. The smart search review shows the text and candidate data going to the selected agent. Original screenshots and audio are excluded. The original download workflow has its own confirmation and makes at most one agent request per job. It searches YouTube for every song first, then checks the whole batch in that request. Songs the agent cannot confirm are left for you to pick. Input that needs an agent to read, such as prose or a link with a description, uses the request for that step, so its songs are picked manually. Media operations contact the relevant media providers.

## Development

- `make test` runs offline collection, subscription, matching, parser, archive and local catalog tests. Media validation uses a silent fixture. The subscription tests use synthetic responses.
- `make test-catalog-live` runs an opt-in [20-query ranking benchmark](docs/catalog-benchmark.zh-CN.md) against US catalog metadata. This makes no agent requests.
- `make test-ui` checks window sizing, local list transitions, draft preservation, results, multi-selection, reopening, the collection window and notch transitions. With FFmpeg and ffplay installed, it also plays silent Opus files.
- `make build` compiles and ad hoc signs `.build/TrackCrate.app`.
- `make release` builds an optimized universal app in `.build/release/`. It uses ad hoc signing by default. Set `SIGN_IDENTITY` to a Developer ID Application identity for distribution signing. Notarization is a separate step.

See the [Mac plan and verification notes](docs/mac-product-plan.zh-CN.md) for the intended workflows and remaining evaluation.
