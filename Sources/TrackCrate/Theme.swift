import SwiftUI
import AppKit

// Chalk & Prism, quiet UI and the charcoal-on-paper mark.
// https://github.com/YIWANG3/visual-playground/tree/main/experiments/chalk-prism
enum TrackFont {
    static let heading = Font.system(size: 20, weight: .semibold)
    static let input = Font.system(size: 15)
    static let body = Font.system(size: 13)
    static let emphasis = Font.system(size: 13, weight: .medium)
    static let detail = Font.system(size: 12)
}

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
    static let chosenRow = pair(dark: 0x464646, light: 0xE1DCCE)
    static let success = pair(dark: 0x2BB85B, light: 0x1B8744)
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

    static var success: Color { Palette.success }
    static var warning: Color { Palette.warning }
    static var danger: Color { Palette.danger }
}

/// Which edges of a selected row meet another one. The system draws them as one piece.
struct RowEdges { var above = false, below = false }

/// Chalk or charcoal in a list, white on the grey of its selected rows.
private struct RowInk: ViewModifier {
    /// nil for a row that isn't selected.
    let chosen: RowEdges?
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if prominence == .increased { content.foregroundStyle(.white, .white.opacity(0.85), .white.opacity(0.7)) } else {
            content.background {
                // The system's grey is cold on cream, and can't be changed. This lies on it, in the same place.
                if let chosen, scheme == .light {
                    let top: CGFloat = chosen.above ? 0 : 8, bottom: CGFloat = chosen.below ? 0 : 8
                    UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
                        .fill(Palette.chosenRow).padding(.horizontal, -6).padding(.vertical, -4)
                }
            }
        }
    }
}

/// How things move. Nothing swings past its place: a panel gets there in a quarter of a second and settles softly.
enum Motion {
    /// Side panels, drawers, and the mark on what is selected.
    static let panel = Animation.smooth(duration: 0.28)
    /// Lists and heights that make room for something else.
    static let content = Animation.smooth(duration: 0.36)
    /// Text and pictures that replace each other.
    static let fade = Animation.easeOut(duration: 0.16)
    static let hover = Animation.easeOut(duration: 0.12)
    static let press = Animation.spring(response: 0.22, dampingFraction: 0.72)

    /// Tests that only look at the end of a motion.
    @MainActor static var still = false
    @MainActor static var reduced: Bool { still || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    @MainActor static func run(_ animation: Animation = panel, _ body: () -> Void) {
        withAnimation(reduced ? nil : animation, body)
    }
}

extension View {
    /// Animates what follows from `value`, unless the user wants less motion.
    func moves(_ animation: Animation = Motion.panel, with value: some Equatable) -> some View {
        self.animation(Motion.reduced ? nil : animation, value: value)
    }
}

extension AnyTransition {
    /// A name makes room for the next one, which comes from below.
    static var swap: AnyTransition {
        .asymmetric(insertion: .offset(y: 9).combined(with: .opacity), removal: .offset(y: -6).combined(with: .opacity).animation(.easeOut(duration: 0.08)))
    }
    /// A row of a list that has just been found.
    static var arrive: AnyTransition { .asymmetric(insertion: .offset(y: 8).combined(with: .opacity), removal: .opacity) }
}

/// A list that is replaced by another one comes up a little, without being made anew.
private struct Arrive<Value: Equatable>: ViewModifier {
    let value: Value

    @ViewBuilder
    func body(content: Content) -> some View {
        if Motion.reduced { content } else {
            content.keyframeAnimator(initialValue: 1.0, trigger: value) { view, there in
                view.opacity(there).offset(y: (1 - there) * 8)
            } keyframes: { _ in
                MoveKeyframe(0)
                SpringKeyframe(1, duration: 0.3, spring: .smooth(duration: 0.28))
            }
        }
    }
}

/// The background of a panel, for -1 (light) to 1 (dark) in the settings. Light is cream, like the paper of the logo.
/// The ends keep the text readable in both appearances.
struct Surface {
    /// How much of the glass behind it is covered, where there is text of every kind.
    static let opacity = 0.86
    /// Beside the content, with little text that is all in `ink`.
    static let side = 0.6
    /// What the glass itself makes of a white page behind a dark panel, and of a black one behind a light panel.
    static func glass(dark: Bool) -> Double { dark ? 0.53 : 0.59 }
    let red, green, blue: Double

