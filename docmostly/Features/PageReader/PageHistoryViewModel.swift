import Foundation
import Observation

@MainActor
@Observable
final class PageHistoryViewModel {
    private(set) var versions: [DocmostPageHistory] = []
    private(set) var selectedVersion: DocmostPageHistory?
    private(set) var selectedDocument = NativeEditorDocument()
    private(set) var isLoadingList = false
    private(set) var isLoadingSelection = false
    private(set) var isRestoring = false
    private(set) var hasMoreVersions = false
    private(set) var nextCursor: String?
    private(set) var listErrorMessage: String?
    private(set) var selectionErrorMessage: String?
    var restoreErrorMessage: String?
    var pendingRestoreVersion: DocmostPageHistory?

    var canRequestRestoreConfirmation: Bool {
        selectedVersion?.content != nil && isRestoring == false
    }

    func loadInitial(pageID: String, appState: AppState) async {
        versions = []
        selectedVersion = nil
        selectedDocument = NativeEditorDocument()
        selectionErrorMessage = nil
        nextCursor = nil
        hasMoreVersions = false
        await loadNextPage(pageID: pageID, appState: appState)
    }

    func loadNextPage(pageID: String, appState: AppState) async {
        guard isLoadingList == false else { return }
        guard versions.isEmpty || hasMoreVersions else { return }

        isLoadingList = true
        listErrorMessage = nil

        do {
            let response = try await appState.loadPageHistory(pageId: pageID, cursor: nextCursor)
            let existingIDs = Set(versions.map(\.id))
            versions.append(contentsOf: response.items.filter { existingIDs.contains($0.id) == false })
            nextCursor = response.meta.nextCursor
            hasMoreVersions = response.meta.hasNextPage
        } catch {
            isLoadingList = false
            guard AppState.isCancellation(error) == false else { return }
            listErrorMessage = error.localizedDescription
            return
        }

        // The list is done before its first version loads, so the next page can load in the meantime.
        isLoadingList = false
        if selectedVersion == nil, let firstVersion = versions.first {
            await selectVersion(firstVersion.id, appState: appState)
        }
    }

    func selectVersion(_ versionID: String, appState: AppState) async {
        guard selectedVersion?.id != versionID || selectionErrorMessage != nil else { return }
        guard let summary = versions.first(where: { $0.id == versionID }) else { return }

        selectedVersion = summary
        selectedDocument = NativeEditorDocument(proseMirrorDocument: summary.content ?? ProseMirrorDocument())
        isLoadingSelection = true
        selectionErrorMessage = nil
        // A version that was selected in the meantime has its own spinner, content, and error.
        defer {
            if selectedVersion?.id == versionID {
                isLoadingSelection = false
            }
        }

        do {
            let detail = try await appState.loadPageHistoryInfo(historyId: versionID)
            guard selectedVersion?.id == versionID else { return }
            selectedVersion = detail
            selectedDocument = NativeEditorDocument(proseMirrorDocument: detail.content ?? ProseMirrorDocument())
            if let index = versions.firstIndex(where: { $0.id == detail.id }) {
                versions[index] = detail
            }
        } catch {
            guard selectedVersion?.id == versionID, AppState.isCancellation(error) == false else { return }
            selectionErrorMessage = error.localizedDescription
        }
    }

    func requestRestoreConfirmation() {
        pendingRestoreVersion = selectedVersion
    }

    func cancelRestoreConfirmation() {
        pendingRestoreVersion = nil
    }

    func restoreConfirmed(
        editorViewModel: NativeRichEditorViewModel,
        appState: AppState
    ) async -> Bool {
        guard let version = pendingRestoreVersion, let content = version.content else {
            return false
        }
        guard editorViewModel.canEdit else {
            restoreErrorMessage = "You do not have permission to restore this page."
            pendingRestoreVersion = nil
            return false
        }
        guard isRestoring == false else { return false }

        isRestoring = true
        restoreErrorMessage = nil
        defer {
            isRestoring = false
            pendingRestoreVersion = nil
        }

        let preRestoreSnapshot = editorViewModel.makeHistorySnapshot()

        do {
            try await editorViewModel.waitForPendingCRDTLocalChange()
            editorViewModel.applyServerHistorySnapshot(title: version.title, document: content)
            if editorViewModel.canSave {
                guard await editorViewModel.save(appState: appState) else {
                    restoreErrorMessage = editorViewModel.saveErrorMessage ?? "Could not restore this version."
                    editorViewModel.restoreEditingSnapshot(preRestoreSnapshot)
                    return false
                }
            } else if editorViewModel.title != editorViewModel.lastSavedTitle ||
                        editorViewModel.document != editorViewModel.lastSavedDocument {
                restoreErrorMessage = "Could not restore this version because it is not currently saveable."
                editorViewModel.restoreEditingSnapshot(preRestoreSnapshot)
                return false
            }
            return true
        } catch {
            restoreErrorMessage = error.localizedDescription
            return false
        }
    }
}
