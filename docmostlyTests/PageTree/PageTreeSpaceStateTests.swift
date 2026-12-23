import Foundation
import Testing
@testable import docmostly

/// The trash and the favorite and watch state belong to one space.
@MainActor
struct PageTreeSpaceStateTests {
    private let viewModel = PageTreeViewModel()

    @Test func lateSpaceStateIsNotAppliedToTheNextSpace() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            if request.path.hasSuffix("favorites/ids") {
                return .json(#"["space-1"]"#)
            }
            if request.parameters["spaceId"] == "space-1" {
                await gate.pass()
                return .json(#"{"watching":true}"#)
            }
            return .json(#"{"watching":false}"#)
        }
        try await harness.signIn()

        let lateLoad = Task { await viewModel.loadSpaceActionState(spaceId: "space-1", appState: harness.appState) }
        await gate.waitForArrivals()
        await viewModel.loadSpaceActionState(spaceId: "space-2", appState: harness.appState)
        await gate.open()
        await lateLoad.value

        #expect(viewModel.isFavoriteSpace == false)
        #expect(viewModel.isWatchingSpace == false)
        #expect(viewModel.isLoadingSpaceActions == false)
    }

    @Test func failedFavoriteOfThePreviousSpaceDoesNotChangeTheNextOne() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            switch request.path {
            case let path where path.hasSuffix("favorites/add"):
                await gate.pass()
                return .status(400)
            case let path where path.hasSuffix("favorites/ids"):
                return .json(#"["space-2"]"#)
            default:
                return .json(#"{"watching":true}"#)
            }
        }
        try await harness.signIn()
        await viewModel.loadSpaceActionState(spaceId: "space-1", appState: harness.appState)

        let toggle = Task { await viewModel.toggleSpaceFavorite(spaceId: "space-1", appState: harness.appState) }
        await gate.waitForArrivals()
        await viewModel.loadSpaceActionState(spaceId: "space-2", appState: harness.appState)
        await gate.open()
        await toggle.value

        #expect(viewModel.isFavoriteSpace)
        #expect(viewModel.spaceActionErrorMessage == nil)
    }

    @Test func failedTrashLoadIsReportedAndNotShownAsAnEmptyTrash() async throws {
        let harness = SessionTestHarness { request in
            request.parameters["spaceId"] == "space-1"
                ? .list([ScriptedHTTPResponse.page("deleted")])
                : .status(500)
        }
        try await harness.signIn()
        await viewModel.loadTrash(spaceId: "space-1", appState: harness.appState)
        #expect(viewModel.trashPages.map(\.id) == ["deleted"])

        await viewModel.loadTrash(spaceId: "space-2", appState: harness.appState)

        #expect(viewModel.trashPages.isEmpty)
        #expect(viewModel.trashErrorMessage != nil)
        #expect(viewModel.errorMessage == nil)
        #expect(viewModel.isLoadingTrash == false)
    }

    @Test func failedRestoreAndDeleteAreReportedInTheTrash() async throws {
        let harness = SessionTestHarness { request in
            request.path.hasSuffix("pages/trash") ? .list([ScriptedHTTPResponse.page("deleted")]) : .status(500)
        }
        try await harness.signIn()
        await viewModel.loadTrash(spaceId: "space-1", appState: harness.appState)
        let page = try #require(viewModel.trashPages.first)

        await viewModel.restorePage(page, appState: harness.appState)
        #expect(viewModel.trashErrorMessage != nil)

        await viewModel.loadTrash(spaceId: "space-1", appState: harness.appState)
        #expect(viewModel.trashErrorMessage == nil)
        await viewModel.permanentlyDeletePage(page, appState: harness.appState)

        #expect(viewModel.trashErrorMessage != nil)
        #expect(viewModel.trashPages.map(\.id) == ["deleted"])
    }

    @Test func lateTrashOfThePreviousSpaceIsDropped() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            guard request.parameters["spaceId"] == "space-1" else { return .list([]) }
            await gate.pass()
            return .list([ScriptedHTTPResponse.page("deleted")])
        }
        try await harness.signIn()

        let lateLoad = Task { await viewModel.loadTrash(spaceId: "space-1", appState: harness.appState) }
        await gate.waitForArrivals()
        await viewModel.loadTrash(spaceId: "space-2", appState: harness.appState)
        await gate.open()
        await lateLoad.value

        #expect(viewModel.trashPages.isEmpty)
    }
}
