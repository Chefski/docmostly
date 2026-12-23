import Foundation
import Testing
@testable import docmostly

struct HTTPResponseCollectionTests {
    private let session = DocmostURLSessionFactory.makeAPIURLSession()

    @MainActor
    @Test func responsesAreCollectedAndDecodedWithoutTheMainActor() {
        let finished = DispatchSemaphore(value: 0)
        Task.detached {
            let body = ScriptedHTTPResponse.user("user-1").data
            let server = try await LoopbackHTTPServer { _ in [LoopbackHTTPServer.head(), .send(body)] }
            let client = DocmostAPIClient(baseURL: try server.url("/"))
            let response: CurrentUserResponse = try await client.send(.currentUser)
            if response.user.id == "user-1" {
                finished.signal()
            }
        }

        // The main thread is blocked here, so a request that needs the main actor can never finish.
        #expect(finished.wait(timeout: .now() + 30) == .success)
    }

    @Test func collectsABodyThatArrivesInChunksWithoutALength() async throws {
        let chunks = (0..<20).map { Data(repeating: UInt8($0), count: 10_000) }
        let server = try await LoopbackHTTPServer { _ in
            [LoopbackHTTPServer.head()] + chunks.map { .send($0) }
        }

        let (data, response) = try await session.data(for: URLRequest(url: server.url("/")))

        #expect(data == chunks.reduce(Data(), +))
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
    }

    @Test func rejectsABodyThatOutgrowsTheLimitWithoutALength() async throws {
        // The server never finishes, so this only returns if the limit is enforced while the body arrives.
        let server = try await LoopbackHTTPServer { _ in
            [LoopbackHTTPServer.head(), .send(Data(count: 5_000)), .send(Data(count: 6_000)), .stall]
        }

        await #expect(throws: APIError.responseTooLarge) {
            try await session.data(for: URLRequest(url: server.url("/")), maximumBytes: 10_000)
        }
    }

    @Test func acceptsABodyExactlyAtTheLimit() async throws {
        let server = try await LoopbackHTTPServer { _ in
            [LoopbackHTTPServer.head(), .send(Data(count: 10_000))]
        }

        let (data, _) = try await session.data(for: URLRequest(url: server.url("/")), maximumBytes: 10_000)

        #expect(data.count == 10_000)
    }

    @Test func rejectsAnOversizedContentLengthBeforeTheBodyArrives() async throws {
        let server = try await LoopbackHTTPServer { _ in
            [LoopbackHTTPServer.head(headers: ["Content-Length: 10001"]), .send(Data(count: 1)), .stall]
        }

        await #expect(throws: APIError.responseTooLarge) {
            try await session.data(for: URLRequest(url: server.url("/")), maximumBytes: 10_000)
        }
    }

    @Test func cancellingTheTaskStopsAnUnfinishedResponse() async throws {
        let server = try await LoopbackHTTPServer { _ in
            [LoopbackHTTPServer.head(headers: ["Content-Length: 100"]), .send(Data(count: 10)), .stall]
        }
        let request = URLRequest(url: try server.url("/"))
        let load = Task { try await session.data(for: request) }
        await server.waitUntilStalled()

        load.cancel()

        let error = await #expect(throws: URLError.self) { try await load.value }
        #expect(error?.code == .cancelled)
    }

    @Test func alreadyCancelledTaskDoesNotLoad() async throws {
        let server = try await LoopbackHTTPServer { _ in [.stall] }
        let request = URLRequest(url: try server.url("/"))
        let gate = AsyncStream<Void>.makeStream()
        let load = Task {
            for await _ in gate.stream {}
            return try await session.data(for: request)
        }

        load.cancel()

        let error = await #expect(throws: URLError.self) { try await load.value }
        #expect(error?.code == .cancelled)
        #expect(server.requestedPaths.isEmpty)
    }

    @Test func redirectToAnotherOriginIsNotFollowed() async throws {
        let other = try await LoopbackHTTPServer { _ in [LoopbackHTTPServer.head(headers: ["Content-Length: 0"])] }
        let location = try other.url("/capture")
        let server = try await LoopbackHTTPServer { _ in
            [LoopbackHTTPServer.head("302 Found", headers: ["Location: \(location)", "Content-Length: 0"])]
        }

        let (_, response) = try await session.data(for: URLRequest(url: server.url("/start")))

        #expect((response as? HTTPURLResponse)?.statusCode == 302)
        #expect(other.requestedPaths.isEmpty)
    }

    @Test func redirectWithinTheOriginIsFollowed() async throws {
        let server = try await LoopbackHTTPServer { path in
            path == "/start"
                ? [LoopbackHTTPServer.head("302 Found", headers: ["Location: /end", "Content-Length: 0"])]
                : [LoopbackHTTPServer.head(headers: ["Content-Length: 2"]), .send(Data("ok".utf8))]
        }

        let (data, _) = try await session.data(for: URLRequest(url: server.url("/start")))

        #expect(data == Data("ok".utf8))
        #expect(server.requestedPaths == ["/start", "/end"])
    }

    @Test func uploadResponsesAreCollectedAndGuardedToo() async throws {
        let other = try await LoopbackHTTPServer { _ in [LoopbackHTTPServer.head(headers: ["Content-Length: 0"])] }
        let location = try other.url("/capture")
        let server = try await LoopbackHTTPServer { path in
            path == "/redirect"
                ? [LoopbackHTTPServer.head("307 Temporary Redirect", headers: [
                    "Location: \(location)", "Content-Length: 0"
                ])]
                : [LoopbackHTTPServer.head(headers: ["Content-Length: 2"]), .send(Data("ok".utf8))]
        }
        let fileURL = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        try Data("upload".utf8).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var request = URLRequest(url: try server.url("/upload"))
        request.httpMethod = "POST"
        #expect(try await session.upload(for: request, fromFile: fileURL).0 == Data("ok".utf8))

        request.url = try server.url("/redirect")
        let (_, response) = try await session.upload(for: request, fromFile: fileURL)
        #expect((response as? HTTPURLResponse)?.statusCode == 307)
        #expect(other.requestedPaths.isEmpty)
    }

    @Test func requestTimeoutOverridesTheSessionDefault() async throws {
        let server = try await LoopbackHTTPServer { _ in [.stall] }
        var request = URLRequest(url: try server.url("/"))
        request.timeoutInterval = 0.1

        let error = await #expect(throws: URLError.self) { try await session.data(for: request) }
        #expect(error?.code == .timedOut)
    }
}
