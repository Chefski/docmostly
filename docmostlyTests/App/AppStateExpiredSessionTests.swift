import Foundation
import Testing
@testable import docmostly

/// Requests outside the main loaders end an expired session too, and never answer for the next account.
@MainActor
struct AppStateExpiredSessionTests {
    nonisolated enum Request: CaseIterable, Sendable {
        case upload, attachmentDetails, backlinkCounts, backlinks, history, historyInfo, export, importPage
        case transclusions, image, collaborationToken
        case addComment, reply, resolveComment, updateComment, deleteComment

        // swiftlint:disable:next cyclomatic_complexity
        @MainActor func perform(on appState: AppState, file: URL) async throws {
            let comment = DocmostComment(
                id: "comment-1", content: "Text", selection: nil, type: "page", creatorId: "user-1", pageId: "page-1"
            )
            switch self {
            case .upload: _ = try await appState.uploadAttachment(fileURL: file, pageId: "page-1")
            case .attachmentDetails:
                _ = await appState.loadAttachmentDetails(
                    pageId: "page-1",
                    fallbackLinks: [DocmostAttachmentLink(id: "file-1", fileName: "file", path: "/file")]
                )
            case .backlinkCounts: _ = try await appState.loadPageBacklinkCounts(pageId: "page-1")
            case .backlinks: _ = try await appState.loadPageBacklinks(pageId: "page-1", direction: .incoming)
            case .history: _ = try await appState.loadPageHistory(pageId: "page-1")
            case .historyInfo: _ = try await appState.loadPageHistoryInfo(historyId: "history-1")
            case .export: _ = try await appState.exportPage(pageId: "page-1", format: .markdown)
            case .importPage: _ = try await appState.importPage(fileURL: file, spaceId: "space-1")
            case .transclusions:
                _ = try await appState.loadTransclusion(sourcePageId: "page-1", transclusionId: "block-1")
            case .image:
                let url = SessionTestHarness.baseURL.appending(path: "api/files/image.png")
                _ = try await appState.loadAuthenticatedImageData(from: url)
            case .collaborationToken: _ = try await appState.loadCollaborationToken()
            case .addComment: _ = try await appState.addPageComment(pageId: "page-1", text: "Text")
            case .reply:
                _ = try await appState.addCommentReply(pageId: "page-1", parentCommentId: "parent", text: "Text")
            case .resolveComment:
                _ = try await appState.resolveComment(commentId: "comment-1", pageId: "page-1", resolved: true)
            case .updateComment: _ = try await appState.updateComment(comment, text: "Changed")
            case .deleteComment: try await appState.deleteComment(commentId: "comment-1")
            }
        }
    }

    @Test(arguments: Request.allCases)
    func anExpiredSessionSignsOut(request: Request) async throws {
        let harness = SessionTestHarness { _ in .status(401) }
        try await harness.signIn()

        try? await request.perform(on: harness.appState, file: temporaryFile())

        #expect(harness.appState.phase == .unauthenticated)
        #expect(harness.appState.isOffline == false)
        #expect(try await harness.sessionStore.load() == nil)
    }

    @Test(arguments: Request.allCases)
    func aLateAnswerDoesNotEndTheNextSession(request: Request) async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            // Logging out waits for its own request, which must not wait for the gate.
            guard request.path != "/api/auth/logout" else { return .empty }
            await gate.pass()
            return .status(401)
        }
        try await harness.signIn()
        let file = try temporaryFile()
        let staleRequest = Task { try await request.perform(on: harness.appState, file: file) }
        await gate.waitForArrivals()

        await harness.appState.logout()
        try await harness.signIn(userID: "user-2")
        await gate.open()
        _ = await staleRequest.result

        #expect(harness.appState.phase == .authenticated)
        #expect(harness.appState.currentUser?.user.id == "user-2")
        #expect(harness.appState.pageCommentsByID.isEmpty)
    }

    @Test func anImageOnAnotherServerCannotEndTheSession() async throws {
        let harness = SessionTestHarness { _ in .status(401) }
        try await harness.signIn()
        let url = try #require(URL(string: "https://images.example.org/private.png"))

        await #expect(throws: APIError.httpStatus(401, nil)) {
            try await harness.appState.loadAuthenticatedImageData(from: url)
        }

        #expect(harness.appState.phase == .authenticated)
    }

    private func temporaryFile() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).md")
        try Data("content".utf8).write(to: url)
        return url
    }
}
