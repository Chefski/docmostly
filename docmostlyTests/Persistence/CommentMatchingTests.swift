import Foundation
import Testing
@testable import docmostly

/// When a comment on the server may stand in for one whose answer never arrived. In doubt the comment is sent again,
/// because a duplicate can be deleted and a lost comment cannot be brought back.
@MainActor
struct CommentMatchingTests {
    /// The server took the first of two equal comments and never heard of the second. Both were sent before either
    /// answer was due, so neither lists the other.
    @Test func oneServerCommentDoesNotStandInForTwo() async throws {
        let server = CommentServer()
        await server.insert(text: "+1")
        let harness = try await harness(server: server, unanswered: [
            Self.comment(1, CommentBody(plainText: "+1")), Self.comment(2, CommentBody(plainText: "+1"))
        ])

        await harness.replay()

        #expect(await server.comments.map(\.text) == ["+1", "+1"])
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func oneServerCommentDoesNotStandInForTwoAfterARelaunch() async throws {
        let server = CommentServer()
        await server.insert(text: "+1")
        let harness = try await harness(server: server, unanswered: [
            Self.comment(1, CommentBody(plainText: "+1")), Self.comment(2, CommentBody(plainText: "+1"))
        ])
        await server.refuseComments(true)
        await harness.replay()
        #expect(try await harness.pendingChanges().count == 1)

        await server.refuseComments(false)
        let relaunched = SessionTestHarness(container: harness.container) { try await server.respond(to: $0) }
        try await relaunched.signIn()
        let change = try #require(relaunched.appState.unsentOfflineChanges.first)
        try await relaunched.appState.retryUnsentChange(id: change.id)

        #expect(await server.comments.map(\.text) == ["+1", "+1"])
        #expect(try await relaunched.pendingChanges().isEmpty)
    }

    @Test func aLinkToAnotherAddressIsAnotherComment() async throws {
        let server = CommentServer()
        await server.insert(text: "docs", content: Self.link("docs", to: "https://old.example.com").jsonString)
        let harness = try await harness(server: server, unanswered: [
            Self.comment(1, Self.link("docs", to: "https://new.example.com"))
        ])

        await harness.replay()

        #expect(await server.comments.count == 2)
        #expect(await server.comments.last?.json.contains("new.example.com") == true)
    }

    @Test func attributesTheServerFillsInDoNotMakeAnotherComment() async throws {
        let server = CommentServer()
        await server.insert(text: "Ship it", content: """
        {"type":"doc","content":[{"type":"paragraph","attrs":{"textAlign":null},
         "content":[{"type":"text","text":"Ship "},{"type":"text","text":"it","marks":[]}]}]}
        """)
        let harness = try await harness(server: server, unanswered: [
            Self.comment(1, CommentBody(plainText: "Ship it"))
        ])

        await harness.replay()

        #expect(await server.comments.count == 1)
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test(arguments: [-600.0, 3_600.0])
    func aCommentFromAnotherTimeIsAnotherComment(offset: TimeInterval) async throws {
        let server = CommentServer()
        await server.insert(text: "+1", createdAt: Date.now.addingTimeInterval(offset).formatted(.iso8601))
        let harness = try await harness(server: server, unanswered: [Self.comment(1, CommentBody(plainText: "+1"))])

        await harness.replay()

        #expect(await server.comments.count == 2)
    }

    /// The server does not say where on the page an inline comment is.
    @Test func anInlineCommentOnWordsThatAppearTwiceIsSentAgain() async throws {
        let server = CommentServer(paragraphs: ["Check the total", "Then check the total again"])
        await server.insert(text: "Reword", type: "inline", selection: "the total")
        let harness = try await harness(server: server, unanswered: [
            Self.comment(1, CommentBody(plainText: "Reword"), selection: "the total")
        ])

        await harness.replay()

        #expect(await server.comments.count == 2)
    }

    @Test func anInlineCommentOnWordsThatAppearOnceIsNotSentAgain() async throws {
        let server = CommentServer(paragraphs: ["Check the total", "Then stop"])
        await server.insert(text: "Reword", type: "inline", selection: "the total")
        let harness = try await harness(server: server, unanswered: [
            Self.comment(1, CommentBody(plainText: "Reword"), selection: "the total")
        ])

        await harness.replay()

        #expect(await server.comments.count == 1)
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func aNewCommentWaitsBehindTheQueuedOnesOnItsPage() async throws {
        let server = CommentServer()
        await server.refuseComments(true)
        let harness = SessionTestHarness { try await server.respond(to: $0) }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.comment(1, CommentBody(plainText: "First")))
        await harness.replay()
        await server.refuseComments(false)

        let second = try await harness.appState.addPageComment(pageId: "page-1", text: "Second")
        await harness.appState.offlineReplayTask?.value

        #expect(await server.comments.isEmpty)
        #expect(harness.appState.pageCommentsByID["page-1"]?.map(\.content) == ["First", "Second"])
        #expect(second.content == "Second")
        // Loading the page again must not hide what is still waiting.
        #expect(try await harness.appState.loadComments(pageId: "page-1").map(\.content) == ["First", "Second"])

        let first = try #require(harness.appState.unsentOfflineChanges.first)
        try await harness.appState.retryUnsentChange(id: first.id)
        #expect(await server.comments.map(\.text) == ["First", "Second"])
        #expect(harness.appState.pageCommentsByID["page-1"]?.map(\.id) == ["comment-1", "comment-2"])
    }

    /// Signed in with comments that were sent just now and never answered.
    private func harness(
        server: CommentServer,
        unanswered payloads: [OfflineMutationPayload]
    ) async throws -> SessionTestHarness {
        let harness = SessionTestHarness { try await server.respond(to: $0) }
        for payload in payloads {
            try harness.queue.enqueue(
                payload,
                scope: harness.scope(),
                deliveryCheck: CommentDeliveryCheck(knownCommentIDs: [], sentAt: .now.addingTimeInterval(-1))
            )
        }
        try await harness.signIn()
        return harness
    }

    private static func comment(
        _ number: Int,
        _ body: CommentBody,
        selection: String? = nil
    ) -> OfflineMutationPayload {
        .createComment(
            localId: "offline-comment-\(number)",
            pageId: "page-1",
            content: body.jsonString,
            plainText: body.plainText,
            type: selection == nil ? .page : .inline,
            selection: selection,
            yjsSelection: nil
        )
    }

    private static func link(_ text: String, to address: String) -> CommentBody {
        CommentBody(document: ProseMirrorDocument(content: [
            ProseMirrorNode(type: "paragraph", content: [
                ProseMirrorNode(
                    type: "text",
                    marks: [ProseMirrorMark(type: "link", attrs: ["href": .string(address)])],
                    text: text
                )
            ])
        ]))
    }
}
