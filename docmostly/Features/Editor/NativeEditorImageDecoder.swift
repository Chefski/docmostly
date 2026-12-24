import CoreGraphics
import Foundation
import ImageIO

nonisolated enum NativeEditorImageDecoder {
    /// The largest decoded image, about 64 MB, and the longest side that the GPU can show as one texture.
    static let maximumPixelCount = 16_000_000.0
    static let maximumSide = 8192.0

    /// Decodes an image off the main actor, no larger than it is shown.
    @concurrent
    static func decode(_ data: Data, pixelWidth: Int) async -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard
            let source = CGImageSourceCreateWithData(data as CFData, options),
            let size = orientedPixelSize(of: source)
        else {
            return nil
        }

        let scale = scale(for: size, pixelWidth: pixelWidth)
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max((max(size.width, size.height) * scale).rounded(.up), 1)
        ] as [CFString: Any] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions)
    }

    /// How much to shrink an image of `size`. Never enlarges it.
    static func scale(for size: CGSize, pixelWidth: Int) -> CGFloat {
        let pixelCount = size.width * size.height
        guard pixelCount > 0 else { return 1 }
        return min(
            1,
            CGFloat(pixelWidth) / size.width,
            maximumSide / max(size.width, size.height),
            (maximumPixelCount / pixelCount).squareRoot()
        )
    }

    private static func orientedPixelSize(of source: CGImageSource) -> CGSize? {
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
            let height = properties[kCGImagePropertyPixelHeight] as? CGFloat
        else {
            return nil
        }

        // Orientations 5 to 8 turn the image on its side.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
}
