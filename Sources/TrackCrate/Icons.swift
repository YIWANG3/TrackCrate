import SwiftUI

/// The system's own symbols, drawn in lines as in the sidebars of Finder and Music. The marks for playing are solid there
/// too, and so is what is selected, to stand out from the empty circle. Only the one for playing in order is our own.
enum CrateIcon: String, CaseIterable {
    case play = "play.fill"
    case pause = "pause.fill"
    case previous = "backward.fill"
    case next = "forward.fill"
    case stop = "stop.fill"
    case shuffle
    case playInOrder
    case repeatOne = "repeat.1"
    case waveform
    case playCircle = "play.circle"
    case search = "magnifyingglass"
    case agent = "sparkles"
    case image = "photo"
    case edit = "pencil"
    case remove = "minus.circle"
    case expand = "chevron.down"
    case collapse = "chevron.up"
    case external = "arrow.up.forward.square"
    case add = "plus.circle"
    case clear = "xmark.circle"
    case choose = "chevron.up.chevron.down"
    case tag
    case addToPlaylist = "text.badge.plus"
    case download = "arrow.down.circle"
    /// For a button that is a circle or a capsule itself.
    case downloadPlain = "arrow.down.to.line"
    case queue = "tray.and.arrow.down"
    case stopCircle = "stop.circle"
    case folder
    case unlink = "minus.square"
    case more = "ellipsis"
    case order = "arrow.up.arrow.down"
    case ascending = "arrow.up"
    case descending = "arrow.down"
    case info = "info.circle"
    case bookmark
    case settings = "gearshape"
    case processor = "cpu"
    case connection = "powerplug"
    case automatic = "circle.lefthalf.filled"
    case light = "sun.max"
    case dark = "moon"
    case refresh = "arrow.clockwise"
    case copy = "document.on.document"
    case check = "checkmark"
    case unselected = "circle"
    case selected = "checkmark.circle.fill"
    case warning = "exclamationmark.triangle"

    /// Drawn as a circle, which nothing round is put around.
    var isRound: Bool { rawValue.contains("circle") }

    /// At one point size, the widest symbol is twice as wide as the narrowest. This brings them to about the same size.
    var fit: CGFloat {
        switch self {
        case .play, .pause, .stop, .more: 1
        case .previous, .next, .addToPlaylist: 0.8
        case .shuffle, .order, .queue, .image, .folder, .tag, .copy, .connection: 0.85
        default: 0.92
        }
    }
}

struct Glyph: View {
    let icon: CrateIcon
    let size: CGFloat

    init(_ icon: CrateIcon, size: CGFloat = 17) {
        self.icon = icon
        self.size = size
    }

    var body: some View {
        picture
            .symbolRenderingMode(.monochrome)
            .font(.system(size: size * icon.fit))
            // Symbols differ in width. A wide one reaches out of its square, so that what stands beside them lines up.
            .fixedSize().frame(width: size, height: size)
            .contentTransition(.opacity)
            .accessibilityHidden(true)
    }

    private var picture: Image {
        icon == .playInOrder ? Image(nsImage: PlayInOrder.image(size: size)) : Image(systemName: icon.rawValue)
    }
}
