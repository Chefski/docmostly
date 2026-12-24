import Foundation
import Observation

@MainActor
@Observable
final class NotificationListViewModel {
    private static let pageSize = 30
    /// Older pages without anything unread that load before the reader has to ask for more.
    private static let maximumPagesWithoutUnread = 3

    private var pages = CursorPageAccumulator<DocmostNotification>()
    private(set) var locallyReadIDs: Set<String> = []
    @ObservationIgnored private var loadRequestID: UUID?
    @ObservationIgnored private var paginationGeneration: UInt = 0
    private var pagesWithoutUnread = 0

    var selectedType: NotificationListType = .all
    var selectedFilter: NotificationFilter = .all {
        didSet {
            pagesWithoutUnread = 0
        }
    }
    var isLoading = false
    var isLoadingNextPage = false
    var isMarkingAllRead = false
    var markingReadIDs: Set<String> = []
    var errorMessage: String?
    var nextPageErrorMessage: String?

    var notifications: [DocmostNotification] {
        pages.items
    }

    var visibleNotifications: [DocmostNotification] {
        switch selectedFilter {
        case .all:
            notifications
        case .unread:
            notifications.filter(isUnread)
        }
    }

    var sections: [NotificationSectionGroup] {
        let grouped = Dictionary(grouping: visibleNotifications) {
            NotificationTimeSection.section(for: $0.createdAt)
        }
        return NotificationTimeSection.allCases.compactMap { section in
            guard let notifications = grouped[section], notifications.isEmpty == false else { return nil }
            return NotificationSectionGroup(section: section, notifications: notifications)
        }
    }

    var hasNextPage: Bool {
        pages.hasNextPage
    }

    /// The server cannot filter by unread, so looking for unread items means loading everything in between.
    func loadsNextPageAutomatically(unreadCount: Int) -> Bool {
        switch selectedFilter {
        case .all:
            true
        case .unread:
            visibleNotifications.count < unreadCount && pagesWithoutUnread < Self.maximumPagesWithoutUnread
        }
    }

    func isUnread(_ notification: DocmostNotification) -> Bool {
        notification.isUnread && locallyReadIDs.contains(notification.id) == false
    }

    /// Refreshes the list and the unread count together.
    func refresh(appState: AppState, store: NotificationStore) async {
        async let count: Void = store.refreshUnreadCount(appState: appState)
        await load(appState: appState)
        await count
    }

    func load(appState: AppState) async {
        await load { type in
            try await appState.loadNotifications(type: type, limit: Self.pageSize)
        }
    }

    func load(
        operation: (NotificationListType) async throws -> PaginatedResponse<DocmostNotification>
    ) async {
        let requestID = UUID()
        let requestedType = selectedType
        paginationGeneration &+= 1
        isLoadingNextPage = false
        loadRequestID = requestID
        isLoading = true
        errorMessage = nil
        nextPageErrorMessage = nil
        defer {
            if loadRequestID == requestID {
                isLoading = false
            }
        }

        let outcome = await LoadOutcome.capture { try await operation(requestedType) }
        guard Task.isCancelled == false, loadRequestID == requestID, selectedType == requestedType else { return }

        if let response = outcome.value {
            applyInitialPage(response)
        }
        errorMessage = outcome.errorMessage
    }

    /// Continues past the pages that `loadsNextPageAutomatically` stopped at.
    func loadOlder(appState: AppState) async {
        pagesWithoutUnread = 0
        await loadNextPage(appState: appState)
    }

    func loadNextPage(appState: AppState) async {
        await loadNextPage { type, cursor in
            try await appState.loadNotifications(type: type, cursor: cursor, limit: Self.pageSize)
        }
    }

    func loadNextPage(
        operation: (NotificationListType, String) async throws -> PaginatedResponse<DocmostNotification>
    ) async {
        guard isLoading == false, isLoadingNextPage == false, let cursor = pages.nextCursor else { return }
        let requestedType = selectedType
        let generation = paginationGeneration
        isLoadingNextPage = true
        nextPageErrorMessage = nil
        defer {
            if paginationGeneration == generation {
                isLoadingNextPage = false
            }
        }

        let outcome = await LoadOutcome.capture { try await operation(requestedType, cursor) }
        guard Task.isCancelled == false,
              paginationGeneration == generation,
              selectedType == requestedType else { return }

        if let response = outcome.value {
            applyNextPage(response, requestedCursor: cursor)
        }
        nextPageErrorMessage = outcome.errorMessage
    }

    func markRead(
        _ notification: DocmostNotification,
        appState: AppState,
        store: NotificationStore
    ) async {
        await markRead(notification, store: store) {
            try await appState.markNotificationsRead(notificationIds: [notification.id])
        }
        if errorMessage == nil {
            await store.refreshUnreadCount(appState: appState)
        }
    }

    func markAllRead(appState: AppState, store: NotificationStore) async {
        await markAllRead(store: store) {
            try await appState.markAllNotificationsRead()
        }
        if errorMessage == nil {
            await refresh(appState: appState, store: store)
        }
    }

    func applyInitialPage(_ response: PaginatedResponse<DocmostNotification>) {
        pages.replace(with: response)
        pagesWithoutUnread = 0
        locallyReadIDs = locallyReadIDs.filter { id in
            response.items.contains { $0.id == id && $0.isUnread }
        }
    }

    func applyNextPage(
        _ response: PaginatedResponse<DocmostNotification>,
        requestedCursor: String
    ) {
        let previousVisibleCount = visibleNotifications.count
        pages.append(response, requestedCursor: requestedCursor)
        pagesWithoutUnread = visibleNotifications.count > previousVisibleCount ? 0 : pagesWithoutUnread + 1
    }

    func markRead(
        _ notification: DocmostNotification,
        store: NotificationStore,
        operation: () async throws -> Void
    ) async {
        guard isUnread(notification) else { return }
        guard markingReadIDs.insert(notification.id).inserted else { return }

        let previousUnreadCount = store.applyOptimisticRead()
        locallyReadIDs.insert(notification.id)
        errorMessage = nil
        defer { markingReadIDs.remove(notification.id) }

        do {
            try await operation()
        } catch is CancellationError {
            locallyReadIDs.remove(notification.id)
            store.restoreUnreadCount(previousUnreadCount)
        } catch {
            locallyReadIDs.remove(notification.id)
            store.restoreUnreadCount(previousUnreadCount)
            errorMessage = error.localizedDescription
        }
    }

    func markAllRead(
        store: NotificationStore,
        operation: () async throws -> Void
    ) async {
        guard isMarkingAllRead == false else { return }

        isMarkingAllRead = true
        let previousLocallyReadIDs = locallyReadIDs
        let previousUnreadCount = store.applyOptimisticMarkAllRead()
        locallyReadIDs.formUnion(notifications.lazy.filter(\.isUnread).map(\.id))
        errorMessage = nil
        defer { isMarkingAllRead = false }

        do {
            try await operation()
        } catch is CancellationError {
            locallyReadIDs = previousLocallyReadIDs
            store.restoreUnreadCount(previousUnreadCount)
        } catch {
            locallyReadIDs = previousLocallyReadIDs
            store.restoreUnreadCount(previousUnreadCount)
            errorMessage = error.localizedDescription
        }
    }
}

nonisolated struct NotificationSectionGroup: Identifiable, Sendable {
    let section: NotificationTimeSection
    let notifications: [DocmostNotification]

    var id: NotificationTimeSection { section }
}

/// What the notification list shows. A change of either part needs a single new load.
nonisolated struct NotificationListLoadKey: Hashable, Sendable {
    let type: NotificationListType
    let contentRevision: Int
}
