import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picture that says what to look for, such as a cover or a screenshot. The agent gets a copy of it that has
/// nothing else of the file, neither its name nor where a photo was taken.
struct CluePicture: Equatable {
    static let longest = 2000

    /// A JPEG.
    let data: Data
    /// For the chip below the input.
    let preview: CGImage

    init(at url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = Self.copy(source, longest: Self.longest),
              let preview = Self.copy(source, longest: 72), let data = Self.jpeg(image) else { throw Failure(L("打不开这张图片。")) }
        self.data = data
        self.preview = preview
    }

    static func == (one: Self, other: Self) -> Bool { one.data == other.data }

    /// Upright, on white where it is transparent.
    private static func copy(_ source: CGImageSource, longest: Int) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: longest]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(frame)
        context.draw(image, in: frame)
        return context.makeImage()
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}
