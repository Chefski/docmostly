import Foundation
import Testing
@testable import docmostly

struct RequestTimeoutTests {
    private let baseURL = URL(string: "https://docs.example.com") ?? URL.temporaryDirectory

    @Test(arguments: [Endpoint.currentUser, .spaces(), .pageInfo(pageId: "page-1", format: .json)])
    func jsonRequestsFailSoonWhenTheServerIsSilent(endpoint: Endpoint) throws {
        #expect(try endpoint.urlRequest(baseURL: baseURL).timeoutInterval == DocmostRequestTimeout.standard)
    }

    @Test(arguments: [
        Endpoint.exportPage(pageId: "page-1", format: .markdown),
        .duplicatePage(pageId: "page-1")
    ])
    func requestsWithSlowServerWorkGetMoreTime(endpoint: Endpoint) throws {
        #expect(try endpoint.urlRequest(baseURL: baseURL).timeoutInterval == DocmostRequestTimeout.transfer)
        #expect(DocmostRequestTimeout.transfer > DocmostRequestTimeout.standard)
    }

    @Test func uploadsAndImportsGetMoreTime() async throws {
        let fileURL = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        try Data("upload".utf8).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let loader = ScriptedHTTPDataLoader { _ in .empty }
        let client = DocmostAPIClient(baseURL: baseURL, loader: loader)

        _ = try? await client.uploadFile(fileURL: fileURL, pageId: "page-1")
        _ = try? await client.importPage(fileURL: fileURL, spaceId: "space-1")

        #expect(await loader.requests.map(\.timeoutInterval)
            == [DocmostRequestTimeout.transfer, DocmostRequestTimeout.transfer])
    }
}
