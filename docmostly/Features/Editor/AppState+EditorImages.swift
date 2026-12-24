import CoreGraphics
import Foundation

extension AppState {
    /// Loads an image from the signed-in server with the session's cookies.
    ///
    /// The cookie jar only returns cookies that belong to the image's host. Pages still have to check the origin with
    /// `NativeEditorWebURLPolicy.documentResourceURL` first, so a page cannot make the app contact another server.
    func loadEditorImage(_ request: NativeEditorImageRequest) async throws -> CGImage {
        if let image = editorImageCache.image(for: request) {
            return image
        }

        let generation = sessionGeneration
        let data = try await loadAuthenticatedImageData(from: request.url)
        guard let image = await NativeEditorImageDecoder.decode(data, pixelWidth: request.pixelWidth) else {
            throw APIError.decodingFailed("This image format is not supported.")
        }
        guard generation == sessionGeneration else { throw CancellationError() }

        editorImageCache.insert(image, for: request)
        return image
    }
}
