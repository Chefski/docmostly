import Foundation
import Observation

@MainActor
@Observable
final class SettingsManagementViewModel {
    var accountDraft = AccountSettingsDraft()
    var workspaceDraft = WorkspaceSettingsDraft()
    var workspace: DocmostWorkspace?
    var workspaceEntitlements: DocmostWorkspaceEntitlements?
    var workspaceMembers: [DocmostUser] = []
    var workspaceInvitations: [DocmostWorkspaceInvitation] = []
    var groups: [DocmostGroup] = []
    var isSaving = false
    var errorMessage: String?
    var statusMessage: String?

    /// The settings screens share this model, so one can still be loading when another starts.
    private var activeLoadCount = 0
    private var currentUserRole: String?

    var isLoading: Bool {
        activeLoadCount > 0
    }

    /// Changes to a list wait for its load, which would otherwise replace them with older rows.
    var isBusy: Bool {
        isLoading || isSaving
    }

    var canManageWorkspace: Bool {
        SpaceManagementAuthorization.canManageWorkspace(role: currentUserRole)
    }

    var currentUserIsOwner: Bool {
        currentUserRole == "owner"
    }

    func canManageSpace(_ space: DocmostSpace) -> Bool {
        SpaceManagementAuthorization.canManageSpace(
            workspaceRole: currentUserRole,
            membershipRole: space.membership?.role
        )
    }

    var hasWorkspaceChanges: Bool {
        guard let workspace else { return false }
        return workspaceDraft.hasChanges(
            comparedTo: workspace,
            availableFeatures: availableWorkspaceFeatures
        )
    }

    var hasUnavailableSecurityFeatures: Bool {
        [
            DocmostWorkspaceFeature.sharingControls,
            .apiKeys,
            .retention
        ].contains { hasWorkspaceFeature($0) == false }
    }

    var hasUnavailableWorkspaceFeatures: Bool {
        [
            DocmostWorkspaceFeature.templates,
            .artificialIntelligence,
            .mcp
        ].contains { hasWorkspaceFeature($0) == false }
    }

    var hasUnavailableLicensedSettings: Bool {
        hasUnavailableSecurityFeatures || hasUnavailableWorkspaceFeatures
    }

    func seed(from appState: AppState) {
        clearMessages()
        guard let currentUser = appState.currentUser else { return }
        currentUserRole = currentUser.user.role
        accountDraft.reset(to: currentUser.user)
        workspace = workspace ?? currentUser.workspace
        workspaceDraft = WorkspaceSettingsDraft(workspace: workspace ?? currentUser.workspace)
    }

    func loadWorkspace(appState: AppState) async {
        workspaceEntitlements = nil
        await load {
            async let entitlements = try? await appState.loadWorkspaceEntitlements()
            let workspace = try await appState.loadWorkspaceInfo()
            self.workspace = workspace
            workspaceDraft = WorkspaceSettingsDraft(workspace: workspace)
            workspaceEntitlements = await entitlements
        }
    }

    func saveAccount(appState: AppState) async -> Bool {
        if let validationMessage = accountDraft.validationMessage {
            errorMessage = validationMessage
            return false
        }

        let update = accountDraft.update()
        guard update.hasChanges else { return true }

        return await save(successMessage: "Account updated.") {
            let user = try await appState.updateUser(update)
            accountDraft.reset(to: user)
        }
    }

    func saveWorkspace(appState: AppState) async -> Bool {
        guard let workspace else {
            errorMessage = "Workspace settings are not loaded."
            return false
        }
        if let validationMessage = workspaceDraft.validationMessage {
            errorMessage = validationMessage
            return false
        }

        let update = workspaceDraft.update(
            comparedTo: workspace,
            availableFeatures: availableWorkspaceFeatures
        )
        guard update.hasChanges else { return true }

        return await save(successMessage: "Workspace updated.") {
            let updated = try await appState.updateWorkspace(update)
            self.workspace = updated
            workspaceDraft = WorkspaceSettingsDraft(workspace: updated)
        }
    }

    func loadMembersAndInvitations(appState: AppState) async {
        activeLoadCount += 1
        clearMessages()
        defer { activeLoadCount -= 1 }

        async let loadedMembers = LoadOutcome.capture { try await appState.loadWorkspaceMembers() }
        async let loadedInvitations = LoadOutcome.capture { try await appState.loadWorkspaceInvitations() }

        let members = await loadedMembers
        if let value = members.value {
            workspaceMembers = value
        }
        let invitations = await loadedInvitations
        if let value = invitations.value {
            workspaceInvitations = value
        }
        if let message = members.errorMessage ?? invitations.errorMessage {
            errorMessage = message
        }
    }

    func createInvitation(_ draft: WorkspaceInvitationDraft, appState: AppState) async -> Bool {
        if let validationMessage = draft.validationMessage {
            errorMessage = validationMessage
            return false
        }

        return await save(successMessage: "Invitation sent.") {
            try await appState.createWorkspaceInvitation(
                emails: draft.emails,
                role: draft.role,
                groupIds: draft.groupIds
            )
        }
    }

