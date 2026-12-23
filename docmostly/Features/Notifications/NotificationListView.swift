import SwiftUI

struct NotificationListView: View {
    @Environment(AppState.self) private var appState
    @Environment(NotificationStore.self) private var notificationStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.placesToolbarOnSide) private var placesToolbarOnSide
    @State private var viewModel = NotificationListViewModel()

    var body: some View {
        List {
            NotificationListControlsView(viewModel: viewModel)

            if viewModel.isLoading && viewModel.notifications.isEmpty {
                ProgressView("Loading notifications")
                    .frame(maxWidth: .infinity)
            } else if let errorMessage = viewModel.errorMessage, viewModel.notifications.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t Load Notifications", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try Again", systemImage: "arrow.clockwise", action: retry)
                }
            } else if viewModel.visibleNotifications.isEmpty {
                ContentUnavailableView(
                    viewModel.selectedFilter == .unread ? "No Unread Notifications" : "No Notifications",
                    systemImage: "bell.slash",
                    description: Text(emptyDescription)
                )
            } else {
                ForEach(viewModel.sections) { group in
                    Section(group.section.title) {
                        ForEach(group.notifications) { notification in
                            NotificationListRow(
                                notification: notification,
                                isUnread: viewModel.isUnread(notification),
                                markRead: { markRead(notification) }
                            )
                        }
                    }
                }
            }

            if viewModel.hasNextPage {
                NotificationPaginationView(
                    isLoading: viewModel.isLoadingNextPage,
                    isListLoading: viewModel.isLoading,
                    loadsAutomatically: viewModel.loadsNextPageAutomatically(
                        unreadCount: notificationStore.unreadCount
                    ),
                    errorMessage: viewModel.nextPageErrorMessage,
                    loadNextPage: loadNextPage,
                    loadOlder: loadOlder
                )
            }

            if let errorMessage = viewModel.errorMessage, viewModel.notifications.isEmpty == false {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(DocmostlyTheme.destructive)
            }
        }
        .navigationTitle("Notifications")
        .toolbar {
            ScreenActionsToolbarContent("Notification Actions", isOnSide: placesToolbarOnSide) {
                Button("Mark All as Read", systemImage: "checkmark.circle") {
                    Task {
                        await viewModel.markAllRead(appState: appState, store: notificationStore)
                    }
                }
                .disabled(notificationStore.unreadCount == 0 || viewModel.isMarkingAllRead)

                Button("Refresh", systemImage: "arrow.clockwise", action: retry)
            }
        }
        .task {
            await notificationStore.refreshUnreadCount(appState: appState)
        }
        .task(id: loadKey) {
            await viewModel.load(appState: appState)
        }
        .onChange(of: scenePhase) { _, newPhase in
            // MainShellView refreshes the unread count.
            guard newPhase == .active else { return }
            Task {
                await viewModel.load(appState: appState)
            }
        }
        .refreshable {
            await viewModel.refresh(appState: appState, store: notificationStore)
        }
    }

    private var loadKey: NotificationListLoadKey {
        NotificationListLoadKey(
            type: viewModel.selectedType,
            contentRevision: notificationStore.contentRevision
        )
    }

    private var emptyDescription: String {
        if viewModel.selectedFilter == .unread {
            return viewModel.hasNextPage && notificationStore.unreadCount > 0
                ? "Load more to continue checking older notifications."
                : "You’re all caught up."
        }
        return "Workspace activity and mentions will appear here."
    }

    private func retry() {
        Task {
            await viewModel.refresh(appState: appState, store: notificationStore)
        }
    }

    private func loadNextPage() {
        Task {
            await viewModel.loadNextPage(appState: appState)
        }
    }

    private func loadOlder() {
        Task {
            await viewModel.loadOlder(appState: appState)
        }
    }

    private func markRead(_ notification: DocmostNotification) {
        Task {
            await viewModel.markRead(notification, appState: appState, store: notificationStore)
        }
    }
}
