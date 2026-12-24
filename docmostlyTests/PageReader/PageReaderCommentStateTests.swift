import Foundation
import Observation
import SwiftUI
import Synchronization
import Testing
@testable import docmostly

@MainActor
struct PageReaderCommentStateTests {
    @Test func appliesUpdatedCommentWithoutChangingListOrder() throws {
        let viewModel = PageReaderViewModel()
        viewModel.comments = [
            try comment(id: "comment-1", text: "Open", resolvedAt: nil),
            try comment(id: "comment-2", text: "Needs decision", resolvedAt: nil)
        ]

        let resolvedAt = "2026-06-17T10:05:00.000Z"
        let updatedComment = try comment(id: "comment-2", text: "Needs decision", resolvedAt: resolvedAt)
        let expectedResolvedAt = try resolvedDate(resolvedAt)

        viewModel.applyUpdatedComment(updatedComment)

        #expect(viewModel.comments.map(\.id) == ["comment-1", "comment-2"])
        #expect(viewModel.comments[1].resolvedAt == expectedResolvedAt)
    }

    @Test func removesDeletedCommentByID() throws {
        let viewModel = PageReaderViewModel()
        viewModel.comments = [
            try comment(id: "comment-1", text: "Keep", resolvedAt: nil),
            try comment(id: "comment-2", text: "Delete", resolvedAt: nil),
            try comment(id: "reply-1", text: "Reply", resolvedAt: nil, parentCommentId: "comment-2")
        ]

        viewModel.removeComment(id: "comment-2")

        #expect(viewModel.comments.map(\.id) == ["comment-1"])
    }

    @Test func createdCommentIsAppendedOnce() throws {
        let viewModel = PageReaderViewModel()
        let existingComment = try comment(id: "comment-1", text: "Existing", resolvedAt: nil)
        let newComment = try comment(id: "comment-2", text: "New", resolvedAt: nil)
        viewModel.comments = [existingComment]

        viewModel.applyCreatedComment(newComment)
        viewModel.applyCreatedComment(newComment)

        #expect(viewModel.comments.map(\.id) == ["comment-1", "comment-2"])
    }

    @Test func updateForMissingCommentDoesNotInsertOutOfOrderComment() throws {
        let viewModel = PageReaderViewModel()
        let existingComment = try comment(id: "comment-1", text: "Existing", resolvedAt: nil)
        let missingComment = try comment(id: "comment-2", text: "Updated elsewhere", resolvedAt: nil)
        viewModel.comments = [existingComment]

        viewModel.applyUpdatedComment(missingComment)

        #expect(viewModel.comments.map(\.id) == ["comment-1"])
    }