    init(depth: Double, dark: Bool) {
        let (lightest, usual, darkest): (UInt32, UInt32, UInt32) = dark ? (0x2A2A2C, 0x18181A, 0x0E0E0F) : (0xFFFDF6, 0xFBF6E9, 0xEFE8D6)
        let end = depth > 0 ? darkest : lightest, share = min(1, abs(depth))
        func mix(_ shift: UInt32) -> Double {
            (Double(usual >> shift & 255) * (1 - share) + Double(end >> shift & 255) * share) / 255
        }
        (red, green, blue) = (mix(16), mix(8), mix(0))
    }

    func color(_ opacity: Double = Self.opacity) -> Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity) }
}

private struct PanelGlass: ViewModifier {
    let depth: Double
    let cover: Double
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        content
            .themed()
            .background {
                // Keep the panel material behind the content so the player has its own glass surface.
                shape.fill(Surface(depth: depth, dark: scheme == .dark).color(cover))
                    .glassEffect(.regular, in: shape)
            }
            // The glass of an active window has a shadow of its own, which the edges of the window would cut off square.
            .clipShape(shape)
    }
}

/// The content of a window with side panels: a sheet that lies on the window's glass and leaves it bare beside itself.
private struct ContentSheet: ViewModifier {
    let depth: Double
    let leading: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let radius: CGFloat = leading ? 18 : 0
        let shape = UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius, style: .continuous)
        // Together with what the window covers already.
        let cover = 1 - (1 - 0.94) / (1 - Surface.side)
        content
            .clipShape(shape)
            .background {
                shape.fill(Surface(depth: depth, dark: scheme == .dark).color(cover))
                    .overlay { shape.strokeBorder(Color.white.opacity(scheme == .dark ? 0.07 : 0.55), lineWidth: 0.75) }
                    .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.1), radius: 7)
            }
    }
}

/// What scrolls below a header fades out before it reaches the title.
struct HeaderFade: View {
    let depth: Double
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let surface = Surface(depth: depth, dark: scheme == .dark)
        LinearGradient(stops: [.init(color: surface.color(0.97), location: 0), .init(color: surface.color(0.9), location: 0.62), .init(color: surface.color(0), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .padding(.bottom, -16)
            .allowsHitTesting(false)
    }
}

/// A control, or a few that belong together, on a piece of glass of their own.
private struct ControlGlass<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.glassEffect(.regular.interactive(interactive && isEnabled && !Motion.reduced), in: shape)
    }
}

/// Follows its content's height step by step, so that the window around it does too.
struct Growing<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var height: CGFloat?

    var body: some View {
        ZStack(alignment: .top) {
            // Keeps the place, so that what is taken away can fade where it was.
            Color.clear.frame(height: 0)
            content
        }
        .fixedSize(horizontal: false, vertical: true)
        // What has a motion of its own still travels with the rest.
        .geometryGroup()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { now in
            // What is there from the start doesn't unfold.
            if height == nil { height = now } else { Motion.run { height = now } }
        }
        .modifier(PanelReveal(height: height ?? -1))
    }
}

/// Rows that belong together, with lines between them.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color.ink.opacity(0.05), in: .rect(cornerRadius: 14))
            .clipShape(.rect(cornerRadius: 14))
    }
}

/// Lines up what it holds, and goes on in the next line when one is full.
struct Flow: Layout {
    var spacing: CGFloat = 6

