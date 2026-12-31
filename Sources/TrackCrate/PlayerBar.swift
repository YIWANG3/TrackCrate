import SwiftUI

/// Use the same monochrome double note that Music uses for unillustrated songs.
/// The system app's artwork can vary by OS release. Keep a system-symbol fallback.
struct SongNote: View {
    static let template = Bundle(path: "/System/Applications/Music.app")?.image(forResource: "Empty_Music_Note")

    var body: some View {
        if let image = Self.template {
            Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
        } else {
            Image(systemName: "music.note").resizable().scaledToFit()
        }
    }
}

/// The picture of a song, taken from its video.
struct Cover: View {
    let picture: URL?
    var size: CGFloat = 14

    var body: some View {
        AsyncImage(url: picture) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            SongNote().frame(width: size * 1.15, height: size * 1.15)
                .foregroundStyle(.tertiary)
        }
        // Without it, a song that has no picture would keep the one from before.
        .id(picture)
    }
}

/// A picture that plays what it shows. The one place to start a song in every list.
struct CoverButton: View {
    let picture: URL?
    /// Shown instead of a picture that all the songs around it have in common.
    var number: Int?
    let width: CGFloat
    let height: CGFloat
    var radius: CGFloat = 8
    let state: Player.State
    var enabled = true
    /// The pointer is on the row that the picture belongs to.
    var near = false
    let label: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let shown = enabled && (hover || near || state != .idle), small = height < 60
        Button(action: action) {
            Group {
                if let number {
                    Text("\(number)").font(TrackFont.detail).monospacedDigit().foregroundStyle(.secondary).opacity(shown ? 0 : 1)
                } else {
                    Cover(picture: picture, size: small ? 14 : 30)
                }
            }
                .frame(width: width, height: height)
                .background(Color.ink.opacity(0.06))
                .overlay {
                    ZStack {
                        if shown {
                            Color.black.opacity(0.42)
                            if state == .loading {
                                ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
                            } else {
                                Glyph(state == .playing ? hover ? .pause : .waveform : .play, size: small ? 17 : 30).foregroundStyle(.white)
                            }
                        }
                    }
                    .moves(Motion.fade, with: shown)
                    .moves(Motion.fade, with: state)
                    .moves(Motion.fade, with: hover)
                }
                .clipShape(.rect(cornerRadius: radius))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .disabled(!enabled)
        .pointerStyle(enabled ? .link : .default)
        .onHover { hover = $0 }
        .help(enabled ? (state.isOn ? L("暂停") : label) : "")
        .accessibilityLabel(state.isOn ? L("暂停") : label)
    }
}

/// One transport in both windows. Only the time labels and seek bar observe the playback clock.
struct PlayerBar: View {
    @ObservedObject var player: Player
    @Environment(\.colorScheme) private var scheme
    @State private var width: CGFloat = 600

    private let inset: CGFloat = 12
    /// Beside both side panels there is only room for one of the times.
    private var narrow: Bool { width < 430 }
    private var height: CGFloat { player.error == nil ? 68 : 48 }
    private var visible: Bool { player.tune != nil || player.error != nil }

    // The library extends its backgrounds behind the glass, keeping the last row within reach.
    var reservedHeight: CGFloat { visible ? height + inset + 2 : 0 }

