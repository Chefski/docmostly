import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import docmostly

@MainActor
struct NativeEditorImageLoadingTests {
    private static let imageURL = SessionTestHarness.baseURL.appending(path: "api/files/image-1/photo.png")

    @Test func imagesLoadWithTheSessionCookieAndOnlyOnce() async throws {
        let png = try pngData(width: 40, height: 20)
        let harness = SessionTestHarness { _ in ScriptedHTTPResponse(data: png) }
        try await harness.signIn()

        let image = try await harness.appState.loadEditorImage(request())
        _ = try await harness.appState.loadEditorImage(request())

        #expect(image.width == 40)
        let requests = await harness.loader.requests
        #expect(requests.map(\.path) == ["/api/files/image-1/photo.png"])
        #expect(requests.first?.cookieHeader?.contains("authToken=user-1-token") == true)
    }

    @Test func signingOutOrSwitchingAccountsForgetsImages() async throws {
        let png = try pngData(width: 40, height: 20)
        let harness = SessionTestHarness { _ in ScriptedHTTPResponse(data: png) }
        try await harness.signIn()
        let appState = harness.appState

        _ = try await appState.loadEditorImage(request())
        #expect(appState.editorImageCache.image(for: request()) != nil)
        appState.endSession()
        #expect(appState.editorImageCache.image(for: request()) == nil)

        try await harness.signIn(userID: "user-2")
        _ = try await appState.loadEditorImage(request())
        appState.startSession(for: try harness.user("user-3"))
        #expect(appState.editorImageCache.image(for: request()) == nil)
    }

    @Test func anImageThatArrivesAfterSigningOutIsNotKept() async throws {
        let png = try pngData(width: 40, height: 20)
        let gate = RequestGate()
        let harness = SessionTestHarness { _ in
            await gate.pass()
            return ScriptedHTTPResponse(data: png)
        }
        try await harness.signIn()
        let appState = harness.appState
        let request = request()

        let load = Task { try await appState.loadEditorImage(request) }
        await gate.waitForArrivals()
        appState.endSession()
        await gate.open()

        await #expect(throws: CancellationError.self) { try await load.value }
        #expect(appState.editorImageCache.image(for: request) == nil)
    }

    @Test func dataThatIsNotAnImageFails() async throws {
        let harness = SessionTestHarness { _ in ScriptedHTTPResponse(data: Data("<svg/>".utf8)) }
        try await harness.signIn()

        await #expect(throws: APIError.self) { try await harness.appState.loadEditorImage(request()) }
    }

    @Test func largeImagesAreDecodedAtTheWidthTheyAreShown() async throws {
        let data = try pngData(width: 3000, height: 1500)

        let image = try #require(await NativeEditorImageDecoder.decode(data, pixelWidth: 1280))

        #expect(image.width == 1280)
        #expect(image.height == 640)
    }

    @Test func decodingNeverEnlargesAndLimitsHugeImages() {
        #expect(NativeEditorImageDecoder.scale(for: CGSize(width: 100, height: 50), pixelWidth: 1280) == 1)
        #expect(NativeEditorImageDecoder.scale(for: CGSize(width: 2560, height: 100), pixelWidth: 1280) == 0.5)

        let tall = CGSize(width: 1000, height: 40000)
        let tallScale = NativeEditorImageDecoder.scale(for: tall, pixelWidth: 1280)
        #expect(tall.height * tallScale <= NativeEditorImageDecoder.maximumSide)

        let huge = CGSize(width: 8000, height: 8000)
        let hugeScale = NativeEditorImageDecoder.scale(for: huge, pixelWidth: 8000)
        #expect(huge.width * huge.height * hugeScale * hugeScale <= NativeEditorImageDecoder.maximumPixelCount + 1)
    }

    @Test func requestsRoundWidthsUpSoResizingReusesImages() {
        func pixelWidth(_ displayWidth: CGFloat, scale: CGFloat) -> Int {
            NativeEditorImageRequest(url: Self.imageURL, displayWidth: displayWidth, displayScale: scale).pixelWidth
        }

        #expect(pixelWidth(361, scale: 3) == 1280)
        #expect(pixelWidth(640, scale: 2) == 1280)
        #expect(pixelWidth(641, scale: 2) == 2048)
        #expect(pixelWidth(5000, scale: 2) == 4096)
    }

    @Test func storedWidthsAreMeasuredAgainstTheOfferedWidth() {
        func resolved(_ width: String?) -> CGFloat {
            NativeEditorMediaWidthLayout.resolvedWidth(width, availableWidth: 800)
        }

        #expect(resolved(nil) == 800)
        #expect(resolved(" ") == 800)
        #expect(resolved("50%") == 400)
        #expect(resolved("250%") == 800)
        #expect(resolved("320") == 320)
        #expect(resolved("1400") == 800)
        #expect(resolved("10") == 44)
        #expect(resolved("auto") == 800)
    }

    private func request() -> NativeEditorImageRequest {
        NativeEditorImageRequest(url: Self.imageURL, displayWidth: 361, displayScale: 3)
    }

    private func pngData(width: Int, height: Int) throws -> Data {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let type = UTType.png.identifier as CFString
        let destination = try #require(CGImageDestinationCreateWithData(data, type, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
