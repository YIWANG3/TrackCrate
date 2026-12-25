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

Search and bookmarking work independently of the media tools and agents. The original media workflow still uses `yt-dlp`, FFmpeg and `ffprobe`. Use it only for media you have permission to save.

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

- `make test` runs offline collection, subscription, matching, parser and archive tests. Media validation uses a silent fixture. The subscription tests use synthetic responses.
- `make test-catalog-live` runs an opt-in [20-query ranking benchmark](docs/catalog-benchmark.zh-CN.md) against US catalog metadata. This makes no agent requests.
- `make test-ui` checks window sizing, results, multi-selection, reopening, the collection window and notch transitions.
- `make build` compiles and ad hoc signs `.build/TrackCrate.app`.
- `make release` builds an optimized universal app in `.build/release/`. It uses ad hoc signing by default. Set `SIGN_IDENTITY` to a Developer ID Application identity for distribution signing. Notarization is a separate step.

See the [Mac plan and verification notes](docs/mac-product-plan.zh-CN.md) for the intended workflows and remaining evaluation.
