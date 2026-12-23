import Foundation
@testable import docmostly

/// Answers page tree requests from pages held in memory. A request can be held at a gate or made to fail.
actor PageTreeServer {
    struct Page: Sendable {
        let id: String
        var parentID: String?
        var spaceID = "space-1"
        var position = "a0"
        var title: String?
    }

    private var pages: [Page]
    private var gates: [String: RequestGate] = [:]
    private var failures: [String: Int] = [:]

    init(_ pages: [Page]) {
        self.pages = pages
    }

    /// Holds requests for a path, or for the subpages of one page or space when `id` is set.
    ///
    /// The answer is prepared before the request is held, like a response that left the server in time.
    func hold(_ path: String, id: String = "", at gate: RequestGate) {
        gates[path + id] = gate
    }

    func fail(_ path: String, id: String = "", status: Int?) {
        failures[path + id] = status
    }

    func add(_ page: Page) {
        pages.append(page)
    }

    func respond(to request: ScriptedHTTPRequest) async -> ScriptedHTTPResponse {
        let path = request.path.replacing("/api/pages/", with: "")
        let id = request.parameters["pageId"] ?? request.parameters["spaceId"] ?? ""
        let response = response(path: path, id: id, request: request)
        await gates[path + id]?.pass()
        await gates[path]?.pass()
        return response
    }

    private func response(path: String, id: String, request: ScriptedHTTPRequest) -> ScriptedHTTPResponse {
        if let status = failures[path + id] ?? failures[path] {
            return .status(status)
        }
        switch path {
        case "sidebar-pages":
            let children = pages.filter { page in
                request.parameters["pageId"].map { page.parentID == $0 } ??
                    (page.parentID == nil && page.spaceID == id)
            }
            return .list(children.map(json))
        case "create":
            return .json(json(Page(
                id: "created",
                parentID: request.parameters["parentPageId"],
                spaceID: request.parameters["spaceId"] ?? "space-1",
                position: "a9"
            )))
        case "duplicate":
            return .json(json(Page(id: "copy", parentID: parentID(of: id), position: "a9")))
        case "restore":
            return .json(json(Page(id: id, parentID: parentID(of: id), position: "a9")))
        default:
            return .json("{}")
        }
    }

    private func parentID(of id: String) -> String? {
        pages.first { $0.id == id }?.parentID
    }

    private func json(_ page: Page) -> String {
        let parent = page.parentID.map { "\"\($0)\"" } ?? "null"
        let hasChildren = pages.contains { $0.parentID == page.id }
        return """
        {"id":"\(page.id)","slugId":"\(page.id)","title":"\(page.title ?? page.id)","spaceId":"\(page.spaceID)",
         "parentPageId":\(parent),"position":"\(page.position)","hasChildren":\(hasChildren)}
        """
    }
}

@MainActor
extension SessionTestHarness {
    static func signedIn(with server: PageTreeServer) async throws -> SessionTestHarness {
        let harness = SessionTestHarness { await server.respond(to: $0) }
        try await harness.signIn()
        return harness
    }

    /// The pages whose subpages were requested, or the space for its top level.
    func sidebarRequests() async -> [String] {
        await loader.requests
            .filter { $0.path.hasSuffix("sidebar-pages") }
            .compactMap { $0.parameters["pageId"] ?? $0.parameters["spaceId"] }
    }
}

/// Lets everything that is ready to run do so, to show that something else is not.
func drainReadyWork() async {
    for _ in 0..<100 {
        await Task.yield()
    }
}