    /// Shows an invitation that was just sent. Keeps the message that says it was sent.
    func refreshInvitations(appState: AppState) async {
        activeLoadCount += 1
        defer { activeLoadCount -= 1 }

        let invitations = await LoadOutcome.capture { try await appState.loadWorkspaceInvitations() }
        if let value = invitations.value {
            workspaceInvitations = value
        }
        if let message = invitations.errorMessage {
            errorMessage = "The list could not be refreshed. \(message)"
        }
    }

    func resendInvitation(_ invitation: DocmostWorkspaceInvitation, appState: AppState) async {
        _ = await save(successMessage: "Invitation resent.") {
            try await appState.resendWorkspaceInvitation(invitationId: invitation.id)
        }
    }

    func revokeInvitation(_ invitation: DocmostWorkspaceInvitation, appState: AppState) async {
        _ = await save(successMessage: "Invitation revoked.") {
            try await appState.revokeWorkspaceInvitation(invitationId: invitation.id)
            workspaceInvitations.removeAll { $0.id == invitation.id }
        }
    }

    func changeWorkspaceMemberRole(_ member: DocmostUser, role: String, appState: AppState) async {
        guard role != member.role else { return }
        _ = await save(successMessage: "Member role updated.") {
            try await appState.changeWorkspaceMemberRole(userId: member.id, role: role)
            updateWorkspaceMember(id: member.id) { $0.withRole(role) }
        }
    }

    func activateWorkspaceMember(_ member: DocmostUser, appState: AppState) async {
        _ = await save(successMessage: "Member activated.") {
            try await appState.activateWorkspaceMember(userId: member.id)
            updateWorkspaceMember(id: member.id) { $0.withDeactivationDate(nil) }
        }
    }

    func deactivateWorkspaceMember(_ member: DocmostUser, appState: AppState) async {
        _ = await save(successMessage: "Member deactivated.") {
            try await appState.deactivateWorkspaceMember(userId: member.id)
            updateWorkspaceMember(id: member.id) { $0.withDeactivationDate(.now) }
        }
    }

    func deleteWorkspaceMember(_ member: DocmostUser, appState: AppState) async {
        _ = await save(successMessage: "Member removed.") {
            try await appState.deleteWorkspaceMember(userId: member.id)
            workspaceMembers.removeAll { $0.id == member.id }
        }
    }

    func loadGroups(appState: AppState) async {
        await load {
            groups = try await appState.loadGroups()
        }
    }

    func createGroup(name: String, description: String?, appState: AppState) async -> Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedName.isEmpty == false else {
            errorMessage = "Group name is required."
            return false
        }

        return await save(successMessage: "Group created.") {
            let group = try await appState.createGroup(name: trimmedName, description: description)
            groups.append(group)
            groups.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    func deleteGroup(_ group: DocmostGroup, appState: AppState) async {
        _ = await save(successMessage: "Group deleted.") {
            try await appState.deleteGroup(groupId: group.id)
            groups.removeAll { $0.id == group.id }
        }
    }

    func filteredMembers(query: String) -> [DocmostUser] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return workspaceMembers }
        return workspaceMembers.filter { member in
            member.name.localizedStandardContains(trimmed) ||
            (member.email?.localizedStandardContains(trimmed) ?? false)
        }
    }

    func filteredGroups(query: String) -> [DocmostGroup] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return groups }
        return groups.filter { group in
            group.name.localizedStandardContains(trimmed) ||
            (group.description?.localizedStandardContains(trimmed) ?? false)
        }
    }

    func clearMessages() {
        errorMessage = nil
        statusMessage = nil
    }

    func hasWorkspaceFeature(_ feature: DocmostWorkspaceFeature) -> Bool {
        workspaceEntitlements?.contains(feature) == true
    }

    private var availableWorkspaceFeatures: Set<DocmostWorkspaceFeature> {
        Set(DocmostWorkspaceFeature.allCases.filter(hasWorkspaceFeature))
    }

    private func updateWorkspaceMember(id: String, _ change: (DocmostUser) -> DocmostUser) {
        guard let index = workspaceMembers.firstIndex(where: { $0.id == id }) else { return }
        workspaceMembers[index] = change(workspaceMembers[index])
    }

    private func load(_ operation: () async throws -> Void) async {
        activeLoadCount += 1
        clearMessages()
        defer { activeLoadCount -= 1 }

        do {
            try await operation()
        } catch {
            guard AppState.isCancellation(error) == false else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func save(successMessage: String, _ operation: () async throws -> Void) async -> Bool {
        isSaving = true
        clearMessages()
        defer { isSaving = false }

        do {
            try await operation()
            statusMessage = successMessage
            return true
        } catch {
            guard AppState.isCancellation(error) == false else { return false }
            errorMessage = error.localizedDescription
            return false
        }
    }
}
