import AppKit
import Foundation

let source = try String(contentsOfFile: "docs/icons.zh-CN.md", encoding: .utf8)
let records = source.components(separatedBy: "\n").filter {
  $0.hasPrefix("| ") && $0.dropFirst(2).first?.isNumber == true
}.map { line in
  line.components(separatedBy: " | ").map {
    $0.trimmingCharacters(in: CharacterSet(charactersIn: "| `"))
  }
}
precondition(records.count == 54)
let paths = "Resources/Assets.xcassets/"
let music = Bundle(path: "/System/Applications/Music.app")!.image(forResource: "Empty_Music_Note")!
let font: (CGFloat, NSFont.Weight) -> NSFont = { NSFont.systemFont(ofSize: $0, weight: $1) }
func rgb(_ hex: Int) -> NSColor {
  .init(
    srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
    blue: CGFloat(hex & 255) / 255, alpha: 1)
}
let ink = rgb(0x19191b)
let grey = rgb(0x68696d)
let line = rgb(0xe6e6e6)
/// As the app draws them: medium lines, a fainter second layer.
func glyph(_ name: String, _ color: NSColor) -> NSImage {
  let even = ["checkmark.circle.fill", "exclamationmark.triangle", "repeat.1"].contains(name)
  let style = NSImage.SymbolConfiguration(pointSize: 19, weight: .medium)
    .applying(even ? .preferringMonochrome() : .init(hierarchicalColor: color))
  return NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(style)!
}
let symbols = Set(records[4..<51].map { $0[2] })
precondition(symbols.count == 47)
func board(_ scale: Int, file: String) throws {
  let W: CGFloat = 1344
  let H: CGFloat = 1520
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(W) * scale, pixelsHigh: Int(H) * scale, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
    bitsPerPixel: 0)!
  rep.size = NSSize(width: W, height: H)
  let g = NSGraphicsContext(bitmapImageRep: rep)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = g
  g.imageInterpolation = .high
  let cg = g.cgContext
  func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
    NSRect(x: x, y: H - y - h, width: w, height: h)
  }
  func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: NSColor, _ r: CGFloat = 0) {
    c.setFill()
    NSBezierPath(roundedRect: rect(x, y, w, h), xRadius: r, yRadius: r).fill()
  }
  func text(
    _ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight = .regular,
    _ color: NSColor = ink, _ mono: Bool = false, _ maxWidth: CGFloat = 1200
  ) {
    let f = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : font(size, weight)
    let style: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color]
    let sz = (s as NSString).size(withAttributes: style)
    if sz.width > maxWidth {
      print("overflow", s, sz.width)
      return
    }
    (s as NSString).draw(at: NSPoint(x: x, y: H - y - sz.height), withAttributes: style)
  }
  func image(_ img: NSImage, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ tint: NSColor? = nil) {
    let k = size / max(img.size.width, img.size.height)
    let w = img.size.width * k
    let h = img.size.height * k
    let frame = rect(x - w / 2, y - h / 2, w, h)
    cg.saveGState()
    cg.beginTransparencyLayer(auxiliaryInfo: nil)
    img.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
    if let tint {
      cg.setBlendMode(.sourceIn)
      cg.setFillColor(tint.cgColor)
      cg.fill(frame)
    }
    cg.endTransparencyLayer()
    cg.restoreGState()
  }
  box(0, 0, W, H, .white)
  image(NSImage(contentsOfFile: paths + "BrandMark.imageset/light.png")!, 67, 59, 52)
  text("TrackCrate", 106, 32, 29, .semibold)
  text("图标审阅", 106, 69, 15, .medium, grey)
  text("54 项    /    浅色与深色", 1111, 45, 17, .medium, grey)
  box(46, 108, W - 92, 1, ink)
  for (index, row) in records.enumerated() {
    let col = index % 3
    let num = index + 1
    let x = 46 + CGFloat(col) * 425
    let y = 120 + CGFloat(index / 3) * 74
    let name = row[2]
    if index >= 3 { box(x, y, 398, 1, line) }
    text(row[0], x, y + 28, 14, .medium, grey, true)
    for i in 0...1 {
      let xmid = x + 52 + CGFloat(i) * 46
      let ymid = y + 37
      let dark = i == 1
      box(xmid - 21, ymid - 21, 42, 42, dark ? ink : rgb(0xf4f3f1), 10)
      switch num {
      case 1:
        image(
          NSImage(
            contentsOfFile: paths + "AppIcon.appiconset/icon_" + (dark ? "dark_" : "")
              + "128x128.png")!, xmid, ymid, 40)
      case 2:
        image(
          NSImage(
            contentsOfFile: paths + "BrandMark.imageset/" + (dark ? "dark" : "light") + ".png")!,
          xmid, ymid, 30)
      case 3:
        image(music, xmid, ymid, 23, dark ? .white : ink)
      case 4:
        image(
          NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)!, xmid, ymid, 19,
          dark ? .white : ink)
      case 52...54:
        let c = [0xff5f57, 0xfebc2e, 0x28c840][num - 52]
        box(xmid - 9, ymid - 9, 18, 18, rgb(c), 9)
      default:
        let symbol = glyph(name, dark ? .white : ink)
        image(
          symbol, xmid, ymid, max(symbol.size.width, symbol.size.height),
          symbol.isTemplate ? (dark ? .white : ink) : nil)
      }
    }
    text(row[3], x + 135, y + 16, 15, .medium, ink, false, 267)
    text(name, x + 135, y + 41, name.count > 34 ? 10 : 13, .regular, grey, true, 267)
  }
  box(46, 1459, W - 92, 1, ink)
  text(
    "01–03  品牌与音乐标志       04  系统备用音符       05–51  SF Symbols 线条     52–54  macOS 窗口控件示意", 46,
    1478, 14, .regular, grey)
  text("macOS 26", 1215, 1478, 14, .regular, grey, true)
  NSGraphicsContext.restoreGraphicsState()
  try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
}
try board(1, file: ".build/ui-review/icons-preview.png")
try board(2, file: "docs/TrackCrate-Icons.png")
print(records.count, symbols.count)
