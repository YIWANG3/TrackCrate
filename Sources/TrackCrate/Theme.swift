import SwiftUI
import AppKit

// Black, white and grey: chalk on a blackboard in the dark, charcoal on paper in the light. The brand's oil pastels
// are small marks on top, and each stands for one thing. Nothing large is filled with them.
// After experiments/chalk-prism in github.com/YIWANG3/visual-playground.

private func pair(dark: UInt32, light: UInt32) -> Color {
    Color(nsColor: NSColor(name: nil) { NSColor(rgb: $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light) })
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(srgbRed: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255, alpha: 1)
    }
}

/// Made once. A color that is new with every update looks like a change, and ends what an input method is composing.
private enum Palette {
    static let ink = pair(dark: 0xF3F1EC, light: 0x1C1C1F)
    static let inkSecondary = pair(dark: 0xA3A19C, light: 0x5A5A5C)
    static let inkMuted = pair(dark: 0x898782, light: 0x6C6B6A)
    static let onInk = pair(dark: 0x131314, light: 0xF6F5F2)
    static let pastelRed = pair(dark: 0xEB3D31, light: 0xD92D20)
    static let pastelOrange = pair(dark: 0xF57E25, light: 0xDF6410)
    static let pastelYellow = pair(dark: 0xF6CA2D, light: 0xC48904)
    static let pastelGreen = pair(dark: 0x2BB85B, light: 0x1B9847)
    static let pastelCyan = pair(dark: 0x22B6E6, light: 0x0C92C2)
    static let pastelBlue = pair(dark: 0x4F80F0, light: 0x2558D4)
    static let pastelViolet = pair(dark: 0xB45CEC, light: 0x8C2ED1)
    static let playing = pair(dark: 0xF57E25, light: 0xAE4A06)
    static let agent = pair(dark: 0xBC73F0, light: 0x8C2ED1)
    static let warning = pair(dark: 0xF6CA2D, light: 0x7A5200)
    static let danger = pair(dark: 0xEB3D31, light: 0xD92D20)
}

extension ShapeStyle where Self == Color {
    /// Text, symbols, and what is filled: the main buttons, the progress, what is selected.
    static var ink: Color { Palette.ink }
    static var inkSecondary: Color { Palette.inkSecondary }
    static var inkMuted: Color { Palette.inkMuted }
    /// What is written on something filled with `ink`.
    static var onInk: Color { Palette.onInk }

    // The pastels, for symbols and dots.
    static var pastelRed: Color { Palette.pastelRed }
    static var pastelOrange: Color { Palette.pastelOrange }
    static var pastelYellow: Color { Palette.pastelYellow }
    static var pastelGreen: Color { Palette.pastelGreen }
    static var pastelCyan: Color { Palette.pastelCyan }
    static var pastelBlue: Color { Palette.pastelBlue }
    static var pastelViolet: Color { Palette.pastelViolet }

    // Those that are also written with. On paper they are deeper, to be readable.
    /// What is being heard.
    static var playing: Color { Palette.playing }
    /// What an agent said or does.
    static var agent: Color { Palette.agent }
    static var warning: Color { Palette.warning }
    static var danger: Color { Palette.danger }
}

extension Site {
    var color: Color {
        switch self {
        case .youtube: .pastelRed
        case .bilibili: .pastelCyan
        case .douyin: .pastelViolet
        case .tiktok: .pastelGreen
        }
    }
}

extension Playlist {
    /// Playlists next to each other have different colors.
    static func color(at place: Int) -> Color {
        let colors: [Color] = [.pastelOrange, .pastelCyan, .pastelYellow, .pastelViolet, .pastelGreen, .pastelRed, .pastelBlue]
        return colors[place % colors.count]
    }
}

/// The only line between things that color and room don't keep apart.
struct Hairline: View {
    var body: some View { Rectangle().fill(Color.ink.opacity(0.08)).frame(height: 1) }
}

/// Chalk or charcoal in a list, white on the grey of its selected rows.
private struct RowInk: ViewModifier {
    @Environment(\.backgroundProminence) private var prominence

    @ViewBuilder
    func body(content: Content) -> some View {
        if prominence == .increased { content.foregroundStyle(.white, .white.opacity(0.85), .white.opacity(0.7)) } else { content }
    }
}

/// The background of a panel, for -1 (light) to 1 (dark) in the settings.
/// The ends keep the text readable in both appearances.
struct Surface {
    /// How much of the glass behind it is covered.
    static let opacity = 0.95
    let red, green, blue: Double

    init(depth: Double, dark: Bool) {
        let (lightest, usual, darkest): (UInt32, UInt32, UInt32) = dark ? (0x2A2A2C, 0x18181A, 0x0E0E0F) : (0xFFFFFF, 0xF6F5F2, 0xE8E7E3)
        let end = depth > 0 ? darkest : lightest, share = min(1, abs(depth))
        func mix(_ shift: UInt32) -> Double {
            (Double(usual >> shift & 255) * (1 - share) + Double(end >> shift & 255) * share) / 255
        }
        (red, green, blue) = (mix(16), mix(8), mix(0))
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: Self.opacity) }
}

private struct PanelGlass: ViewModifier {
    let depth: Double
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        content
            .themed()
            .background(Surface(depth: depth, dark: scheme == .dark).color, in: shape)
            .glassEffect(.regular, in: shape)
            // The glass of an active window has a shadow of its own, which the edges of the window would cut off square.
            .clipShape(shape)
    }
}

extension View {
    func panelGlass(depth: Double) -> some View { modifier(PanelGlass(depth: depth)) }

    /// `.primary`, `.secondary` and `.tertiary` become chalk or charcoal.
    func themed() -> some View { foregroundStyle(.ink, .inkSecondary, .inkMuted) }

    func rowInk() -> some View { modifier(RowInk()) }
}
