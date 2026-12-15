# TrackCrate

TrackCrate is a macOS menu bar app for collecting music. Paste a video link, a timestamped tracklist or a song description. Review the matches, open a preview on YouTube or save a Bilibili video's full audio track.

## Install

TrackCrate requires macOS 26 or later. The [latest release](https://github.com/YIWANG3/TrackCrate/releases/latest) runs on Apple silicon and Intel Macs. The interface is in Simplified Chinese.

1. Download the TrackCrate ZIP from the release assets and unzip it. Quit any running copy before dragging `TrackCrate.app` to Applications.
2. Install `yt-dlp` and FFmpeg, including `ffprobe`. If you use Homebrew, run `brew install yt-dlp ffmpeg`.
3. Open TrackCrate and press **⌘V** to paste a link. Press **⌘Return** to start. Use the waveform in the menu bar to reopen the panel.

Direct YouTube links and full Bilibili audio downloads work without an AI provider. For natural language input or interpreting text from video frames, sign in to Codex, Claude Code or Gemini CLI on your Mac. Open **设置 → AI 与工具** to select and test the CLI.

In **设置 → 通用**, choose a floating window or a panel at the top of the screen, adjust the appearance and set the archive folder.

## Development

Build with Xcode 26, Swift 6.2 and the macOS 26 SDK.

- `make test` runs offline parser and archive tests with a synthetic audio fixture.
- `make test-ui` checks window sizing, results, reopening and notch transitions.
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
- Bilibili.swift extracts titles and timed tracklists.
- FrameReader.swift runs local Vision OCR on sampled frames.
- Engine.swift handles tool discovery, CLI requests, matching and audio validation.
