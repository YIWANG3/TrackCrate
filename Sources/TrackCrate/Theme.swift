import SwiftUI
import AppKit

// The colors of the brand: chalk on a blackboard in the dark, charcoal on sketching paper in the light.
// Taken from experiments/chalk-prism in github.com/YIWANG3/visual-playground.

private func pair(dark: UInt32, light: UInt32) -> Color {
    Color(nsColor: NSColor(name: nil) { NSColor(rgb: $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light) })
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(srgbRed: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255, alpha: 1)
    }
}

/// Violet is TrackCrate's own color. It fills things. Text and symbols take `accentInk`, which is easier to read.
let trackAccent = pair(dark: 0xA442E6, light: 0x8C2ED1)

extension ShapeStyle where Self == Color {
    static var ink: Color { pair(dark: 0xF5EED8, light: 0x1C1D22) }
    static var inkSecondary: Color { pair(dark: 0xA4A095, light: 0x5C5A54) }
    static var inkMuted: Color { pair(dark: 0x8A867B, light: 0x6E6A61) }
    static var accentInk: Color { pair(dark: 0xBC73F0, light: 0x8C2ED1) }
    /// What is written on a button filled with `ink`.
    static var onInk: Color { pair(dark: 0x121214, light: 0xF5EED8) }
    /// The brand's yellow. It is too pale to be read on paper, so it is deeper there.
    static var warning: Color { pair(dark: 0xF6CA2D, light: 0x7A5200) }
    static var success: Color { pair(dark: 0x2BB85B, light: 0x1B9847) }
    static var danger: Color { pair(dark: 0xEB3D31, light: 0xD92D20) }
}

/// The only line between things that color and room don't keep apart.
struct Hairline: View {
    var body: some View { Rectangle().fill(Color.ink.opacity(0.08)).frame(height: 1) }
}

/// Chalk or charcoal in a list, white on the accent color of its selected rows.
private struct RowInk: ViewModifier {
    @Environment(\.backgroundProminence) private var prominence

    @ViewBuilder
    func body(content: Content) -> some View {
        if prominence == .increased { content.foregroundStyle(.white, .white.opacity(0.85), .white.opacity(0.7)) } else { content }
    }
}

/// The seven oil pastels, only for the progress of what is playing.
let spectrum = LinearGradient(colors: [
    pair(dark: 0xEB3D31, light: 0xD92D20), pair(dark: 0xF57E25, light: 0xDF6410), pair(dark: 0xF6CA2D, light: 0xC48904),
    pair(dark: 0x2BB85B, light: 0x1B9847), pair(dark: 0x22B6E6, light: 0x0C92C2), pair(dark: 0x346BE8, light: 0x2558D4),
    pair(dark: 0xA442E6, light: 0x8C2ED1)
], startPoint: .leading, endPoint: .trailing)

/// The background of a panel, for -1 (light) to 1 (dark) in the settings.
/// The ends keep the text readable in both appearances.
struct Surface {
    /// How much of the glass behind it is covered.
    static let opacity = 0.95
    let red, green, blue: Double

    init(depth: Double, dark: Bool) {
        let (lightest, usual, darkest): (UInt32, UInt32, UInt32) = dark ? (0x282B34, 0x17181D, 0x0D0E11) : (0xFFFFFF, 0xF5F2E8, 0xE8E3D9)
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
