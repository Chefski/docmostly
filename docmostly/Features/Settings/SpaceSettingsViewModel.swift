import Foundation
import Observation

@MainActor
@Observable
final class SpaceSettingsViewModel {
    var space: DocmostSpace
    var draft: SpaceSettingsDraft
    var members: [DocmostSpaceMember] = []
    var isLoading = false
    var isSaving = false
    var isDeleting = false
    var isLoadingWatchStatus = false
    var isTogglingWatch = false
    var isWatchingSpace = false
    var errorMessage: String?
    var statusMessage: String?

    init(space: DocmostSpace) {
        self.space = space
        draft = SpaceSettingsDraft(space: space)
    }

    /// Changes to the member list wait for its load, which would otherwise replace them with older rows.
    var isBusy: Bool {
        isLoading || isSaving
    }

    var canSave: Bool {
        draft.validationMessage == nil && draft.hasChanges(comparedTo: space)
    }

    func load(appState: AppState) async {
        clearMessages()
        async let membersError = loadMembers(appState: appState)
        async let watchStatusError = loadWatchStatus(appState: appState)

        let errors = await (members: membersError, watchStatus: watchStatusError)
        if let message = errors.members ?? errors.watchStatus {
            errorMessage = message
        }
    }

    /// Returns the message to show when the load failed.
    private func loadMembers(appState: AppState) async -> String? {
        isLoading = true
        defer { isLoading = false }

        let outcome = await LoadOutcome.capture { try await appState.loadSpaceMembers(spaceId: space.id) }
        if let value = outcome.value {
            members = value
        }
        return outcome.errorMessage
    }

    /// Returns the message to show when the load failed.
    private func loadWatchStatus(appState: AppState) async -> String? {
        isLoadingWatchStatus = true
        defer { isLoadingWatchStatus = false }

        let outcome = await LoadOutcome.capture { try await appState.loadSpaceWatchStatus(spaceId: space.id) }
        if let value = outcome.value {
            isWatchingSpace = value.watching
        }
        return outcome.errorMessage
    }

    func save(appState: AppState) async -> Bool {
        if let validationMessage = draft.validationMessage {
            errorMessage = validationMessage
            return false
        }

        let update = draft.updateValues(comparedTo: space)
        guard update.hasChanges else { return true }

        isSaving = true
        clearMessages()
        defer { isSaving = false }

        do {
            let updated = try await appState.updateSpace(
                spaceId: space.id,
                update: update
            )
            space = updated
            draft = SpaceSettingsDraft(space: updated)
            statusMessage = "Space updated."
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func delete(appState: AppState) async -> Bool {
        isDeleting = true
        clearMessages()
        defer { isDeleting = false }

        do {
            try await appState.deleteSpace(spaceId: space.id)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func changeMemberRole(_ member: DocmostSpaceMember, role: String, appState: AppState) async {
        guard role != member.role else { return }

        await saveMemberChange(successMessage: "Member role updated.") {
            try await appState.changeSpaceMemberRole(
                spaceId: space.id,
                role: role,
                userId: member.type == "user" ? member.id : nil,
                groupId: member.type == "group" ? member.id : nil
            )
            if let index = members.firstIndex(where: { $0.id == member.id && $0.type == member.type }) {
                members[index] = members[index].withRole(role)
            }
        }
    }

    func removeMember(_ member: DocmostSpaceMember, appState: AppState) async {
        await saveMemberChange(successMessage: "Member removed.") {
            try await appState.removeSpaceMember(
                spaceId: space.id,
                userId: member.type == "user" ? member.id : nil,
                groupId: member.type == "group" ? member.id : nil
            )
            members.removeAll { $0.id == member.id && $0.type == member.type }
        }
    }

    func addMembers(role: String, userIds: [String], groupIds: [String], appState: AppState) async -> Bool {
        guard userIds.isEmpty == false || groupIds.isEmpty == false else {
            errorMessage = "Select at least one user or group."
            return false
        }

        isSaving = true
        clearMessages()
        defer { isSaving = false }

        do {
            try await appState.addSpaceMembers(spaceId: space.id, role: role, userIds: userIds, groupIds: groupIds)
            statusMessage = "Members added."
            return true
        } catch {
            guard AppState.isCancellation(error) == false else { return false }
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Shows members that were just added. Keeps the message that says they were added.
    func refreshMembers(appState: AppState) async {
        if let message = await loadMembers(appState: appState) {
            errorMessage = "The list could not be refreshed. \(message)"
        }
    }

    func setWatchingSpace(_ shouldWatch: Bool, appState: AppState) async {
        guard isTogglingWatch == false else { return }
        guard shouldWatch != isWatchingSpace else { return }

        isTogglingWatch = true
        clearMessages()
        defer { isTogglingWatch = false }

        do {
            let response = if shouldWatch {
                try await appState.watchSpace(spaceId: space.id)
            } else {
                try await appState.unwatchSpace(spaceId: space.id)
            }
            isWatchingSpace = response.watching
            statusMessage = response.watching ? "Space watch enabled." : "Space watch disabled."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func filteredMembers(query: String) -> [DocmostSpaceMember] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return members }
        return members.filter { member in
            member.name.localizedStandardContains(trimmed) ||
            (member.email?.localizedStandardContains(trimmed) ?? false)
        }
    }

    private func saveMemberChange(
        successMessage: String,
        operation: () async throws -> Void
    ) async {
        isSaving = true
        clearMessages()
        defer { isSaving = false }

        do {
            try await operation()
            statusMessage = successMessage
        } catch {
            guard AppState.isCancellation(error) == false else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func clearMessages() {
        errorMessage = nil
        statusMessage = nil
    }
}
