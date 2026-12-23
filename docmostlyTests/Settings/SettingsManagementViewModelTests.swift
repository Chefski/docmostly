import Foundation
import Testing
@testable import docmostly

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct SettingsManagementViewModelTests {
    @Test func sentInvitationSucceedsEvenWhenTheListCannotBeRefreshed() async throws {
        let harness = SessionTestHarness { request in
            request.path.hasSuffix("workspace/invites/create") ? .empty : .status(500)
        }
        try await harness.signIn()
        let viewModel = SettingsManagementViewModel()
        var draft = WorkspaceInvitationDraft()
        draft.emailsText = "new@example.com"

        let isSent = await viewModel.createInvitation(draft, appState: harness.appState)
        #expect(isSent)
        #expect(viewModel.errorMessage == nil)

        await viewModel.refreshInvitations(appState: harness.appState)

        #expect(viewModel.statusMessage == "Invitation sent.")
        #expect(viewModel.errorMessage?.hasPrefix("The list could not be refreshed.") == true)
        #expect(viewModel.isLoading == false)
    }

    @Test func memberActionsUpdateTheirRowWithoutLoadingTheList() async throws {
        let harness = SessionTestHarness { request in
            request.path.hasSuffix("workspace/members") ? .status(500) : .empty
        }
        try await harness.signIn()
        let viewModel = SettingsManagementViewModel()
        viewModel.workspaceMembers = [try member("member-1"), try member("member-2")]

        await viewModel.changeWorkspaceMemberRole(
            viewModel.workspaceMembers[1],
            role: "admin",
            appState: harness.appState
        )
        #expect(viewModel.workspaceMembers.map(\.role) == ["member", "admin"])
        #expect(viewModel.statusMessage == "Member role updated.")
        #expect(viewModel.errorMessage == nil)

        await viewModel.deactivateWorkspaceMember(viewModel.workspaceMembers[0], appState: harness.appState)
        #expect(viewModel.workspaceMembers.map { $0.deactivatedAt == nil } == [false, true])

        await viewModel.activateWorkspaceMember(viewModel.workspaceMembers[0], appState: harness.appState)
        #expect(viewModel.workspaceMembers.map { $0.deactivatedAt == nil } == [true, true])
        #expect(viewModel.workspaceMembers.map(\.id) == ["member-1", "member-2"])
        #expect(await harness.loader.requestedPaths.contains { $0.hasSuffix("workspace/members") } == false)
    }

    @Test func failedMemberActionLeavesTheRowAlone() async throws {
        let harness = SessionTestHarness { _ in .status(500) }
        try await harness.signIn()
        let viewModel = SettingsManagementViewModel()
        viewModel.workspaceMembers = [try member("member-1")]

        await viewModel.changeWorkspaceMemberRole(
            viewModel.workspaceMembers[0],
            role: "admin",
            appState: harness.appState
        )

        #expect(viewModel.workspaceMembers.map(\.role) == ["member"])
        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.statusMessage == nil)
    }

    @Test func loadedInvitationsDoNotHideThatMembersFailed() async throws {
        let harness = SessionTestHarness { request in
            guard request.path.hasSuffix("workspace/invites") else { return .status(500) }
            return .list([#"{"id":"invitation-1","role":"member","email":"new@example.com"}"#])
        }
        try await harness.signIn()
        let viewModel = SettingsManagementViewModel()

        await viewModel.loadMembersAndInvitations(appState: harness.appState)

        #expect(viewModel.workspaceInvitations.map(\.id) == ["invitation-1"])
        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.isLoading == false)
    }

    @Test func membersAndInvitationsLoadTogether() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { _ in
            await gate.pass()
            return .list([])
        }
        try await harness.signIn()
        let viewModel = SettingsManagementViewModel()

        let load = Task { await viewModel.loadMembersAndInvitations(appState: harness.appState) }
        // Both requests arrive while neither has been answered.
        await gate.waitForArrivals(2)
        #expect(viewModel.isBusy)

        await gate.open()
        await load.value
        #expect(viewModel.isBusy == false)
    }

    @Test func cancelledLoadLeavesNoMessage() async throws {
        let harness = SessionTestHarness { _ in throw URLError(.cancelled) }
        try await harness.signIn()
        let viewModel = SettingsManagementViewModel()

        await viewModel.loadWorkspace(appState: harness.appState)
        #expect(viewModel.errorMessage == nil)

        await viewModel.loadMembersAndInvitations(appState: harness.appState)
        #expect(viewModel.errorMessage == nil)
    }

    @Test func seedingClearsTheMessageOfAnotherScreen() async throws {
        let harness = SessionTestHarness { _ in .status(500) }
        try await harness.signIn()
        let viewModel = SettingsManagementViewModel()
        await viewModel.loadGroups(appState: harness.appState)
        #expect(viewModel.errorMessage != nil)

        viewModel.seed(from: harness.appState)

        #expect(viewModel.errorMessage == nil)
    }

    private func member(_ id: String) throws -> DocmostUser {
        try DocmostJSONDecoder.make().decode(
            DocmostUser.self,
            from: Data(#"{"id":"\#(id)","name":"\#(id)","role":"member"}"#.utf8)
        )
    }
}
