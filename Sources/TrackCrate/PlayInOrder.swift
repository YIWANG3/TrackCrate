import AppKit

/// A list that is played down to its end: three lines, the last one an arrow. Music apps show it for playing in order,
/// and the system has no symbol for it. Lines and arrowhead are those of its shuffle and repeat symbols.
enum PlayInOrder {
    static func image(size: CGFloat) -> NSImage {
        let scale = size / 17
        let image = NSImage(size: NSSize(width: size, height: 14 * scale), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: scale, y: scale)
            context.addPath(shape)
            // A menu shows the image as it is drawn here, black on light and white on dark. Elsewhere it is a template.
            context.setFillColor(NSColor.textColor.cgColor)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        // The color differs between light and dark.
        image.cacheMode = .never
        return image
    }

    /// On 17 by 14 points, where every line has its middle on a row of pixels.
    private static let shape: CGPath = {
        let lines = CGMutablePath()
        for (row, end) in [(2.5, 14.8), (6.5, 14.8), (10.5, 11.5)] {
            lines.move(to: CGPoint(x: 2.2, y: row))
            lines.addLine(to: CGPoint(x: end, y: row))
        }
        let head = CGMutablePath()
        head.addLines(between: [CGPoint(x: 11.3, y: 8.4), CGPoint(x: 14.9, y: 10.5), CGPoint(x: 11.3, y: 12.6)])
        head.closeSubpath()
        return lines.copy(strokingWithWidth: 1.3, lineCap: .round, lineJoin: .round, miterLimit: 10)
            .union(head).union(head.copy(strokingWithWidth: 0.8, lineCap: .round, lineJoin: .round, miterLimit: 10))
    }()
}
