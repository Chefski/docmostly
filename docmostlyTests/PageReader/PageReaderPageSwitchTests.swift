import Foundation
import Testing
@testable import docmostly

/// One view model shows the companions of every page the reader opens.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PageReaderPageSwitchTests {
    private let viewModel = PageReaderViewModel()

    @Test func switchingPagesClearsThePreviousCompanionsAtOnce() async throws {
        let harness = try await signedInHarness()
        await viewModel.loadCompanions(pageID: "a", appState: harness.appState)
        #expect(viewModel.comments.map(\.id) == ["comment-of-a"])
        #expect(viewModel.labels.map(\.name) == ["label-of-a"])
        #expect(viewModel.breadcrumbs.map(\.id) == ["parent-of-a"])
        #expect(viewModel.backlinkCounts == DocmostBacklinkCounts(incoming: 2, outgoing: 1))
        #expect(viewModel.isFavoritePage)
        #expect(viewModel.isWatchingPage == true)
        viewModel.attachmentLinks = [link("file-of-a")]

        viewModel.showCompanions(of: "b")

        #expect(viewModel.comments.isEmpty)
        #expect(viewModel.labels.isEmpty)
        #expect(viewModel.breadcrumbs.isEmpty)
        #expect(viewModel.attachmentLinks.isEmpty)
        #expect(viewModel.backlinkCounts == .empty)
        #expect(viewModel.isFavoritePage == false)
        #expect(viewModel.isWatchingPage == nil)
    }

    @Test func lateCompanionsOfThePreviousPageAreDropped() async throws {
        let gate = RequestGate()
        let harness = try await signedInHarness(holding: { $0.parameters["pageId"] == "a" }, at: gate)

        let lateLoad = Task { await viewModel.loadCompanions(pageID: "a", appState: harness.appState) }
        // Comments, breadcrumbs, labels, backlink counts, and watch status.
        await gate.waitForArrivals(5)
        viewModel.showCompanions(of: "b")
        await viewModel.loadCompanions(pageID: "b", appState: harness.appState)
        await gate.open()
        await lateLoad.value

        #expect(viewModel.comments.map(\.id) == ["comment-of-b"])
        #expect(viewModel.labels.map(\.name) == ["label-of-b"])
        #expect(viewModel.breadcrumbs.map(\.id) == ["parent-of-b"])
        #expect(viewModel.isFavoritePage == false)
        #expect(viewModel.isLoading == false)
    }

    @Test func reloadRequestedForThePreviousPageDoesNotTakeOver() async throws {
        let harness = try await signedInHarness()
        viewModel.showCompanions(of: "b")
        await viewModel.loadCompanions(pageID: "b", appState: harness.appState)

        await viewModel.loadCompanions(pageID: "a", appState: harness.appState)

        #expect(viewModel.comments.map(\.id) == ["comment-of-b"])
    }

    @Test func reloadingTheSamePageNeverBlanksIt() async throws {
        let gate = RequestGate()
        let isReloading = Flag()
        let harness = try await signedInHarness(holding: { _ in await isReloading.isSet }, at: gate, failing: true)
        await viewModel.loadCompanions(pageID: "a", appState: harness.appState)
        viewModel.pageShare = nil
        await isReloading.set()

        let reload = Task { await viewModel.loadCompanions(pageID: "a", appState: harness.appState) }
        await gate.waitForArrivals()
        #expect(viewModel.comments.map(\.id) == ["comment-of-a"])
        await gate.open()
        await reload.value

        // Every request of the reload failed.
        #expect(viewModel.comments.map(\.id) == ["comment-of-a"])
        #expect(viewModel.labels.map(\.name) == ["label-of-a"])
        #expect(viewModel.isFavoritePage)
        #expect(viewModel.commentErrorMessage != nil)
    }

    @Test func attachmentsAreShownBeforeTheirDetailsArriveAndDoNotHoldUpTheRest() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            switch request.path {
            case let path where path.hasSuffix("pages/info"):
                return .json("""
                {"id":"a","slugId":"a","title":"Page","spaceId":"space-1","content":{"type":"doc","content":[
                  {"type":"attachment","attrs":{"attachmentId":"file","url":"/api/files/file/Plan.pdf",
                                                "name":"Plan.pdf"}}
                ]}}
                """)
            case let path where path.hasSuffix("files/info"):
                await gate.pass()
                return .json(#"{"id":"file","fileName":"Plan.pdf","createdAt":"2026-01-01T00:00:00.000Z"}"#)
            default:
                return Self.companions(for: request)
            }
        }
        try await harness.signIn()
        _ = try await harness.appState.loadEditablePage(idOrSlugId: "a")

        let load = Task { await viewModel.loadCompanions(pageID: "a", appState: harness.appState) }
        await gate.waitForArrivals()
        await waitUntil { viewModel.comments.isEmpty == false && viewModel.labels.isEmpty == false }
        #expect(viewModel.attachmentLinks.map(\.fileName) == ["Plan.pdf"])
        #expect(viewModel.attachmentLinks.first?.createdAt == nil)

        await gate.open()
        await load.value
        #expect(viewModel.attachmentLinks.first?.createdAt != nil)
    }

    @Test func failedFavoriteOfThePreviousPageDoesNotChangeTheNextOne() async throws {
        let gate = RequestGate()
        let harness = try await signedInHarness(
            holding: { $0.path.hasSuffix("favorites/remove") },
            at: gate,
            failing: true
        )
        await viewModel.loadCompanions(pageID: "a", appState: harness.appState)
        try #require(viewModel.isFavoritePage)

        let toggle = Task { await viewModel.toggleFavorite(pageID: "a", appState: harness.appState) }
        await gate.waitForArrivals()
        viewModel.showCompanions(of: "b")
        await gate.open()
        await toggle.value

        #expect(viewModel.isFavoritePage == false)
        #expect(viewModel.engagementErrorMessage == nil)
    }

    @Test func favoriteChosenDuringALoadIsNotOverwrittenByIt() async throws {
        let gate = RequestGate()
        let harness = try await signedInHarness(holding: { $0.path.hasSuffix("favorites/ids") }, at: gate)

        let load = Task { await viewModel.loadCompanions(pageID: "b", appState: harness.appState) }
        await gate.waitForArrivals()
        await viewModel.toggleFavorite(pageID: "b", appState: harness.appState)
        await gate.open()
        await load.value

        #expect(viewModel.isFavoritePage)
    }

    @Test func commentPostedOnThePreviousPageDoesNotAppearOnTheNextOne() async throws {
        let gate = RequestGate()
        let harness = try await signedInHarness(holding: { $0.path.hasSuffix("comments/create") }, at: gate)
        viewModel.showCompanions(of: "a")
        viewModel.draftComment.text = AttributedString("For A")

        let post = Task { await viewModel.postComment(pageID: "a", appState: harness.appState) }
        await gate.waitForArrivals()
        viewModel.showCompanions(of: "b")
        viewModel.draftComment.text = AttributedString("For B")
        await gate.open()
        await post.value

        #expect(viewModel.comments.isEmpty)
        #expect(viewModel.draftComment.plainText == "For B")
        viewModel.showCompanions(of: "a")
        #expect(viewModel.draftComment.isEmpty)
    }

    @Test func textWrittenWhileACommentIsPostedIsKept() async throws {
        let gate = RequestGate()
        let harness = try await signedInHarness(holding: { $0.path.hasSuffix("comments/create") }, at: gate)
        viewModel.showCompanions(of: "a")
        viewModel.draftComment.text = AttributedString("First")
        let post = Task { await viewModel.postComment(pageID: "a", appState: harness.appState) }
        await gate.waitForArrivals()

        viewModel.showCompanions(of: "b")
        #expect(viewModel.isPostingComment == false)
        viewModel.showCompanions(of: "a")
        #expect(viewModel.isPostingComment)
        viewModel.draftComment.text = AttributedString("First, and more")
        await gate.open()
        await post.value

        #expect(viewModel.isPostingComment == false)
        #expect(viewModel.draftComment.plainText == "First, and more")
    }

    /// The text field stays editable while a reply is on its way.
    @Test func textWrittenWhileAReplyIsPostedIsKept() {
        let draft = viewModel.replyDraft(for: "parent")
        draft.text = AttributedString("First")
        let postedBody = draft.body

        draft.text = AttributedString("Second")
        draft.reset(ifStill: postedBody)
        #expect(draft.plainText == "Second")

        draft.reset(ifStill: draft.body)
        #expect(draft.isEmpty)
    }

    @Test func unsentCommentStaysWithItsPage() {
        viewModel.showCompanions(of: "a")
        viewModel.draftComment.text = AttributedString("Draft for A")

        viewModel.showCompanions(of: "b")
        #expect(viewModel.draftComment.isEmpty)

        viewModel.showCompanions(of: "a")
        #expect(viewModel.draftComment.plainText == "Draft for A")
    }

    @Test func lateSharingStateOfThePreviousPageIsDropped() async throws {
        let gate = RequestGate()
        let harness = try await signedInHarness(holding: { $0.path.hasSuffix("shares/for-page") }, at: gate)
        viewModel.showCompanions(of: "a")

        let load = Task { await viewModel.loadSharingState(pageID: "a", appState: harness.appState) }
        await gate.waitForArrivals()
        viewModel.showCompanions(of: "b")
        await gate.open()
        await load.value

        #expect(viewModel.pageShare == nil)
        #expect(viewModel.sharingErrorMessage == nil)
        #expect(viewModel.isLoadingSharingState == false)
    }

    // MARK: - Editor

    @Test func pageLoadThatWasReplacedNeverReturnsAnEditor() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            await gate.pass()
            return .json(ScriptedHTTPResponse.page(request.parameters["pageId"] ?? ""))
        }
        try await harness.signIn()

        // SwiftUI cancels the running load, including a retry, when the page or the attempt changes.
        let retry = Task { () -> String? in
            await PageReaderPageLoad.editor(pageID: "a", initialTitle: nil, appState: harness.appState)?.currentPageID
        }
        await gate.waitForArrivals()
        retry.cancel()
        await gate.open()
        #expect(await retry.value == nil)

        let editor = await PageReaderPageLoad.editor(pageID: "b", initialTitle: nil, appState: harness.appState)
        #expect(editor?.currentPageID == "b")
        #expect(editor?.errorMessage == nil)
    }

    @Test func retryAndPageSwitchBothReplaceTheRunningLoad() {
        let key = PageReaderPageLoad.TaskKey(pageID: "a", attempt: 0)

        #expect(key != PageReaderPageLoad.TaskKey(pageID: "a", attempt: 1))
        #expect(key != PageReaderPageLoad.TaskKey(pageID: "b", attempt: 0))
    }

    @Test func failedPageLoadReturnsAnEditorWithTheError() async throws {
        let harness = SessionTestHarness { _ in .status(500) }
        try await harness.signIn()

        let editor = await PageReaderPageLoad.editor(pageID: "a", initialTitle: nil, appState: harness.appState)

        #expect(editor?.errorMessage != nil)
    }

    @Test func pageSwitchDoesNotWaitForCompanionsToReload() async throws {
        let gate = RequestGate()
        let harness = try await signedInHarness(holding: { _ in true }, at: gate)
        viewModel.showCompanions(of: "a")
        let editor = NativeRichEditorViewModel(pageID: "a")

        editor.autosaveCoordinator.flush(
            PageReaderSaveOperation.make(editorViewModel: editor, appState: harness.appState, reloading: viewModel)
        )
        let didFinish = await editor.autosaveCoordinator.waitForCurrentPersistence(timeout: .seconds(20))

        #expect(didFinish)
        await gate.waitForArrivals()
        #expect(viewModel.comments.isEmpty)
        await gate.open()
        await waitUntil { viewModel.comments.isEmpty == false }
        #expect(viewModel.comments.map(\.id) == ["comment-of-a"])
    }

    // MARK: - Helpers

    /// Page `a` is a favorite. Requests that match `holds` wait at the gate, and then fail if `failing` is set.
    private func signedInHarness(
        holding holds: @escaping @Sendable (ScriptedHTTPRequest) async -> Bool = { _ in false },
        at gate: RequestGate = RequestGate(),
        failing: Bool = false
    ) async throws -> SessionTestHarness {
        let harness = SessionTestHarness { request in
            if await holds(request) {
                await gate.pass()
                if failing {
                    return .status(400)
                }
            }
            return Self.companions(for: request)
        }
        try await harness.signIn()
        return harness
    }

    nonisolated private static func companions(for request: ScriptedHTTPRequest) -> ScriptedHTTPResponse {
        let pageID = request.parameters["pageId"] ?? ""
        let comment = #"{"id":"comment-of-\#(pageID)","creatorId":"user-1","pageId":"\#(pageID)","content":"Hi"}"#
        return switch request.path.replacing("/api/", with: "") {
        case "comments": .list([comment])
        case "comments/create": .json(comment)
        case "pages/labels": .json(#"[{"id":"label-\#(pageID)","name":"label-of-\#(pageID)","type":"page"}]"#)
        case "pages/breadcrumbs": .json("[\(ScriptedHTTPResponse.page("parent-of-\(pageID)"))]")
        case "pages/backlinks-count": .json(#"{"incoming":2,"outgoing":1}"#)
        case "favorites/ids": .json(#"["a"]"#)
        case "pages/watch-status": .json(#"{"watching":true}"#)
        case "shares/for-page": .json(#"{"id":"share-of-\#(pageID)","key":"key","pageId":"\#(pageID)"}"#)
        default: .json("{}")
        }
    }

    private func link(_ id: String) -> DocmostAttachmentLink {
        DocmostAttachmentLink(id: id, fileName: id, path: "/api/files/\(id)/\(id)")
    }

    /// Runs other work until `condition` holds. The test's time limit ends it if that never happens.
    private func waitUntil(_ condition: () -> Bool) async {
        while condition() == false, Task.isCancelled == false {
            await Task.yield()
        }
    }
}

private actor Flag {
    private(set) var isSet = false

    func set() {
        isSet = true
    }
}
