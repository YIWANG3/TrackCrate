# TrackCrate

TrackCrate is a macOS menu bar app for collecting music. Paste a video link, a timestamped tracklist or a song description. Review the matches, open a preview on YouTube or save a Bilibili video's full audio track.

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

### 播放与验证

播放只读取本地文件。系统支持的格式使用 AVAudioPlayer，Ogg Opus 等系统打不开的格式使用 FFmpeg 中的 `ffplay`，无需转码或另开窗口。若系统询问是否访问桌面，请根据归档目录的位置决定是否授权。

- `make test` 验证歌曲元数据、重复归档、来源和时间点、跨字段检索、缓存更新与重建。
- `make test-ui` 验证浮窗逐帧展开、快速收起、输入保留、筛选和刘海模式。机器上有 FFmpeg 和 ffplay 时，还会用静音 Opus 文件检查暂停、继续、切歌和播放结束。

## Install

TrackCrate requires macOS 26 or later. The [latest release](https://github.com/YIWANG3/TrackCrate/releases/latest) runs on Apple silicon and Intel Macs. The interface is in Simplified Chinese.

1. Download the TrackCrate ZIP from the release assets and unzip it. Quit any running copy before dragging `TrackCrate.app` to Applications.
2. Install `yt-dlp` and FFmpeg, including `ffprobe` and `ffplay` for local Opus playback. If you use Homebrew, run `brew install yt-dlp ffmpeg`.
3. Open TrackCrate and press **⌘V** to paste a link. Press **⌘Return** to start. Use the waveform in the menu bar to reopen the panel.

Direct YouTube links and full Bilibili audio downloads work without an AI provider. For natural language input or interpreting text from video frames, sign in to Codex, Claude Code or Gemini CLI on your Mac. Open **设置 → AI 与工具** to select and test the CLI.

In **设置 → 通用**, choose a floating window or a panel at the top of the screen, adjust the appearance and set the archive folder.

## Development

Build with Xcode 26, Swift 6.2 and the macOS 26 SDK.

- `make test` runs offline parser and archive tests with a synthetic audio fixture.
- `make test-ui` checks window sizing, local list transitions, draft preservation, results, reopening and notch transitions.
- `make build` compiles and ad hoc signs `.build/TrackCrate.app`.
- `make run` builds and opens the app.
- `make release` builds an optimized universal app in `.build/release/`. It uses ad hoc signing by default. Set `SIGN_IDENTITY` to a Developer ID Application identity for distribution signing. Notarization is a separate step.

## Data and privacy

The default archive remains `~/Desktop/Music/BGM` for compatibility with existing collections. Each track has an audio file and a track.json metadata file. No credentials are bundled. Metadata lookups and downloads contact the media providers. Model-assisted operations can send input, public metadata or OCR text to the selected CLI provider. Frame extraction and OCR run locally.

## Source map

- App.swift manages the menu bar and download state.
- WindowManager.swift manages the floating panel, notch and settings windows.
- Settings.swift stores preferences and defines the settings interface.
- Inbox.swift contains the SwiftUI interface.
- TrackCatalog.swift indexes local files and metadata for offline search.
- LocalPlayer.swift controls playback of local files.
- Bilibili.swift extracts titles and timed tracklists.
- FrameReader.swift runs local Vision OCR on sampled frames.
- Engine.swift handles tool discovery, CLI requests, matching and audio validation.