    @Test func realtimeCommentUpdatedResolutionUpdatesInlineMark() async throws {
        let view = PageReaderView(pageID: "page-1")
        let block = NativeEditorBlock(
            kind: .paragraph,
            text: markedText("Marked text", commentID: "comment-1"),
            alignment: .left
        )
        let editorViewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        editorViewModel.document = NativeEditorDocument(blocks: [block])
        editorViewModel.lastSavedDocument = editorViewModel.document
        editorViewModel.resetEditingHistory()
        let resolvedComment = try comment(
            id: "comment-1",
            text: "Resolved",
            resolvedAt: "2026-06-17T10:05:00.000Z",
            type: "inline"
        )

        await view.handleRealtimeEvent(
            .commentUpdated(NativeEditorRealtimeCommentEvent(pageID: "page-1", comment: resolvedComment)),
            editorViewModel: editorViewModel
        )

        let marks = editorViewModel.document.proseMirrorDocument.content.first?.content?.first?.marks ?? []
        #expect(marks.contains(ProseMirrorMark(
            type: "comment",
            attrs: ["commentId": .string("comment-1"), "resolved": .bool(true)]
        )))
        #expect(editorViewModel.isDirty == false)
    }

    @Test func inlineCommentCreatedDoesNotTriggerDocumentSnapshotRefreshWithoutCRDTEngine() throws {
        let editorViewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        let inlineComment = try comment(id: "comment-1", text: "Inline", resolvedAt: nil, type: "inline")
        let pageComment = try comment(id: "comment-2", text: "Page", resolvedAt: nil, type: "page")

        #expect(editorViewModel.needsRemoteSnapshotRefresh(forCreatedComment: inlineComment) == false)
        #expect(editorViewModel.needsRemoteSnapshotRefresh(forCreatedComment: pageComment) == false)
    }

    @Test func inlineCommentCreatedUsesCRDTEngineWithoutSnapshotRefresh() throws {
        let editorViewModel = NativeRichEditorViewModel(
            pageID: "page-1",
            initialTitle: "Page",
            crdtDocumentEngine: CommentCreationRefreshCRDTDocumentEngine()
        )
        let inlineComment = try comment(id: "comment-1", text: "Inline", resolvedAt: nil, type: "inline")

        #expect(editorViewModel.needsRemoteSnapshotRefresh(forCreatedComment: inlineComment) == false)
    }

    @Test func commentTabsOnlyIncludeTopLevelCommentsSplitByResolution() throws {
        let viewModel = PageReaderViewModel()
        viewModel.comments = [
            try comment(id: "open-parent", text: "Open", resolvedAt: nil),
            try comment(id: "resolved-parent", text: "Resolved", resolvedAt: "2026-06-17T10:05:00.000Z"),
            try comment(id: "open-reply", text: "Reply", resolvedAt: nil, parentCommentId: "open-parent")
        ]

        #expect(viewModel.openComments.map(\.id) == ["open-parent"])
        #expect(viewModel.resolvedComments.map(\.id) == ["resolved-parent"])
        #expect(viewModel.openCommentCount == 1)
        #expect(viewModel.resolvedCommentCount == 1)
    }

    @Test func repliesAreBucketedUnderTheirParentFromFlatDocmostResponse() throws {
        let viewModel = PageReaderViewModel()
        viewModel.comments = [
            try comment(id: "parent-1", text: "Parent", resolvedAt: nil),
            try comment(id: "reply-2", text: "Second reply", resolvedAt: nil, parentCommentId: "parent-1"),
            try comment(id: "parent-2", text: "Other parent", resolvedAt: nil),
            try comment(id: "reply-1", text: "First reply", resolvedAt: nil, parentCommentId: "parent-1")
        ]

        #expect(viewModel.replies(for: "parent-1").map(\.id) == ["reply-2", "reply-1"])
        #expect(viewModel.replies(for: "parent-2").isEmpty)
    }

    @Test func replyDraftIsClearedWhenReplyIsApplied() throws {
        let viewModel = PageReaderViewModel()
        viewModel.replyDraftsByCommentID["parent-1"] = CommentComposerState(
            body: CommentBody(plainText: "Thanks")
        )
        let reply = try comment(id: "reply-1", text: "Thanks", resolvedAt: nil, parentCommentId: "parent-1")

        let postedBody = viewModel.replyDraft(for: "parent-1").body
        viewModel.applyCreatedReply(reply, parentCommentID: "parent-1", postedBody: postedBody)

        #expect(viewModel.comments.map(\.id) == ["reply-1"])
        #expect(viewModel.replyDraftsByCommentID["parent-1"]?.isEmpty == true)
    }

    @Test func creatingADraftForOneThreadDoesNotInvalidateAnother() {
        let viewModel = PageReaderViewModel()
        let isInvalidated = ObservationFlag()

        withObservationTracking {
            _ = viewModel.replyDraft(for: "thread-1")
        } onChange: {
            isInvalidated.set()
        }
        let second = viewModel.replyDraft(for: "thread-2")

        #expect(isInvalidated.isSet == false)
        #expect(viewModel.replyDraft(for: "thread-2") === second)
    }

    @Test func replySubmissionDisallowsQueuedParentsRepliesAndDuplicatePosts() throws {
        let viewModel = PageReaderViewModel()
        let parent = try comment(id: "parent-1", text: "Parent", resolvedAt: nil)
        let queuedParent = try comment(id: "offline-comment-1", text: "Queued", resolvedAt: nil)
        let reply = try comment(id: "reply-1", text: "Reply", resolvedAt: nil, parentCommentId: "parent-1")
        viewModel.replyDraftsByCommentID[parent.id] = CommentComposerState(
            body: CommentBody(plainText: "Reply")
        )
        viewModel.replyDraftsByCommentID[queuedParent.id] = CommentComposerState(
            body: CommentBody(plainText: "Reply")
        )
        viewModel.replyDraftsByCommentID[reply.id] = CommentComposerState(
            body: CommentBody(plainText: "Reply")
        )

        #expect(viewModel.canSubmitReply(to: parent))
        #expect(viewModel.canSubmitReply(to: queuedParent) == false)
        #expect(viewModel.canSubmitReply(to: reply) == false)

        viewModel.postingReplyIDs.insert(parent.id)

        #expect(viewModel.canSubmitReply(to: parent) == false)
    }

    @Test func spaceAdminCanDeleteCommentsByOtherUsers() throws {
        let appState = AppState()
        appState.currentUser = try currentUser(id: "admin-user")
        appState.spaces = [try space(id: "space-1", role: "admin")]
        let comment = try comment(
            id: "comment-1",
            text: "Moderate",
            resolvedAt: nil,
            creatorId: "other-user",
            spaceId: "space-1"
        )

        #expect(appState.currentUserCanDeleteComment(comment))
    }

    @Test func editingCommentUsesDraftUntilCancelledOrUpdated() throws {
        let viewModel = PageReaderViewModel()
        let existingComment = try comment(id: "comment-1", text: "Original", resolvedAt: nil)
        let updated = try comment(id: "comment-1", text: "Updated", resolvedAt: nil)
        viewModel.comments = [existingComment]

        viewModel.beginEditing(existingComment)
        #expect(viewModel.editDraftsByCommentID["comment-1"]?.plainText == "Original")
        #expect(viewModel.isEditingComment(id: "comment-1"))

        viewModel.editDraftsByCommentID["comment-1"] = CommentComposerState(
            body: CommentBody(plainText: "Updated")
        )
        viewModel.applyEditedComment(updated)

        #expect(viewModel.comments.first?.content == "Updated")
        #expect(viewModel.editDraftsByCommentID["comment-1"] == nil)
        #expect(viewModel.isEditingComment(id: "comment-1") == false)
    }

    @Test func tableOfContentsItemsIncludeNonEmptyHeadingsThroughLevelFour() {
        let firstHeadingID = UUID()
        let fourthHeadingID = UUID()
        let document = NativeEditorDocument(blocks: [
            NativeEditorBlock(
                id: firstHeadingID,
                kind: .heading(level: 1),
                text: AttributedString("Overview"),
                alignment: .left
            ),
            NativeEditorBlock(kind: .paragraph, text: AttributedString("Body"), alignment: .left),
            NativeEditorBlock(kind: .heading(level: 2), text: AttributedString("   "), alignment: .left),
            NativeEditorBlock(
                id: fourthHeadingID,
                kind: .heading(level: 4),
                text: AttributedString("Details"),
                alignment: .left
            ),
            NativeEditorBlock(kind: .heading(level: 5), text: AttributedString("Ignored"), alignment: .left)
        ])

        #expect(PageReaderTableOfContentsItem.items(in: document) == [
            PageReaderTableOfContentsItem(id: firstHeadingID, title: "Overview", level: 1),
            PageReaderTableOfContentsItem(id: fourthHeadingID, title: "Details", level: 4)
        ])
    }

    private func comment(id: String, text: String, resolvedAt: String?) throws -> DocmostComment {
        try comment(
            id: id,
            text: text,
            resolvedAt: resolvedAt,
            options: CommentFixtureOptions()
        )
    }

    private func comment(id: String, text: String, resolvedAt: String?, type: String) throws -> DocmostComment {
        try comment(
            id: id,
            text: text,
            resolvedAt: resolvedAt,
            options: CommentFixtureOptions(type: type)
        )
    }

    private func comment(
        id: String,
        text: String,
        resolvedAt: String?,
        parentCommentId: String?
    ) throws -> DocmostComment {
        try comment(
            id: id,
            text: text,
            resolvedAt: resolvedAt,
            options: CommentFixtureOptions(parentCommentId: parentCommentId)
        )
    }

    private func comment(
        id: String,
        text: String,
        resolvedAt: String?,
        creatorId: String,
        spaceId: String?
    ) throws -> DocmostComment {
        try comment(
            id: id,
            text: text,
            resolvedAt: resolvedAt,
            options: CommentFixtureOptions(creatorId: creatorId, spaceId: spaceId)
        )
    }

    private func comment(
        id: String,
        text: String,
        resolvedAt: String?,
        options: CommentFixtureOptions
    ) throws -> DocmostComment {
        let resolvedAtJSON = resolvedAt.map { "\"\($0)\"" } ?? "null"
        let parentCommentIdJSON = options.parentCommentId.map { "\"\($0)\"" } ?? "null"
        let spaceIdJSON = options.spaceId.map { "\"\($0)\"" } ?? "null"
        let data = Data("""
        {
          "id": "\(id)",
          "content": "\(text)",
          "selection": null,
          "type": "\(options.type)",
          "creatorId": "\(options.creatorId)",
          "pageId": "page-1",
          "parentCommentId": \(parentCommentIdJSON),
          "resolvedById": null,
          "resolvedAt": \(resolvedAtJSON),
          "workspaceId": "workspace-1",
          "spaceId": \(spaceIdJSON),
          "createdAt": "2026-06-17T09:00:00.000Z",
          "editedAt": null,
          "deletedAt": null,
          "creator": {
            "id": "user-1",
            "name": "Chefling",
            "email": "chefling@example.com"
          }
        }
        """.utf8)

        return try DocmostJSONDecoder.make().decode(DocmostComment.self, from: data)
    }

    private func currentUser(id: String) throws -> CurrentUserResponse {
        let data = Data("""
        {
          "user": {
            "id": "\(id)",
            "name": "Admin",
            "email": "admin@example.com"
          },
          "workspace": {
            "id": "workspace-1",
            "name": "Workspace"
          }
        }
        """.utf8)

        return try DocmostJSONDecoder.make().decode(CurrentUserResponse.self, from: data)
    }

    private func space(id: String, role: String) throws -> DocmostSpace {
        let data = Data("""
        {
          "id": "\(id)",
          "name": "Space",
          "slug": "\(id)",
          "membership": {
            "userId": "admin-user",
            "role": "\(role)"
          }
        }
        """.utf8)

        return try DocmostJSONDecoder.make().decode(DocmostSpace.self, from: data)
    }

    private func markedText(_ text: String, commentID: String) -> AttributedString {
        var attributedText = AttributedString(text)
        attributedText[NativeEditorCommentIDAttribute.self] = commentID
        attributedText[NativeEditorCommentResolvedAttribute.self] = false
        attributedText.backgroundColor = .yellow.opacity(0.28)
        return attributedText
    }

    private func resolvedDate(_ value: String) throws -> Date {
        try Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    private struct CommentFixtureOptions {
        var type = "page"
        var parentCommentId: String?
        var creatorId = "user-1"
        var spaceId: String?
    }
}

@MainActor
private final class CommentCreationRefreshCRDTDocumentEngine: NativeEditorCRDTDocumentEngine {
    func encodeStateVector() async throws -> Data {
        Data()
    }

    func encodeStateAsUpdate(for stateVector: Data) async throws -> Data {
        Data()
    }

    func applyRemoteUpdate(_ update: Data) async throws { }

    func flushPendingLocalChanges(
        title: String,
        document: NativeEditorDocument
    ) async throws -> NativeEditorCRDTSaveResult {
        NativeEditorCRDTSaveResult()
    }
}

nonisolated private final class ObservationFlag: Sendable {
    private let state = Mutex(false)

    var isSet: Bool {
        state.withLock { $0 }
    }

    func set() {
        state.withLock { $0 = true }
    }
}
