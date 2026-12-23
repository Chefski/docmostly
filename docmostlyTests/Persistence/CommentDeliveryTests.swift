import Foundation
import Testing
@testable import docmostly

/// A comment whose answer never arrived must reach the server exactly once.
@MainActor
struct CommentDeliveryTests {
    /// Ways in which the server can take a comment without the app learning about it.
    nonisolated enum LostAnswer: CaseIterable, Sendable {
        case timeout, connectionLost, badGateway, unreadableAnswer

        func response() throws -> ScriptedHTTPResponse {
            switch self {
            case .timeout: throw URLError(.timedOut)
            case .connectionLost: throw URLError(.networkConnectionLost)
            case .badGateway: .status(502)
            case .unreadableAnswer: .json(#"{"unexpected":true}"#)
            }
        }
    }

    @Test(arguments: LostAnswer.allCases)
    func aCommentPostedOnlineIsNotPostedAgain(lostAnswer: LostAnswer) async throws {
        let server = CommentServer(lostAnswers: [lostAnswer])
        let harness = SessionTestHarness { try await server.respond(to: $0) }
        try await harness.signIn()

        let queued = try await harness.appState.addPageComment(pageId: "page-1", text: "Ship it")
        #expect(queued.isLocallyQueued)
        await harness.replay()

        #expect(await server.comments.map(\.text) == ["Ship it"])
        #expect(try await harness.pendingChanges().isEmpty)
        #expect(harness.appState.pageCommentsByID["page-1"]?.map(\.id) == ["comment-1"])
    }

    @Test(arguments: LostAnswer.allCases)
    func aReplayedCommentIsNotPostedAgainEvenAfterARelaunch(lostAnswer: LostAnswer) async throws {
        let server = CommentServer(lostAnswers: [lostAnswer])
        let harness = SessionTestHarness { try await server.respond(to: $0) }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.comment(1, "Ship it"))
        await harness.replay()
        #expect(try await harness.pendingChanges().count == 1)

        let relaunched = SessionTestHarness(container: harness.container) { try await server.respond(to: $0) }
        try await relaunched.signIn()
        if let change = relaunched.appState.unsentOfflineChanges.first {
            try await relaunched.appState.retryUnsentChange(id: change.id)
        } else {
            await relaunched.replay()
        }

        #expect(await server.comments.map(\.text) == ["Ship it"])
        #expect(try await relaunched.pendingChanges().isEmpty)
    }

    @Test func aCommentThatNeverArrivedIsPosted() async throws {
        let server = CommentServer(droppedRequestCount: 1)
        let harness = SessionTestHarness { try await server.respond(to: $0) }
        try await harness.signIn()

        _ = try await harness.appState.addPageComment(pageId: "page-1", text: "Ship it")
        await harness.replay()

        #expect(await server.comments.map(\.text) == ["Ship it"])
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func anOlderCommentWithTheSameTextDoesNotStandInForALostOne() async throws {
        let server = CommentServer(droppedRequestCount: 1)
        await server.insert(text: "+1", createdAt: "2020-01-01T00:00:00.000Z")
        let harness = SessionTestHarness { try await server.respond(to: $0) }
        try await harness.signIn()

        // The comments of this page were never loaded, so the older one is not known on this device.
        _ = try await harness.appState.addPageComment(pageId: "page-1", text: "+1")
        await harness.replay()

        #expect(await server.comments.map(\.text) == ["+1", "+1"])
    }

    @Test func twoQueuedCommentsWithTheSameTextAreBothPosted() async throws {
        let server = CommentServer(lostAnswers: [.timeout, .timeout])
        let harness = SessionTestHarness { try await server.respond(to: $0) }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.comment(1, "+1"))
        try await harness.appState.queueOfflineMutation(Self.comment(2, "+1"))

        for _ in 0..<4 {
            if let change = harness.appState.unsentOfflineChanges.first {
                try await harness.appState.retryUnsentChange(id: change.id)
            } else {
                await harness.replay()
            }
        }

        #expect(await server.comments.map(\.text) == ["+1", "+1"])
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func aReplyThatIsSentAgainIsPostedOnce() async throws {
        let server = CommentServer(lostAnswers: [.timeout])
        let harness = SessionTestHarness { try await server.respond(to: $0) }
        try await harness.signIn()

        await #expect(throws: (any Error).self) {
            try await harness.appState.addCommentReply(pageId: "page-1", parentCommentId: "parent", text: "Agreed")
        }
        let reply = try await harness.appState.addCommentReply(
            pageId: "page-1",
            parentCommentId: "parent",
            text: "Agreed"
        )

        #expect(reply.id == "comment-1")
        #expect(await server.comments.map(\.text) == ["Agreed"])
    }

