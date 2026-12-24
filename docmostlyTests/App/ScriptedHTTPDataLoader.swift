import Foundation
@testable import docmostly

/// Answers API requests with a closure and records what was asked.
actor ScriptedHTTPDataLoader: HTTPDataLoading {
    typealias Handler = @Sendable (ScriptedHTTPRequest) async throws -> ScriptedHTTPResponse

    private let handler: Handler
    private(set) var requests: [ScriptedHTTPRequest] = []

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    var requestedPaths: [String] {
        requests.map(\.path)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let scriptedRequest = ScriptedHTTPRequest(request)
        requests.append(scriptedRequest)

        let scriptedResponse = try await handler(scriptedRequest)
        guard let response = HTTPURLResponse(
            url: url,
            statusCode: scriptedResponse.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: scriptedResponse.headerFields
        ) else {
            throw URLError(.badServerResponse)
        }
        return (scriptedResponse.data, response)
    }

    func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> (Data, URLResponse) {
        try await data(for: request)
    }
}

nonisolated struct ScriptedHTTPRequest: Sendable {
    let path: String
    let cookieHeader: String?
    let timeoutInterval: TimeInterval
    /// Top-level string values of the JSON request body.
    let parameters: [String: String]

    init(_ request: URLRequest) {
        path = request.url?.path ?? ""
        cookieHeader = request.value(forHTTPHeaderField: "Cookie")
        timeoutInterval = request.timeoutInterval
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        parameters = body?.compactMapValues { $0 as? String } ?? [:]
    }
}

nonisolated struct ScriptedHTTPResponse: Sendable {
    var statusCode = 200
    var data = Data()
    var headerFields: [String: String] = [:]

    static let empty = ScriptedHTTPResponse()

    static func status(_ statusCode: Int) -> ScriptedHTTPResponse {
        ScriptedHTTPResponse(statusCode: statusCode)
    }

    /// Wraps `json` in the envelope the server puts around every payload.
    static func json(_ json: String, headerFields: [String: String] = [:]) -> ScriptedHTTPResponse {
        ScriptedHTTPResponse(
            data: Data(#"{"data":\#(json),"success":true,"status":200}"#.utf8),
            headerFields: headerFields
        )
    }

    static func list(_ items: [String], nextCursor: String? = nil) -> ScriptedHTTPResponse {
        let cursor = nextCursor.map { "\"\($0)\"" } ?? "null"
        return json("""
        {"items":[\(items.joined(separator: ","))],
         "meta":{"limit":100,"hasNextPage":\(nextCursor != nil),"hasPrevPage":false,
                 "nextCursor":\(cursor),"prevCursor":null}}
        """)
    }

    static func user(_ id: String, headerFields: [String: String] = [:]) -> ScriptedHTTPResponse {
        json(
            #"{"user":{"id":"\#(id)","name":"User"},"workspace":{"id":"workspace-1","name":"Docs"}}"#,
            headerFields: headerFields
        )
    }

    static func space(_ id: String) -> String {
        #"{"id":"\#(id)","name":"\#(id)","slug":"\#(id)"}"#
    }

    static func page(_ id: String, spaceID: String = "space-1", hasChildren: Bool = false) -> String {
        """
        {"id":"\(id)","slugId":"\(id)","title":"\(id)","spaceId":"\(spaceID)","hasChildren":\(hasChildren)}
        """
    }
}

/// Holds requests open until the test lets them continue, and reports when they have arrived.
/// It ignores cancellation, like a response that is already on its way.
actor RequestGate {
    private var isOpen = false
    private var arrivalCount = 0
    private var heldRequests: [CheckedContinuation<Void, Never>] = []
    private var arrivalWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func pass() async {
        arrivalCount += 1
        for waiter in arrivalWaiters where waiter.count <= arrivalCount {
            waiter.continuation.resume()
        }
        arrivalWaiters.removeAll { $0.count <= arrivalCount }
        guard isOpen == false else { return }
        await withCheckedContinuation { heldRequests.append($0) }
    }

    func waitForArrivals(_ count: Int = 1) async {
        guard arrivalCount < count else { return }
        await withCheckedContinuation { arrivalWaiters.append((count, $0)) }
    }

    func open() {
        isOpen = true
        heldRequests.forEach { $0.resume() }
        heldRequests.removeAll()
    }

    var arrivals: Int {
        arrivalCount
    }
}
