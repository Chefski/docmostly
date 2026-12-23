import CoreGraphics
import Foundation

/// The page images decoded most recently, kept only for the signed-in session.
///
/// `NSCache` also drops images when memory runs low.
@MainActor
final class NativeEditorImageCache {
    static let maximumBytes = 64 * 1024 * 1024

    private let images = NSCache<NSString, CGImage>()

    init() {
        images.totalCostLimit = Self.maximumBytes
    }

    func image(for request: NativeEditorImageRequest) -> CGImage? {
        images.object(forKey: request.cacheKey)
    }

    func insert(_ image: CGImage, for request: NativeEditorImageRequest) {
        images.setObject(image, forKey: request.cacheKey, cost: image.bytesPerRow * image.height)
    }

    func removeAll() {
        images.removeAllObjects()
    }
}

/// An image to load for a page, and how many pixels wide it is shown.
nonisolated struct NativeEditorImageRequest: Hashable, Sendable {
    /// Widths are rounded up to one of these, so resizing a window does not load an image again and again.
    static let pixelWidths = [1280, 2048, 4096]

    let url: URL
    let pixelWidth: Int

    init(url: URL, displayWidth: CGFloat, displayScale: CGFloat) {
        self.url = url
        let neededWidth = Int((displayWidth * displayScale).rounded(.up))
        pixelWidth = Self.pixelWidths.first { $0 >= neededWidth } ?? Self.pixelWidths[Self.pixelWidths.count - 1]
    }

    fileprivate var cacheKey: NSString {
        "\(pixelWidth) \(url.absoluteString)" as NSString
    }
}