    @Test func aDeliveredInlineCommentStillReplacesItsLocalID() async throws {
        let server = CommentServer(lostAnswers: [.timeout])
        let harness = SessionTestHarness { try await server.respond(to: $0) }
        try await harness.signIn()
        let longSelection = String(repeating: "selected ", count: 60)
        let queued = try await harness.appState.addInlineComment(
            pageId: "page-1", text: "Reword", selectedText: longSelection
        )
        let markedDocument = ProseMirrorDocument(content: [
            ProseMirrorNode(type: "paragraph", content: [
                ProseMirrorNode(
                    type: "text",
                    marks: [ProseMirrorMark(type: "comment", attrs: ["commentId": .string(queued.id)])],
                    text: "Marked"
                )
            ])
        ])
        try await harness.appState.queueOfflineMutation(
            .updatePage(pageId: "page-1", title: "Page", document: markedDocument)
        )

        await harness.replay()

        #expect(await server.comments.count == 1)
        guard case .updatePage(_, _, let document, _, _)? = try await harness.pendingChanges().first else {
            Issue.record("Expected the page update to stay queued without a document store")
            return
        }
        #expect(document.content.first?.content?.first?.marks?.first?.attrs?["commentId"] == .string("comment-1"))
    }

    @Test func aCommentWrittenWhenTheSessionExpiresWaitsForTheNextSignIn() async throws {
        let harness = SessionTestHarness { _ in .status(401) }
        try await harness.signIn()

        await #expect(throws: APIError.httpStatus(401, nil)) {
            try await harness.appState.addPageComment(pageId: "page-1", text: "Do not lose this")
        }

        #expect(harness.appState.phase == .unauthenticated)
        #expect(try harness.queue.pending(scope: harness.scope()).compactMap(\.payload.pageID) == ["page-1"])
    }

    @Test func aCommentStillInFlightAtLogoutBelongsToItsAuthor() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            guard request.path == "/api/comments/create" else { return .empty }
            await gate.pass()
            throw URLError(.timedOut)
        }
        try await harness.signIn()
        let post = Task { try await harness.appState.addPageComment(pageId: "page-1", text: "Mine") }
        await gate.waitForArrivals()

        await harness.appState.logout()
        try await harness.signIn(userID: "user-2")
        await gate.open()

        await #expect(throws: CancellationError.self) { try await post.value }
        #expect(harness.appState.pageCommentsByID.isEmpty)
        #expect(try await harness.pendingChanges(userID: "user-2").isEmpty)
        let queued = try harness.queue.pending(scope: harness.scope())
        #expect(queued.count == 1)
        #expect(queued.first?.deliveryCheck != nil)
    }

    private static func comment(_ number: Int, _ text: String) -> OfflineMutationPayload {
        .createComment(
            localId: "offline-comment-\(number)",
            pageId: "page-1",
            content: CommentBody(plainText: text).jsonString,
            plainText: text,
            type: .page,
            selection: nil,
            yjsSelection: nil
        )
    }
}

/// Stores comments like the server does, and can take one without answering or lose the request.
private actor CommentServer {
    struct Comment {
        let id: String
        let text: String
        let json: String
    }

    private(set) var comments: [Comment] = []
    private var lostAnswers: [CommentDeliveryTests.LostAnswer]
    private var droppedRequestCount: Int

    init(lostAnswers: [CommentDeliveryTests.LostAnswer] = [], droppedRequestCount: Int = 0) {
        self.lostAnswers = lostAnswers
        self.droppedRequestCount = droppedRequestCount
    }

    func insert(text: String, createdAt: String) {
        store(["content": CommentBody(plainText: text).jsonString], createdAt: createdAt)
    }

    func respond(to request: ScriptedHTTPRequest) throws -> ScriptedHTTPResponse {
        switch request.path {
        case "/api/comments":
            return .list(comments.map(\.json))
        case "/api/comments/create":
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
