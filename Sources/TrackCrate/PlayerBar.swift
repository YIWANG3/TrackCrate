import SwiftUI

/// The picture of a song, taken from its video on YouTube.
struct Cover: View {
    let video: String?
    var glyph = "music.note"
    var size: CGFloat = 14

    var body: some View {
        AsyncImage(url: video.flatMap { Engine.valid($0) ? URL(string: "https://i.ytimg.com/vi/\($0)/mqdefault.jpg") : nil }) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: glyph).font(.system(size: size, weight: .light)).foregroundStyle(.tertiary)
        }
    }
}

/// A picture that plays what it shows.
struct CoverButton: View {
    let video: String?
    let width: CGFloat
    let height: CGFloat
    var radius: CGFloat = 8
    let state: Player.State
    var enabled = true
    let label: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let shown = enabled && (hover || state != .idle), small = height < 60
        Button(action: action) {
            Cover(video: video, size: small ? 14 : 30)
                .frame(width: width, height: height)
                .background(Color.primary.opacity(0.06))
                .overlay {
                    if shown {
                        Color.black.opacity(0.42)
                        if state == .loading {
                            ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
                        } else {
                            Image(systemName: state == .playing ? "pause.fill" : "play.fill")
                                .font(.system(size: small ? 14 : 26, weight: .semibold)).foregroundStyle(.white)
                        }
                    }
                }
                .clipShape(.rect(cornerRadius: radius))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .pointerStyle(enabled ? .link : .default)
        .onHover { hover = $0 }
        .help(enabled ? (state == .playing ? "暂停" : label) : "")
        .accessibilityLabel((state == .playing ? "暂停 " : label + " "))
    }
}

/// What is playing, with its progress. Not there while nothing is.
struct PlayerBar: View {
    @ObservedObject var player: Player
    /// The library window has room for the picture and the songs before and after.
    var wide = false

    var body: some View {
        HStack(spacing: wide ? 14 : 10) {
            if let error = player.error {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(error).lineLimit(1).truncationMode(.middle).foregroundStyle(.orange).help(error)
                Spacer(minLength: 0)
            } else if let tune = player.tune {
                if wide {
                    Cover(video: tune.video).frame(width: 40, height: 40).background(Color.primary.opacity(0.06)).clipShape(.rect(cornerRadius: 8))
                    names(tune).frame(width: 170, alignment: .leading)
                    GhostIconButton(symbol: "backward.fill", help: "上一首", size: 13) { player.previous() }
                }
                Button { player.toggle() } label: {
                    Group {
                        if player.loading && player.playing { ProgressView().controlSize(.small) }
                        else { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: wide ? 15 : 12, weight: .semibold)) }
                    }
                    .frame(width: wide ? 34 : 26, height: wide ? 34 : 26)
                    .background(trackAccent.opacity(0.24), in: .circle)
                    .contentShape(.circle)
                }
                .buttonStyle(.plain).pointerStyle(.link)
                .help(player.playing ? "暂停" : "播放").accessibilityLabel(player.playing ? "暂停" : "播放")
                if wide {
                    GhostIconButton(symbol: "forward.fill", help: "下一首", size: 13) { player.next() }.disabled(!player.hasNext).opacity(player.hasNext ? 1 : 0.4)
                } else {
                    names(tune).frame(maxWidth: 190, alignment: .leading)
                }
                Scrubber(clock: player.clock) { player.seek(to: $0) }
            }
            CloseButton(help: "停止播放") { player.stop() }
        }
        .font(.system(size: 12))
    }

    private func names(_ tune: Tune) -> some View {
        let detail = [tune.isPreview ? "试听" : "", tune.artist].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 1) {
            Text(tune.title).font(.system(size: wide ? 12.5 : 12, weight: .medium))
            if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .lineLimit(1)
        .help([tune.title, detail].joined(separator: "\n"))
    }
}

private struct Scrubber: View {
    @ObservedObject var clock: Player.Clock
    let seek: (Double) -> Void
    @State private var dragged: Double?
    @State private var hover = false

    var body: some View {
        let time = dragged ?? clock.time, part = clock.length > 0 ? min(1, max(0, time / clock.length)) : 0
        HStack(spacing: 8) {
            label(time).frame(minWidth: 30, alignment: .trailing)
            GeometryReader { space in
                let width = space.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.13)).frame(height: 4)
                    Capsule().fill(trackAccent).frame(width: width * part, height: 4)
                    Circle().fill(Color.primary).frame(width: 10, height: 10).offset(x: width * part - 5).opacity(hover || dragged != nil ? 1 : 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { dragged = clock.length * min(1, max(0, $0.location.x / max(1, width))) }
                    .onEnded { _ in
                        if let dragged { seek(dragged) }
                        dragged = nil
                    })
            }
            .frame(minWidth: 60).frame(height: 20)
            .onHover { hover = $0 }
            label(clock.length).frame(minWidth: 30, alignment: .leading)
        }
        .disabled(clock.length <= 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue(LocalTrack.formatDuration(time) ?? "0:00")
        .accessibilityAdjustableAction { seek(clock.time + ($0 == .increment ? 10 : -10)) }
    }

    private func label(_ seconds: Double) -> some View {
        Text(LocalTrack.formatDuration(seconds) ?? "0:00").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
    }
}
