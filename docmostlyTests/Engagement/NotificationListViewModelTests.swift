import Foundation
import Testing
@testable import docmostly

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct NotificationListViewModelTests {
    @Test func defaultsToAllNotifications() {
        let viewModel = NotificationListViewModel()

        #expect(viewModel.selectedType == .all)
    }

    @Test func optimisticReadUpdatesCountAndLoadedRow() async {
        let notification = makeNotification(id: "notification-1")
        let viewModel = NotificationListViewModel()
        let store = NotificationStore()
        store.reconcile(unreadCount: 2)
        viewModel.applyInitialPage(response(items: [notification]))

        await viewModel.markRead(notification, store: store) { }

        #expect(viewModel.isUnread(notification) == false)
        #expect(store.unreadCount == 1)
        #expect(viewModel.errorMessage == nil)
    }

    @Test func failedOptimisticReadRollsBackCountAndLoadedRow() async {
        let notification = makeNotification(id: "notification-1")
        let viewModel = NotificationListViewModel()
        let store = NotificationStore()
        store.reconcile(unreadCount: 2)
        viewModel.applyInitialPage(response(items: [notification]))

        await viewModel.markRead(notification, store: store) {
            throw EngagementTestError.failed
        }

        #expect(viewModel.isUnread(notification))
        #expect(store.unreadCount == 2)
        #expect(viewModel.errorMessage != nil)
    }

    @Test func markAllReadRollsBackEveryLoadedRowOnFailure() async {
        let first = makeNotification(id: "notification-1")
        let second = makeNotification(id: "notification-2")
        let viewModel = NotificationListViewModel()
        let store = NotificationStore()
        store.reconcile(unreadCount: 4)
        viewModel.applyInitialPage(response(items: [first, second]))

        await viewModel.markAllRead(store: store) {
            throw EngagementTestError.failed
        }

        #expect(viewModel.isUnread(first))
        #expect(viewModel.isUnread(second))
        #expect(store.unreadCount == 4)
    }

    @Test func replacementLoadDiscardsAnInFlightNextPage() async {
        let viewModel = NotificationListViewModel()
        viewModel.applyInitialPage(response(items: [makeNotification(id: "first")], nextCursor: "cursor-1"))
        let requests = EventCounter()
        let gate = RequestGate()

        let nextPage = Task {
            await viewModel.loadNextPage { _, _ in
                requests.increment()
                await gate.pass()
                return response(items: [makeNotification(id: "stale")])
            }
        }
        await requests.wait()
        await viewModel.load { _ in
            response(items: [makeNotification(id: "replacement")], nextCursor: "cursor-2")
        }
        #expect(viewModel.isLoadingNextPage == false)
        await gate.open()
        await nextPage.value

        #expect(viewModel.notifications.map(\.id) == ["replacement"])
        #expect(viewModel.hasNextPage)
        #expect(viewModel.isLoadingNextPage == false)
    }

    @Test func unreadFilterStopsLoadingOnceEverythingUnreadIsShown() {
        let viewModel = NotificationListViewModel()
        viewModel.applyInitialPage(response(items: [makeNotification(id: "unread")], nextCursor: "cursor-1"))
        #expect(viewModel.loadsNextPageAutomatically(unreadCount: 1))

        viewModel.selectedFilter = .unread

        #expect(viewModel.loadsNextPageAutomatically(unreadCount: 1) == false)
        #expect(viewModel.loadsNextPageAutomatically(unreadCount: 2))
    }

    @Test func unreadFilterStopsAfterSeveralPagesWithoutAnythingUnread() async {
        let viewModel = NotificationListViewModel()
        viewModel.selectedFilter = .unread
        viewModel.applyInitialPage(response(items: [], nextCursor: "0"))
        var page = 0
        let loadReadPage = {
            await viewModel.loadNextPage { _, _ in
                page += 1
                return response(items: [makeNotification(id: "read-\(page)", readAt: .now)], nextCursor: "\(page)")
            }
        }

        while viewModel.loadsNextPageAutomatically(unreadCount: 5), page < 100 {
            await loadReadPage()
        }
        #expect(page == 3)

        // Something unread shows that looking further is worthwhile.
        await viewModel.loadNextPage { _, _ in
            response(items: [makeNotification(id: "unread")], nextCursor: "older")
        }
        #expect(viewModel.loadsNextPageAutomatically(unreadCount: 5))
    }

    @Test func refreshingLoadsTheListAndTheCountOnceEach() async throws {
        let harness = SessionTestHarness { request in
            request.path.hasSuffix("unread-count") ? .json(#"{"count":4}"#) : .list([])
        }
        try await harness.signIn()
        let viewModel = NotificationListViewModel()
        let store = NotificationStore()

        await viewModel.load(appState: harness.appState)
        #expect(await harness.loader.requests.count == 1)

        await viewModel.refresh(appState: harness.appState, store: store)
        #expect(await harness.loader.requests.count == 3)
        #expect(store.unreadCount == 4)
    }

    private func response(
        items: [DocmostNotification],
        nextCursor: String? = nil
    ) -> PaginatedResponse<DocmostNotification> {
        PaginatedResponse(
            items: items,
            meta: PaginationMeta(
                limit: 30,
                hasNextPage: nextCursor != nil,
                hasPrevPage: false,
                nextCursor: nextCursor,
                prevCursor: nil
            )
        )
    }

    private func makeNotification(id: String, readAt: Date? = nil) -> DocmostNotification {
        DocmostNotification(
            id: id,
            userId: "user-1",
            workspaceId: "workspace-1",
            type: .pageUpdated,
            actorId: nil,
            pageId: "page-1",
            spaceId: "space-1",
            commentId: nil,
            data: nil,
            readAt: readAt,
            emailedAt: nil,
            archivedAt: nil,
            createdAt: .now,
            actor: nil,
            page: DocmostNotificationPage(id: "page-1", title: "Roadmap", slugId: "roadmap", icon: nil),
            space: DocmostNotificationSpace(id: "space-1", name: "Product", slug: "product"),
            comment: nil
        )
    }
}

private enum EngagementTestError: Error {
    case failed
}
