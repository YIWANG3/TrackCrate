import SwiftUI

/// Solid shapes in two strengths of the control's color: what the icon is about is full, what is behind or around it
/// is fainter. The names are those of the Solar icon set, the bold duotone style. A mark of one piece, like the one for
/// playing, what is selected and warnings are in its bold style, which is full.
enum CrateIcon: String, CaseIterable {
    case play
    case pause
    case previous = "skip-previous"
    case next = "skip-next"
    case stop
    case shuffle
    case queueOrder = "playlist-minimalistic"
    case repeatOne = "repeat-one"
    case waveform = "soundwave"
    case playCircle = "play-circle"
    case search = "magnifier"
    case agent = "stars"
    case image = "gallery-minimalistic"
    case edit = "pen"
    case remove = "minus-circle"
    case expand = "alt-arrow-down"
    case collapse = "alt-arrow-up"
    case external = "square-top-down"
    case add = "add-circle"
    case clear = "close-circle"
    case choose = "alt-arrow-up-down"
    case tag
    case addToPlaylist = "list-plus-minimalistic"
    case download = "round-arrow-down"
    /// For a button that is a circle or a capsule itself.
    case arrowDown = "arrow-down"
    case queue = "inbox-in"
    case stopCircle = "stop-circle"
    case folder = "folder-2"
    case unlink = "minus-square"
    case more = "menu-dots"
    case order = "sort-vertical"
    case ascending = "list-arrow-down-minimalistic"
    case descending = "list-arrow-up-minimalistic"
    case info = "info-circle"
    case bookmark
    case settings
    case processor = "cpu"
    case connection = "plug"
    case automatic = "contrast"
    case light = "sun-2"
    case dark = "moon"
    case refresh
    case copy
    case check = "check-square"
    case unselected = "circle"
    case selected = "check-circle"
    case warning = "danger-triangle"

    @MainActor private static let images: [CrateIcon: NSImage] = {
        var result: [CrateIcon: NSImage] = [:]
        for icon in allCases {
            guard let url = Bundle.main.url(forResource: icon.rawValue, withExtension: "svg", subdirectory: "Icons"),
                  let image = NSImage(contentsOf: url) else { continue }
            image.isTemplate = true
            result[icon] = image
        }
        return result
    }()

    @MainActor var template: NSImage? { Self.images[self] }

    /// Drawn as a circle, which nothing round is put around.
    var isRound: Bool { self == .download || self == .automatic || rawValue.contains("circle") }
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
