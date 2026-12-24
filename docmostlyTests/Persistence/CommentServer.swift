import Foundation
@testable import docmostly

/// Stores comments like the server does. It can take one without answering, lose the request, or refuse it.
actor CommentServer {
    struct Comment {
        let id: String
        let text: String
        let json: String
    }

    private(set) var comments: [Comment] = []
    private(set) var requestedPaths: [String] = []
    private var lostAnswers: [CommentDeliveryTests.LostAnswer]
    private var droppedRequestCount: Int
    private var isRefusing = false
    /// The paragraphs of the page the comments belong to.
    private let paragraphs: [String]

    init(
        lostAnswers: [CommentDeliveryTests.LostAnswer] = [],
        droppedRequestCount: Int = 0,
        paragraphs: [String] = []
    ) {
        self.lostAnswers = lostAnswers
        self.droppedRequestCount = droppedRequestCount
        self.paragraphs = paragraphs
    }

    func refuseComments(_ isRefusing: Bool) {
        self.isRefusing = isRefusing
    }

    func insert(
        text: String,
        content: String? = nil,
        createdAt: String = Date.now.formatted(.iso8601),
        type: String = "page",
        selection: String? = nil
    ) {
        var parameters = ["content": content ?? CommentBody(plainText: text).jsonString, "type": type]
        parameters["selection"] = selection
        store(parameters, createdAt: createdAt)
    }

    func respond(to request: ScriptedHTTPRequest) throws -> ScriptedHTTPResponse {
        requestedPaths.append(request.path)
        switch request.path {
        case "/api/comments":
            return .list(comments.map(\.json))
        case "/api/pages/info":
            let content = paragraphs.map { text in
                #"{"type":"paragraph","content":[{"type":"text","text":"\#(text)"}]}"#
            }.joined(separator: ",")
            return .json("""
            {"id":"page-1","slugId":"page-1","title":"Page","spaceId":"space-1",
             "content":{"type":"doc","content":[\(content)]}}
            """)
        case "/api/comments/create":
            guard isRefusing == false else { return .status(403) }
            if droppedRequestCount > 0 {
                droppedRequestCount -= 1
                throw URLError(.timedOut)
            }
            store(request.parameters, createdAt: Date.now.formatted(.iso8601))
            guard lostAnswers.isEmpty else { return try lostAnswers.removeFirst().response() }
            return .json(comments[comments.count - 1].json)
        default:
            return .status(403)
        }
    }

    private func store(_ parameters: [String: String], createdAt: String) {
        let id = "comment-\(comments.count + 1)"
        let content = parameters["content"] ?? "null"
        // The server keeps only the start of a long selection.
        let selection = parameters["selection"].map { "\"\($0.prefix(250))\"" } ?? "null"
        let parentID = parameters["parentCommentId"].map { "\"\($0)\"" } ?? "null"
        let json = """
        {"id":"\(id)","content":\(content),"type":"\(parameters["type"] ?? "page")","creatorId":"user-1",
         "pageId":"page-1","selection":\(selection),"parentCommentId":\(parentID),"createdAt":"\(createdAt)"}
        """
        comments.append(Comment(id: id, text: CommentBody(jsonString: content)?.plainText ?? "", json: json))
    }
}
