import SwiftUI

/// Two notes under one beam, which stand for songs. The system's symbols only have a single note.
struct SongNote: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let place = CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2).scaledBy(x: side, y: side)
        func head(_ x: CGFloat, _ y: CGFloat) -> CGPath {
            var turn = CGAffineTransform(translationX: x, y: y).rotated(by: -0.32)
            return CGPath(ellipseIn: CGRect(x: -0.17, y: -0.13, width: 0.34, height: 0.26), transform: &turn)
        }
        // The stems end where the heads are widest.
        let frame = CGMutablePath()
        frame.move(to: CGPoint(x: 0.295, y: 0.823))
        frame.addArc(tangent1End: CGPoint(x: 0.295, y: 0.15), tangent2End: CGPoint(x: 0.93, y: 0.015), radius: 0.055)
        frame.addArc(tangent1End: CGPoint(x: 0.93, y: 0.015), tangent2End: CGPoint(x: 0.93, y: 0.693), radius: 0.045)
        for (x, y) in [(0.93, 0.693), (0.85, 0.693), (0.85, 0.255), (0.375, 0.357), (0.375, 0.823)] { frame.addLine(to: CGPoint(x: x, y: y)) }
        frame.closeSubpath()
        return Path(frame.union(head(0.209, 0.845)).union(head(0.764, 0.715))).applying(place)
    }
}

/// The picture of a song, taken from its video.
struct Cover: View {
    let picture: URL?
    /// Shown while there is no picture, instead of the note.
    var glyph: String?
    var size: CGFloat = 14

    var body: some View {
        AsyncImage(url: picture) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Group {
                if let glyph { Image(systemName: glyph).font(.system(size: size, weight: .light)) }
                else { SongNote().frame(width: size * 1.15, height: size * 1.15) }
            }
            .foregroundStyle(.tertiary)
        }
        // Without it, a song that has no picture would keep the one from before.
        .id(picture)
    }
}

/// A picture that plays what it shows.
struct CoverButton: View {
    let picture: URL?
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
            Cover(picture: picture, size: small ? 14 : 30)
                .frame(width: width, height: height)
                .background(Color.ink.opacity(0.06))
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
        .help(enabled ? (state.isOn ? "暂停" : label) : "")
        .accessibilityLabel(state.isOn ? "暂停" : label)
    }
}

/// What is playing, with its progress. Not there while nothing is.
struct PlayerBar: View {
    @ObservedObject var player: Player
    /// The library window has room for everything in one line. In the panel the progress goes below.
    var wide = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let error = player.error {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(error).lineLimit(1).truncationMode(.middle).help(error)
                    Spacer(minLength: 0)
                    close
                }
                .foregroundStyle(.warning)
                .frame(height: 44)
            } else if let tune = player.tune {
                if wide {
                    HStack(spacing: 14) {
                        cover(tune)
                        names(tune).frame(width: 200, alignment: .leading)
                        controls(all: true)
                        scrubber(tune)
                        close
                    }
                    .frame(height: 80)
                } else {
                    VStack(spacing: 8) {
                        HStack(spacing: 13) {
                            cover(tune)
                            names(tune).frame(maxWidth: .infinity, alignment: .leading)
                            // A version that is tried out has none before or after it.
                            controls(all: player.hasNext || player.hasPrevious)
                            close
                        }
                        scrubber(tune)
                    }
                    .padding(.top, 8).padding(.bottom, 14)
                }
            }
        }
        .font(.system(size: 12.5))
    }

    private func cover(_ tune: Tune) -> some View {
        Cover(picture: tune.picture, size: 20).frame(width: 54, height: 54).background(Color.ink.opacity(0.06)).clipShape(.rect(cornerRadius: 11))
    }

    private func controls(all: Bool) -> some View {
        HStack(spacing: 8) {
            if all { GhostIconButton(symbol: "backward.fill", help: "上一首", size: 15) { player.previous() } }
            Button { player.toggle() } label: {
                Group {
                    if player.loading && player.playing { ProgressView().controlSize(.small).environment(\.colorScheme, scheme == .dark ? .light : .dark) }
                    else { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 17, weight: .semibold)) }
                }
                .foregroundStyle(.onInk)
                .frame(width: 42, height: 42)
                .background(Color.ink, in: .circle)
                .contentShape(.circle)
            }
            .buttonStyle(.plain).pointerStyle(.link)
            .help(player.playing ? "暂停" : "播放").accessibilityLabel(player.playing ? "暂停" : "播放")
            if all {
                GhostIconButton(symbol: "forward.fill", help: "下一首", size: 15) { player.next() }.disabled(!player.hasNext).opacity(player.hasNext ? 1 : 0.4)
            }
        }
    }

    // A drag doesn't go on in the next song.
    private func scrubber(_ tune: Tune) -> some View { Scrubber(clock: player.clock) { player.seek(to: $0) }.id(tune) }

    private var close: some View { CloseButton(help: "停止播放") { player.stop() } }

    private func names(_ tune: Tune) -> some View {
        let detail = [tune.isPreview ? "试听" : "", tune.artist].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 3) {
            Text(tune.title).font(.system(size: 14, weight: .semibold))
            HStack(spacing: 6) {
                Image(systemName: "waveform").font(.system(size: 11, weight: .semibold)).foregroundStyle(.playing).accessibilityHidden(true)
                Text(detail.isEmpty ? "正在播放" : detail).foregroundStyle(.secondary)
            }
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
        HStack(spacing: 10) {
            label(time)
            GeometryReader { space in
                let width = space.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.ink.opacity(0.12)).frame(height: 4)
                    Capsule().fill(Color.ink).frame(width: width * part, height: 4)
                    Circle().fill(Color.ink).frame(width: 12, height: 12).offset(x: width * part - 6).opacity(hover || dragged != nil ? 1 : 0)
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
            label(clock.length)
        }
        .disabled(clock.length <= 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue(LocalTrack.formatDuration(time) ?? "0:00")
        .accessibilityAdjustableAction { seek(clock.time + ($0 == .increment ? 10 : -10)) }
    }

    private func label(_ seconds: Double) -> some View {
        Text(LocalTrack.formatDuration(seconds) ?? "0:00").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary).fixedSize()
    }
}