    private func places(_ views: Subviews, width: CGFloat) -> (size: CGSize, points: [CGPoint]) {
        var points = [CGPoint](), x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in views {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width { (x, y, line) = (0, y + line + spacing, 0) }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + line), points)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(subviews, width: proposal.width ?? .infinity).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, places(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

struct CardDivider: View {
    var inset: CGFloat = 14
    @Environment(\.displayScale) private var scale

    var body: some View {
        // One pixel. Half a point falls between two of them on an ordinary display.
        Rectangle().fill(Color.ink.opacity(0.08)).frame(height: 1 / scale).padding(.leading, inset)
    }
}

/// The edge of a side panel. Dragging it changes the width, a double click brings the usual one back.
struct WidthHandle: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    let usual: Double
    /// The panel is on the left, so it grows to the right.
    var leading = true
    let label: String
    @State private var start: Double?
    @State private var hover = false

    var body: some View {
        Color.clear
            .frame(width: 11)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay {
                Capsule().fill(Color.ink.opacity(start != nil ? 0.5 : 0.28))
                    .frame(width: 4, height: start != nil ? 44 : 34)
                    .opacity(hover || start != nil ? 1 : 0)
                    .moves(Motion.hover, with: hover)
                    .moves(Motion.press, with: start != nil)
                    .allowsHitTesting(false)
            }
            .pointerStyle(.columnResize)
            .onHover { hover = $0 }
            .onTapGesture(count: 2) { Motion.run { width = usual } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = start ?? width
                    if start == nil { start = from }
                    width = limited(from + (leading ? 1 : -1) * drag.translation.width)
                }
                .onEnded { _ in start = nil })
            .help(L("拖动调整宽度，双击恢复"))
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue("\(Int(width))")
            .accessibilityAdjustableAction { width = limited(width + ($0 == .increment ? 20 : -20)) }
    }

    private func limited(_ value: Double) -> Double { min(range.upperBound, max(range.lowerBound, value.rounded())) }
}

extension View {
    func panelGlass(depth: Double, cover: Double = Surface.opacity) -> some View { modifier(PanelGlass(depth: depth, cover: cover)) }
    func contentSheet(depth: Double, leading: Bool = true) -> some View { modifier(ContentSheet(depth: depth, leading: leading)) }
    func controlGlass(in shape: some Shape = .capsule, interactive: Bool = true) -> some View { modifier(ControlGlass(shape: shape, interactive: interactive)) }
    func arrives(with value: some Equatable) -> some View { modifier(Arrive(value: value)) }

    /// Beside the content the desktop shines through, so what is less important is thinner ink instead of a fixed grey.
    func onGlass() -> some View { foregroundStyle(Color.ink, Color.ink.opacity(0.76), Color.ink.opacity(0.7)) }

    /// `.primary`, `.secondary` and `.tertiary` become chalk or charcoal.
    func themed() -> some View { font(TrackFont.body).foregroundStyle(.ink, .inkSecondary, .inkMuted) }

    func rowInk(chosen: RowEdges?) -> some View { modifier(RowInk(chosen: chosen)) }
}

extension Text {
    /// The system only looks at the first of a view's colors for `.secondary` on a text itself, and fades that one.
    /// Applied around the text, it is the one that `themed()` or `onGlass()` has set.
    func foregroundStyle(_ style: HierarchicalShapeStyle) -> some View { modifier(Shade(style: style)) }
}

private struct Shade: ViewModifier {
    let style: HierarchicalShapeStyle
    func body(content: Content) -> some View { content.foregroundStyle(style) }
}

/// Cuts off what is not out yet, but leaves the edge of glass at the top and the sides whole.
private struct Drawer: Shape {
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX - 12, y: rect.minY - 6, width: rect.width + 24, height: rect.height + (rect.height > 0 ? 6 : 0)))
    }
}

// Interpolate the layout itself so the host panel measures every intermediate height.
struct PanelReveal: ViewModifier, Animatable {
    var height: CGFloat
    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(height: height < 0 ? nil : height.rounded(), alignment: .top).clipShape(Drawer())
    }
}
