import Foundation
import SwiftData
import Testing
@testable import docmostly

/// Which queued changes a replay pass sends, and what a failure does to the others.
@MainActor
struct OfflineReplayPassTests {
    @Test func aRefusedChangeDoesNotHoldUpOtherPages() async throws {
        let harness = SessionTestHarness { request in
            request.path == "/api/pages/labels/add" ? .status(403) : .empty
        }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.labels(page: "refused"))
        try await harness.appState.queueOfflineMutation(Self.move("other"))

        await harness.replay()

        #expect(try await harness.pendingChanges() == [Self.labels(page: "refused")])
        #expect(harness.appState.pendingOfflineMutationCount == 1)
        let refused = try #require(harness.appState.unsentOfflineChanges.first)
        #expect(refused.payload == Self.labels(page: "refused"))
        #expect(refused.errorMessage?.isEmpty == false)
        #expect(harness.appState.isOffline == false)
    }

    @Test func aRefusedChangeIsNotSentAgainUntilItIsDueOrRetried() async throws {
        let isAllowed = StatusFlag()
        let harness = SessionTestHarness { _ in
            await isAllowed.value ? .json("[]") : .status(422)
        }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.labels(page: "page-1"))

        await harness.replay()
        await harness.replay()
        await harness.replay()
        #expect(await harness.loader.requests.count == 1)

        await isAllowed.set()
        let change = try #require(harness.appState.unsentOfflineChanges.first)
        try await harness.appState.retryUnsentChange(id: change.id)

        #expect(await harness.loader.requests.count == 2)
        #expect(harness.appState.unsentOfflineChanges.isEmpty)
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func retryingAChangeThatFailsAgainKeepsIt() async throws {
        let harness = SessionTestHarness { _ in .status(403) }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.labels(page: "page-1"))
        await harness.replay()

        let change = try #require(harness.appState.unsentOfflineChanges.first)
        try await harness.appState.retryUnsentChange(id: change.id)

        #expect(harness.appState.unsentOfflineChanges.map(\.id) == [change.id])
        #expect(try harness.queue.pending(scope: harness.scope()).first?.isDue(at: .now) == false)
    }

    @Test func laterChangesToTheSamePageWaitAndFollowInOrder() async throws {
        let isAllowed = StatusFlag()
        let harness = SessionTestHarness { request in
            guard await isAllowed.value else { return .status(403) }
            return request.path == "/api/pages/move" ? .empty : .json("[]")
        }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.labels(page: "page-1"))
        try await harness.appState.queueOfflineMutation(Self.move("page-1"))

        await harness.replay()
        #expect(await harness.loader.requests.count == 1)
        let refused = try #require(harness.appState.unsentOfflineChanges.first)
        #expect(harness.appState.unsentOfflineChanges.count == 1)
        #expect(refused.waitingChangeCount == 1)

        await isAllowed.set()
        try await harness.appState.retryUnsentChange(id: refused.id)
        #expect(await harness.loader.requestedPaths.last == "/api/pages/move")
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func discardingARefusedChangeSendsWhatWaitedBehindIt() async throws {
        let harness = SessionTestHarness { request in
            request.path == "/api/pages/move" ? .empty : .status(403)
        }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.labels(page: "page-1"))
        try await harness.appState.queueOfflineMutation(Self.move("page-1"))
        await harness.replay()

        let refused = try #require(harness.appState.unsentOfflineChanges.first)
        try await harness.appState.discardUnsentChange(id: refused.id)
        await harness.appState.offlineReplayTask?.value

        #expect(harness.appState.unsentOfflineChanges.isEmpty)
        #expect(await harness.loader.requestedPaths.last == "/api/pages/move")
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func aServerErrorStopsThePassButNotTheNextOne() async throws {
        let harness = SessionTestHarness { request in
            request.path == "/api/pages/move" ? .empty : .status(500)
        }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.labels(page: "broken"))
        try await harness.appState.queueOfflineMutation(Self.move("other"))

        await harness.replay()
        #expect(await harness.loader.requests.count == 1)
        #expect(harness.appState.isOffline == false)

        await harness.replay()
        #expect(await harness.loader.requestedPaths.last == "/api/pages/move")
        #expect(try await harness.pendingChanges() == [Self.labels(page: "broken")])
    }

    @Test func beingOfflineDoesNotCountAgainstAChange() async throws {
        let harness = SessionTestHarness { _ in throw URLError(.notConnectedToInternet) }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.labels(page: "page-1"))
        try await harness.appState.queueOfflineMutation(Self.move("page-2"))

        await harness.replay()

        #expect(await harness.loader.requests.count == 1)
        #expect(harness.appState.isOffline)
        #expect(harness.appState.unsentOfflineChanges.isEmpty)
        #expect(try harness.queue.pending(scope: harness.scope()).allSatisfy { $0.attemptCount == 0 })
    }

    @Test func aCancelledRequestDoesNotMeanOffline() async throws {
        let harness = SessionTestHarness { _ in throw URLError(.cancelled) }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.move("page-1"))

        await harness.replay()

        #expect(harness.appState.isOffline == false)
        #expect(harness.appState.unsentOfflineChanges.isEmpty)
        #expect(harness.appState.pendingOfflineMutationCount == 1)
    }

    @Test func aRejectedMoveIsKeptAndShown() async throws {
        let harness = SessionTestHarness { _ in .status(404) }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.move("page-1"))

        await harness.replay()

        #expect(harness.appState.unsentOfflineChanges.map(\.payload) == [Self.move("page-1")])
    }

    @Test func aPassThatOutlivesItsSessionLeavesTheNextOneAlone() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            guard request.path == "/api/pages/move" else { return .empty }
            await gate.pass()
            return .status(403)
        }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.move("page-1"))
        harness.appState.scheduleOfflineQueueReconciliation()
        let stalePass = try #require(harness.appState.offlineReplayTask)
        await gate.waitForArrivals()

        await harness.appState.logout()
        try await harness.signIn(userID: "user-2")
        harness.appState.statusMessage = nil
        await gate.open()
        await stalePass.value

        #expect(harness.appState.pendingOfflineMutationCount == 0)
        #expect(harness.appState.unsentOfflineChanges.isEmpty)
        #expect(harness.appState.statusMessage == nil)
        let kept = try harness.queue.pending(scope: harness.scope())
        #expect(kept.map(\.payload) == [Self.move("page-1")])
        #expect(kept.first?.attemptCount == 0)
    }

    /// The request of a cancelled pass may still arrive, so sending the change again meanwhile could apply it twice.
    @Test func aPassWaitsForTheCancelledOneBeforeIt() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { _ in
            await gate.pass()
            return .empty
        }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.move("page-1"))
        harness.appState.scheduleOfflineQueueReconciliation()
        await gate.waitForArrivals()
        harness.appState.cancelOfflineReplay()
        harness.appState.scheduleOfflineQueueReconciliation()
        let currentPass = try #require(harness.appState.offlineReplayTask)
        for _ in 0..<100 {
            await Task.yield()
        }
        #expect(await gate.arrivals == 1)
        #expect(harness.appState.offlineReplayTask == currentPass)

        await gate.open()
        await currentPass.value

        #expect(await gate.arrivals == 1)
        #expect(harness.appState.offlineReplayTask == nil)
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func aMoveIsSentDirectlyWhileAnUnrelatedChangeIsStuck() async throws {
        let harness = SessionTestHarness { request in
            request.path == "/api/pages/move" ? .empty : .status(403)
        }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.labels(page: "stuck"))
        await harness.replay()

        try await harness.appState.movePage(PageTreeMovePayload(pageId: "free", parentPageId: nil, position: "a1"))
        #expect(try await harness.pendingChanges() == [Self.labels(page: "stuck")])

        try await harness.appState.movePage(PageTreeMovePayload(pageId: "stuck", parentPageId: nil, position: "a1"))
        #expect(try await harness.pendingChanges() == [Self.labels(page: "stuck"), Self.move("stuck")])
    }

    @Test func anOnlineChangeReplacesTheQueuedOneItUndoes() async throws {
        let harness = SessionTestHarness { _ in .json(#"{"watching":false}"#) }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(.watchPage(pageId: "page-1"))

        _ = try await harness.appState.unwatchPage(pageId: "page-1")
        await harness.appState.offlineReplayTask?.value

        #expect(await harness.loader.requestedPaths == ["/api/pages/unwatch"])
        #expect(try await harness.pendingChanges().isEmpty)
    }

    @Test func anUnreadableChangeBlocksNeitherTheQueueNorOnlinePages() async throws {
        let harness = SessionTestHarness { request in
            request.path == "/api/pages/info"
                ? .json(#"{"id":"page-1","slugId":"page-1","title":"Server","spaceId":"space-1"}"#)
                : .empty
        }
        try insertUnreadableChange(into: harness)
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.move("page-2"))

        await harness.replay()
        let page = try await harness.appState.loadEditablePage(idOrSlugId: "page-1")

        #expect(page.title == "Server")
        #expect(try await harness.pendingChanges().isEmpty)
        let unreadable = try #require(harness.appState.unsentOfflineChanges.first)
        #expect(unreadable.id == "unreadable")
        #expect(unreadable.canRetry == false)

        try await harness.appState.queueOfflineMutation(
            .updatePageMetadata(pageId: "page-1", title: "Local", baseTitle: "Server")
        )
        #expect(try ModelContext(harness.container).fetchCount(FetchDescriptor<QueuedOfflineMutation>()) == 2)

        try await harness.appState.discardUnsentChange(id: "unreadable")
        #expect(harness.appState.unsentOfflineChanges.isEmpty)
    }

    @Test func aQueuedBodyEditDoesNotHideANewerServerTitle() async throws {
        let harness = SessionTestHarness { _ in
            .json(#"{"id":"page-1","slugId":"page-1","title":"Renamed","spaceId":"space-1"}"#)
        }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(
            .updatePageMetadata(pageId: "page-1", title: "Old", baseTitle: "Old")
        )
        #expect(try await harness.appState.loadEditablePage(idOrSlugId: "page-1").title == "Renamed")

        try await harness.appState.queueOfflineMutation(
            .updatePageMetadata(pageId: "page-1", title: "Mine", baseTitle: "Renamed")
        )
        #expect(try await harness.appState.loadEditablePage(idOrSlugId: "page-1").title == "Mine")
    }

    @Test func discardingARejectedTitleBringsBackTheOldOne() async throws {
        let harness = SessionTestHarness { _ in .status(403) }
        try harness.storedCache.saveEditablePage(
            DocmostEditablePage(
                id: "page-1", slugId: "page-1", title: "Rejected", content: ProseMirrorDocument(), icon: nil,
                spaceId: "space-1", updatedAt: nil, permissions: nil, lastUpdatedBy: nil
            ),
            scope: harness.scope()
        )
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(
            .updatePageMetadata(pageId: "page-1", title: "Rejected", baseTitle: "Original")
        )
        await harness.replay()

        let change = try #require(harness.appState.unsentOfflineChanges.first)
        try await harness.appState.discardUnsentChange(id: change.id)

        #expect(try harness.storedCache.loadEditablePage(idOrSlugId: "page-1", scope: harness.scope())?.title
            == "Original")
        // Page lists that are open show the title of the last saved change.
        #expect(harness.appState.pageChangeLog.changes(after: 0).last == .saved(pageID: "page-1", title: "Original"))
    }

    @Test func aChangeIsSentWhenItIsDueWithoutAnyOtherRequest() async throws {
        let isAllowed = StatusFlag()
        let timer = RequestGate()
        let harness = SessionTestHarness { _ in await isAllowed.value ? .empty : .status(403) }
        let pauses = PauseLog()
        harness.appState.offlineReplaySleep = { duration in
            await pauses.append(duration)
            await timer.pass()
            try Task.checkCancellation()
        }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.move("page-1"))
        await harness.replay()
        await timer.waitForArrivals()
        await isAllowed.set()
        #expect(harness.appState.unsentOfflineChanges.count == 1)
        try harness.queue.resetBackoff(
            id: try #require(harness.appState.unsentOfflineChanges.first).id,
            scope: harness.scope()
        )
        harness.appState.nextOfflineReplayAt = .distantPast

        let wakeUp = try #require(harness.appState.offlineReplayWakeUp)
        await timer.open()
        await wakeUp.value
        await harness.appState.offlineReplayTask?.value

        #expect(try await harness.pendingChanges().isEmpty)
        #expect(harness.appState.offlineReplayWakeUp == nil)
        #expect(await pauses.durations.allSatisfy { $0 > .seconds(1) })
    }

    @Test func theWakeUpEndsWithItsSession() async throws {
        let timer = RequestGate()
        let harness = SessionTestHarness { request in
            request.path == "/api/pages/move" ? .status(403) : .empty
        }
        harness.appState.offlineReplaySleep = { _ in await timer.pass() }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.move("page-1"))
        await harness.replay()
        let wakeUp = try #require(harness.appState.offlineReplayWakeUp)
        await harness.appState.logout()
        #expect(harness.appState.offlineReplayWakeUp == nil)

        try harness.queue.enqueue(Self.move("page-2"), scope: harness.scope(userID: "user-2"))
        try await harness.signIn(userID: "user-2")
        let nextWakeUp = harness.appState.offlineReplayWakeUp
        #expect(nextWakeUp != wakeUp)
        await timer.open()
        await wakeUp.value

        #expect(try harness.queue.pending(scope: harness.scope()).first?.attemptCount == 1)
    }

    @Test func waitingChangesAreNotReportedAsSent() async throws {
        let harness = SessionTestHarness { _ in .status(500) }
        try await harness.signIn()
        try await harness.appState.queueOfflineMutation(Self.labels(page: "refused"))
        await harness.replay()
        try await harness.appState.queueOfflineMutation(Self.move("other"))
        #expect(harness.appState.offlineQueueSummary == OfflineQueueSummary(failedCount: 1, waitingCount: 1))

        let refused = try #require(harness.appState.unsentOfflineChanges.first)
        try await harness.appState.discardUnsentChange(id: refused.id)

        let summary = harness.appState.offlineQueueSummary
        #expect(summary == OfflineQueueSummary(failedCount: 0, waitingCount: 1))
        #expect(summary.descriptionWithoutFailures == "1 change is waiting to be sent.")
        #expect(OfflineQueueSummary(failedCount: 0, waitingCount: 0).descriptionWithoutFailures
            == "Everything you changed was sent to the server.")
    }

    @Test func waitingTimesGrowUpToALimit() {
        #expect([1, 2, 3].map(OfflineMutationBackoff.delay(afterAttempt:)) == [60, 120, 240])
        #expect(OfflineMutationBackoff.delay(afterAttempt: 1_000) == OfflineMutationBackoff.maximumDelay)
    }

    private func insertUnreadableChange(into harness: SessionTestHarness) throws {
        let context = ModelContext(harness.container)
        let mutation = QueuedOfflineMutation(
            id: "unreadable",
            payload: .updatePageMetadata(pageId: "page-1", title: "", baseTitle: nil),
            scope: harness.scope(),
            payloadData: Data(#"{"fromAnotherVersion":{}}"#.utf8),
            replayOrder: 0
        )
        context.insert(mutation)
        try context.save()
    }

    private static func labels(page pageID: String) -> OfflineMutationPayload {
        .addPageLabels(pageId: pageID, labels: [OfflinePageLabel(pageId: pageID, name: "ios")])
    }

    private static func move(_ pageID: String) -> OfflineMutationPayload {
        .movePage(pageId: pageID, parentPageId: nil, position: "a1")
    }
}

private actor PauseLog {
    private(set) var durations: [Duration] = []

    func append(_ duration: Duration) {
        durations.append(duration)
    }
}

private actor StatusFlag {
    private(set) var value = false

    func set() {
        value = true
    }
}
