import SwiftUI

/// Solid shapes in two strengths of the control's color: what the icon is about is full, what is behind or around it
/// is fainter. Made from Phosphor's shapes. A mark of one piece, like the one for playing, is full.
enum CrateIcon: String, CaseIterable {
    case play
    case pause
    case previous = "skip-back"
    case next = "skip-forward"
    case stop
    case shuffle
    case queueOrder = "queue"
    case repeatOne = "repeat-once"
    case waveform
    case playCircle = "play-circle"
    case search = "magnifying-glass"
    case agent = "sparkle"
    case image = "image-square"
    case edit = "pencil-simple"
    case remove = "minus-circle"
    case expand = "caret-down"
    case collapse = "caret-up"
    case external = "arrow-square-out"
    case add = "plus-circle"
    case clear = "x-circle"
    case choose = "caret-up-down"
    case tag
    case addToPlaylist = "music-notes-plus"
    case download = "arrow-circle-down"
    /// For a button that is a circle or a capsule itself.
    case arrowDown = "arrow-down"
    case queue = "tray-arrow-down"
    case stopCircle = "stop-circle"
    case folder = "folder-simple"
    case unlink = "minus-square"
    case more = "dots-three-outline"
    case order = "arrows-down-up"
    case ascending = "sort-ascending"
    case descending = "sort-descending"
    case info
    case bookmark = "bookmark-simple"
    case settings = "gear-six"
    case processor = "cpu"
    case connection = "plugs"
    case automatic = "circle-half"
    case light = "sun"
    case dark = "moon"
    case refresh = "arrows-clockwise"
    case copy = "copy-simple"
    case check
    case unselected = "circle"
    case selected = "check-circle"
    case warning

    @MainActor private static let images: [CrateIcon: NSImage] = {
        var result: [CrateIcon: NSImage] = [:]
        for icon in allCases {
            guard let url = Bundle.main.url(forResource: icon.rawValue + "-tone", withExtension: "svg", subdirectory: "Icons"),
                  let image = NSImage(contentsOf: url) else { continue }
            image.isTemplate = true
            result[icon] = image
        }
        return result
    }()

    @MainActor var template: NSImage? { Self.images[self] }

    /// Drawn as a circle, which nothing round is put around.
    var isRound: Bool { self == .info || rawValue.contains("circle") }
}

struct Glyph: View {
    let icon: CrateIcon
    let size: CGFloat

    init(_ icon: CrateIcon, size: CGFloat = 17) {
        self.icon = icon
        self.size = size
    }

    var body: some View {
        if let template = icon.template {
            Image(nsImage: template).renderingMode(.template)
                .resizable().scaledToFit().frame(width: size, height: size)
                .contentTransition(.opacity)
                .accessibilityHidden(true)
        }
    }
}
