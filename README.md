# TrackCrate

A native macOS music collector. Paste a video link, a timestamped tracklist or a song description. Review tracks before downloading, audition ambiguous matches, or save a Bilibili video's audio as a single file.

## Development

Use macOS 26 and the Swift 6.2 toolchain with the macOS 26 SDK. Install ffmpeg (including ffprobe) and yt-dlp. For natural language parsing, configure a supported CLI locally (Codex, Claude Code or Gemini).

- `make test` runs offline parser and archive tests with a synthetic audio fixture.
- `make build` compiles and ad hoc signs `.build/TrackCrate.app`.
- `make run` builds and opens the app.

## Data and privacy

The default archive remains `~/Desktop/Music/BGM` for compatibility with existing collections. Each track has an audio file and a track.json metadata file. No credentials are bundled. Metadata lookups and downloads contact the media providers. Model-assisted operations can send input, public metadata or OCR text to the selected CLI provider. Frame extraction and OCR run locally.

## Source map

- App.swift manages window, menu bar and download state.
- Inbox.swift contains the SwiftUI interface.
- Bilibili.swift extracts titles and timed tracklists.
- FrameReader.swift runs local Vision OCR on sampled frames.
- Engine.swift handles tool discovery, CLI requests, matching and audio validation.