    var body: some View {
        ZStack(alignment: .bottom) {
            // The place it slides out of, also when it is not there.
            Color.clear.frame(height: 0)
            if visible { bar.geometryGroup().transition(.offset(y: 26).combined(with: .opacity)) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .moves(with: visible)
        .moves(Motion.fade, with: player.tune)
        .moves(with: height)
    }

    private var bar: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let dark = scheme == .dark
        return transport
            .padding(.horizontal, 11)
            .frame(height: height)
            .background {
                // Give the glass a little depth even over the plain area below the last song.
                shape.fill(.linearGradient(
                    colors: [.white.opacity(dark ? 0.045 : 0.74), .white.opacity(dark ? 0.012 : 0.32)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .glassEffect(.regular, in: shape)
                .overlay {
                    shape.strokeBorder(.linearGradient(
                        colors: [.white.opacity(0.64), .white.opacity(0.17), .white.opacity(0.055), .white.opacity(0.32)],
                        startPoint: .top, endPoint: .bottom
                    ), lineWidth: 0.85)
                }
                .shadow(color: .black.opacity(dark ? 0.25 : 0.12), radius: 6, y: 3)
            }
            .padding(.horizontal, inset)
            .padding(.bottom, inset)
            .padding(.top, 2)
    }

    private var transport: some View {
        HStack(spacing: 12) {
            if let error = player.error {
                Glyph(.warning).foregroundStyle(.warning)
                Text(player.problem ?? error).lineLimit(2).help(error)
                Spacer(minLength: 0)
                GhostButton(L("知道了")) { player.stop() }.fixedSize()
            } else if let tune = player.tune {
                Cover(picture: tune.picture, size: 18)
                    .frame(width: 46, height: 46)
                    .background(Color.ink.opacity(0.06))
                    .clipShape(.rect(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    names(tune).id(tune).transition(.swap)
                    // A drag doesn't carry over into the next song.
                    Scrubber(clock: player.clock, narrow: narrow) { player.seek(to: $0) }.id(tune)
                }
                controls(tune).fixedSize()
            }
        }
    }

    private func names(_ tune: Tune) -> some View {
        let detail = [tune.isPreview ? L("试听") : "", tune.artist].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(tune.title).font(TrackFont.emphasis)
            if !detail.isEmpty {
                Text(detail).font(TrackFont.detail).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .help([tune.title, detail].filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    private func controls(_ tune: Tune) -> some View {
        let queue = player.hasNext || player.hasPrevious
        return HStack(spacing: narrow ? 2 : 5) {
            if !tune.isPreview { modes }
            if queue { GhostIconButton(symbol: .previous, help: L("上一首")) { player.previous() } }
            Button { player.toggle() } label: {
                Group {
                    if player.loading && player.playing {
                        ProgressView().controlSize(.small).environment(\.colorScheme, scheme == .dark ? .light : .dark)
                    } else {
                        Glyph(player.playing ? .pause : .play, size: 19)
                            .moves(Motion.fade, with: player.playing)
                            .offset(x: player.playing ? 0 : 1)
                    }
                }
                .foregroundStyle(.onInk)
                .frame(width: 34, height: 34)
                .background(Color.ink, in: .circle)
                .contentShape(.circle)
            }
            .buttonStyle(PressStyle(scale: 0.9)).pointerStyle(.link)
            .help(player.playing ? L("暂停") : L("播放")).accessibilityLabel(player.playing ? L("暂停") : L("播放"))
            if queue {
                GhostIconButton(symbol: .next, help: L("下一首")) { player.next() }
                    .disabled(!player.hasNext)
            }
            Menu {
                Button { player.stop() } label: { Label { Text(L("停止播放")) } icon: { Glyph(.stop) } }
                if case .file(let url) = tune.source {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Label { Text(L("在访达中显示")) } icon: { Glyph(.folder) } }
                }
            } label: {
                Glyph(.more, size: 17)
                    .foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .pointerStyle(.link).help(L("播放选项")).accessibilityLabel(L("播放选项"))
        }
    }
}

/// What a menu offers for the order of playing, by the player and above a list. Both show and set the same.
struct PlayModes: View {
    @ObservedObject var player: Player

    var body: some View {
        Picker(L("播放顺序"), selection: $player.mode) {
            ForEach(Player.Mode.allCases, id: \.self) { mode in Label { Text(mode.title) } icon: { Glyph(mode.symbol) }.tag(mode) }
        }
        .pickerStyle(.inline).labelsHidden()
    }
}

extension PlayerBar {
    private var modes: some View {
        Menu {
            PlayModes(player: player)
        } label: {
            Glyph(player.mode.symbol, size: 17)
                .foregroundStyle(player.mode == .order ? .secondary : .primary)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .pointerStyle(.link).help(player.mode.title).accessibilityLabel(L("播放顺序")).accessibilityValue(player.mode.title)
    }
}

private struct Scrubber: View {
    @ObservedObject var clock: Player.Clock
    var narrow = false
    let seek: (Double) -> Void
    @State private var dragged: Double?
    @State private var hover = false

    var body: some View {
        let time = dragged ?? clock.time, part = clock.length > 0 ? min(1, max(0, time / clock.length)) : 0
        HStack(spacing: 10) {
            label(time)
            GeometryReader { space in
                let width = space.size.width
                ZStack(alignment: .leading) {
                    let thick: CGFloat = hover || dragged != nil ? 5 : 3
                    Capsule().fill(Color.ink.opacity(0.12)).frame(height: thick)
                    Capsule().fill(Color.ink).frame(width: width * part, height: thick)
                    Circle().fill(Color.ink).frame(width: 10, height: 10).offset(x: width * part - 5).opacity(hover || dragged != nil ? 1 : 0)
                }
                .moves(Motion.hover, with: hover)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { dragged = clock.length * min(1, max(0, $0.location.x / max(1, width))) }
                    .onEnded { _ in
                        if let dragged { seek(dragged) }
                        dragged = nil
                    })
            }
            .frame(minWidth: narrow ? 40 : 60).frame(height: 20)
            .onHover { hover = $0 }
            if !narrow { label(clock.length) }
        }
        .disabled(clock.length <= 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("播放进度"))
        .accessibilityValue(LocalTrack.formatDuration(time) ?? "0:00")
        .accessibilityAdjustableAction { seek(clock.time + ($0 == .increment ? 10 : -10)) }
    }

    private func label(_ seconds: Double) -> some View {
        Text(LocalTrack.formatDuration(seconds) ?? "0:00").font(TrackFont.detail).monospacedDigit().foregroundStyle(.secondary).fixedSize()
    }
}
