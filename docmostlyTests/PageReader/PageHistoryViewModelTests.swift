import Foundation
import Testing
@testable import docmostly

@MainActor
struct PageHistoryViewModelTests {
    private let viewModel = PageHistoryViewModel()

    @Test func olderSelectionDoesNotEndTheLoadingOfTheNewOne() async throws {
        let firstGate = RequestGate()
        let secondGate = RequestGate()
        let harness = try await loadedHarness { historyID in
            if historyID == "v2" { await firstGate.pass() }
            if historyID == "v3" { await secondGate.pass() }
            return .json(Self.version(historyID, hasContent: true))
        }

        let first = Task { await viewModel.selectVersion("v2", appState: harness.appState) }
        await firstGate.waitForArrivals()
        let second = Task { await viewModel.selectVersion("v3", appState: harness.appState) }
        await secondGate.waitForArrivals()
        await firstGate.open()
        await first.value

        #expect(viewModel.selectedVersion?.id == "v3")
        #expect(viewModel.isLoadingSelection)

        await secondGate.open()
        await second.value
        #expect(viewModel.isLoadingSelection == false)
        #expect(viewModel.canRequestRestoreConfirmation)
    }

    @Test func failureOfAnOlderSelectionIsNotShownOverTheNewOne() async throws {
        let gate = RequestGate()
        let harness = try await loadedHarness { historyID in
            guard historyID == "v2" else { return .json(Self.version(historyID, hasContent: true)) }
            await gate.pass()
            return .status(500)
        }

        let first = Task { await viewModel.selectVersion("v2", appState: harness.appState) }
        await gate.waitForArrivals()
        await viewModel.selectVersion("v3", appState: harness.appState)
        await gate.open()
        await first.value

        #expect(viewModel.selectedVersion?.id == "v3")
        #expect(viewModel.selectionErrorMessage == nil)
        #expect(viewModel.listErrorMessage == nil)
    }

    @Test func failedSelectionCanBeRetriedWithoutLosingTheList() async throws {
        let failures = FailureCounter(remaining: 1)
        let harness = try await loadedHarness { historyID in
            guard historyID == "v2" else { return .json(Self.version(historyID, hasContent: true)) }
            return await failures.takeOne() ? .status(500) : .json(Self.version(historyID, hasContent: true))
        }

        await viewModel.selectVersion("v2", appState: harness.appState)
        #expect(viewModel.selectionErrorMessage != nil)
        #expect(viewModel.listErrorMessage == nil)
        #expect(viewModel.versions.count == 3)

        await viewModel.selectVersion("v2", appState: harness.appState)
        #expect(viewModel.selectionErrorMessage == nil)
        #expect(viewModel.canRequestRestoreConfirmation)
    }

    @Test func nextPageLoadsWhileTheFirstVersionIsStillLoading() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            if request.path.hasSuffix("history/info") {
                await gate.pass()
                return .json(Self.version("v1", hasContent: true))
            }
            return request.parameters["cursor"] == nil
                ? .list([Self.version("v1")], nextCursor: "next")
                : .list([Self.version("v2")])
        }
        try await harness.signIn()

        let load = Task { await viewModel.loadInitial(pageID: "page-1", appState: harness.appState) }
        await gate.waitForArrivals()
        // The last row asks for the next page once, when it appears.
        await viewModel.loadNextPage(pageID: "page-1", appState: harness.appState)

        #expect(viewModel.versions.map(\.id) == ["v1", "v2"])
        #expect(viewModel.isLoadingSelection)
        await gate.open()
        await load.value
        #expect(viewModel.selectedVersion?.content != nil)
    }

    @Test func failedListIsReportedApartFromTheSelection() async throws {
        let harness = SessionTestHarness { _ in .status(500) }
        try await harness.signIn()

        await viewModel.loadInitial(pageID: "page-1", appState: harness.appState)

        #expect(viewModel.listErrorMessage != nil)
        #expect(viewModel.selectionErrorMessage == nil)
        #expect(viewModel.isLoadingList == false)
    }

    /// Shows three versions, with the first one selected.
    private func loadedHarness(
        detail: @escaping @Sendable (_ historyID: String) async -> ScriptedHTTPResponse
    ) async throws -> SessionTestHarness {
        let harness = SessionTestHarness { request in
            guard request.path.hasSuffix("history/info") else {
                return .list([Self.version("v1"), Self.version("v2"), Self.version("v3")])
            }
            return await detail(request.parameters["historyId"] ?? "")
        }
        try await harness.signIn()
        await viewModel.loadInitial(pageID: "page-1", appState: harness.appState)
        try #require(viewModel.selectedVersion?.id == "v1")
        return harness
    }

    nonisolated private static func version(_ id: String, hasContent: Bool = false) -> String {
        let content = hasContent ? #"{"type":"doc","content":[]}"# : "null"
        return #"{"id":"\#(id)","pageId":"page-1","title":"\#(id)","content":\#(content)}"#
    }
}

private actor FailureCounter {
    private var remaining: Int

    init(remaining: Int) {
        self.remaining = remaining
    }

    func takeOne() -> Bool {
        guard remaining > 0 else { return false }
        remaining -= 1
        return true
    }
}
