import Foundation
import Testing
@testable import docmostly

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct SpaceSettingsViewModelTests {
    @Test func watchStatusDoesNotWaitForMembers() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            await gate.pass()
            return request.path.hasSuffix("watch-status") ? .json(#"{"watching":true}"#) : .list([])
        }
        try await harness.signIn()
        let viewModel = SpaceSettingsViewModel(space: try space())

        let load = Task { await viewModel.load(appState: harness.appState) }
        // Both requests arrive while neither has been answered.
        await gate.waitForArrivals(2)
        await gate.open()
        await load.value

        #expect(viewModel.isWatchingSpace)
        #expect(viewModel.errorMessage == nil)
    }

    @Test func loadedWatchStatusDoesNotHideThatMembersFailed() async throws {
        let harness = SessionTestHarness { request in
            request.path.hasSuffix("watch-status") ? .json(#"{"watching":true}"#) : .status(500)
        }
        try await harness.signIn()
        let viewModel = SpaceSettingsViewModel(space: try space())

        await viewModel.load(appState: harness.appState)

        #expect(viewModel.isWatchingSpace)
        #expect(viewModel.errorMessage != nil)
    }

    @Test func addedMembersSucceedEvenWhenTheListCannotBeRefreshed() async throws {
        let harness = SessionTestHarness { request in
            request.path.hasSuffix("spaces/members/add") ? .empty : .status(500)
        }
        try await harness.signIn()
        let viewModel = SpaceSettingsViewModel(space: try space())

        let isAdded = await viewModel.addMembers(
            role: "reader",
            userIds: ["user-2"],
            groupIds: [],
            appState: harness.appState
        )
        #expect(isAdded)
        #expect(viewModel.errorMessage == nil)

        await viewModel.refreshMembers(appState: harness.appState)

        #expect(viewModel.statusMessage == "Members added.")
        #expect(viewModel.errorMessage?.hasPrefix("The list could not be refreshed.") == true)
    }

    @Test func memberActionsUpdateOnlyTheirRowWithoutLoadingTheList() async throws {
        let harness = SessionTestHarness { request in
            request.path.hasSuffix("spaces/members") ? .status(500) : .empty
        }
        try await harness.signIn()
        let viewModel = SpaceSettingsViewModel(space: try space())
        viewModel.members = [try member("a", type: "user"), try member("a", type: "group")]

        await viewModel.changeMemberRole(viewModel.members[1], role: "admin", appState: harness.appState)
        #expect(viewModel.members.map(\.role) == ["reader", "admin"])
        #expect(viewModel.errorMessage == nil)

        await viewModel.removeMember(viewModel.members[0], appState: harness.appState)
        #expect(viewModel.members.map(\.type) == ["group"])
        #expect(viewModel.statusMessage == "Member removed.")
        #expect(viewModel.errorMessage == nil)
    }

    private func space() throws -> DocmostSpace {
        try DocmostJSONDecoder.make().decode(
            DocmostSpace.self,
            from: Data(ScriptedHTTPResponse.space("space-1").utf8)
        )
    }

    private func member(_ id: String, type: String) throws -> DocmostSpaceMember {
        try DocmostJSONDecoder.make().decode(
            DocmostSpaceMember.self,
            from: Data(#"{"id":"\#(id)","name":"\#(id)","role":"reader","type":"\#(type)"}"#.utf8)
        )
    }
}
