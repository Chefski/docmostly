import SwiftUI

struct GroupsSettingsView: View {
    @Environment(AppState.self) private var appState
    @Bindable var viewModel: SettingsManagementViewModel
    @State private var searchText = ""
    @State private var isShowingCreateGroup = false
    @State private var groupToDelete: DocmostGroup?
    @State private var isConfirmingDelete = false

    var body: some View {
        List {
            SettingsMessagesView(errorMessage: viewModel.errorMessage, statusMessage: viewModel.statusMessage)

            if viewModel.isLoading {
                ProgressView("Loading groups")
            }

            ForEach(viewModel.filteredGroups(query: searchText)) { group in
                GroupSettingsRowView(
                    group: group,
                    canManage: viewModel.canManageWorkspace,
                    isBusy: viewModel.isBusy,
                    delete: confirmDelete
                )
            }

            if viewModel.groups.isEmpty, viewModel.isLoading == false, viewModel.errorMessage == nil {
                ContentUnavailableView("No Groups", systemImage: "person.3")
            }
        }
        .navigationTitle("Groups")
        .searchable(text: $searchText, prompt: "Search groups")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Group", systemImage: "plus", action: showCreateGroup)
                    .disabled(viewModel.canManageWorkspace == false)
            }
        }
        .sheet(isPresented: $isShowingCreateGroup) {
            GroupCreateSheet(viewModel: viewModel)
        }
        .task {
            await viewModel.loadGroups(appState: appState)
        }
        .confirmationDialog("Delete Group", isPresented: $isConfirmingDelete) {
            Button("Delete", role: .destructive, action: deleteConfirmedGroup)
            Button("Cancel", role: .cancel, action: cancelDelete)
        }
    }

    private func showCreateGroup() {
        isShowingCreateGroup = true
    }

    private func confirmDelete(_ group: DocmostGroup) {
        groupToDelete = group
        isConfirmingDelete = true
    }

    private func deleteConfirmedGroup() {
        guard let groupToDelete else { return }
        Task {
            await viewModel.deleteGroup(groupToDelete, appState: appState)
            self.groupToDelete = nil
        }
    }

    private func cancelDelete() {
        groupToDelete = nil
    }
}
