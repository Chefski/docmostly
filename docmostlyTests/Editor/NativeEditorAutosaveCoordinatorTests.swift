import Foundation
import Testing
@testable import docmostly

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct NativeEditorAutosaveCoordinatorTests {
    @Test func debounceCoalescesRapidEditRequests() async {
        let delay = ControlledAutosaveDelay()
        let coordinator = NativeEditorAutosaveCoordinator(waitForDebounce: delay.wait)
        let operations = EventCounter()

        coordinator.schedule {
            operations.increment()
        }
        await delay.waitForWaiterCount(1)
        coordinator.schedule {
            operations.increment()
        }
        await delay.waitForWaiterCount(2)
        coordinator.schedule {
            operations.increment()
        }
        await delay.waitForWaiterCount(3)

        delay.resumeAll()
        await operations.wait()

        #expect(operations.count == 1)
    }

    @Test func inFlightPersistenceIsNotCancelledAndRunsOneFollowUp() async {
        let delay = ControlledAutosaveDelay()
        let saver = ControlledAutosaveSaver()
        let coordinator = NativeEditorAutosaveCoordinator(waitForDebounce: delay.wait)

        coordinator.schedule {
            await saver.save()
        }
        await delay.waitForWaiterCount(1)
        delay.resumeAll()
        await saver.waitForInvocationCount(1)

        coordinator.schedule {
            await saver.save()
        }
        await delay.waitForWaiterCount(1)
        coordinator.schedule {
            await saver.save()
        }
        await delay.waitForWaiterCount(2)
        delay.resumeAll()
        await Task.yield()

        #expect(saver.invocationCount == 1)
        #expect(saver.cancellationAtStart == [false])

        saver.completeNext()
        await saver.waitForInvocationCount(2)

        #expect(saver.invocationCount == 2)
        #expect(saver.cancellationAtStart == [false, false])
        #expect(saver.cancellationAtCompletion == [false])

        saver.completeNext()
        await saver.completions.wait(for: 2)
        #expect(saver.cancellationAtCompletion == [false, false])
    }

    @Test func flushStartsImmediatelyAndInvalidatesPendingDebounce() async {
        let delay = ControlledAutosaveDelay()
        let coordinator = NativeEditorAutosaveCoordinator(waitForDebounce: delay.wait)
        let operations = EventCounter()

        coordinator.schedule {
            operations.increment()
        }
        await delay.waitForWaiterCount(1)
        coordinator.flush {
            operations.increment()
        }
        await operations.wait()

        delay.resumeAll()
        await Task.yield()

        #expect(operations.count == 1)
    }

    @Test func boundedWaitCompletesWithPersistence() async {
        let saver = ControlledAutosaveSaver()
        let coordinator = NativeEditorAutosaveCoordinator()

        coordinator.flush {
            await saver.save()
        }
        await saver.waitForInvocationCount(1)
        let waitTask = Task {
            await coordinator.waitForCurrentPersistence(timeout: .seconds(60))
        }

        saver.completeNext()

        #expect(await waitTask.value)
    }

    @Test func cancellingBoundedWaitDoesNotCancelPersistence() async {
        let saver = ControlledAutosaveSaver()
        let coordinator = NativeEditorAutosaveCoordinator()

        coordinator.flush {
            await saver.save()
        }
        await saver.waitForInvocationCount(1)
        let waitTask = Task {
            await coordinator.waitForCurrentPersistence(timeout: .seconds(60))
        }
        await Task.yield()

        waitTask.cancel()

        #expect(await waitTask.value == false)
        #expect(saver.invocationCount == 1)
        #expect(saver.cancellationAtStart == [false])
        saver.completeNext()
        await saver.completions.wait()
        #expect(saver.cancellationAtCompletion == [false])
    }
}

@MainActor
private final class ControlledAutosaveDelay {
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private let waiters = EventCounter()

    func wait() async throws {
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
            waiters.increment()
        }
    }

    func waitForWaiterCount(_ count: Int) async {
        await waiters.wait(for: count)
    }

    func resumeAll() {
        let pendingContinuations = continuations
        continuations.removeAll()
        waiters.reset()
        for continuation in pendingContinuations {
            continuation.resume()
        }
    }
}

@MainActor
private final class ControlledAutosaveSaver {
    private let invocations = EventCounter()
    let completions = EventCounter()
    private(set) var cancellationAtStart: [Bool] = []
    private(set) var cancellationAtCompletion: [Bool] = []
    private var continuations: [CheckedContinuation<Void, Never>] = []

    var invocationCount: Int {
        invocations.count
    }

    func save() async {
        cancellationAtStart.append(Task.isCancelled)
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
            invocations.increment()
        }
        cancellationAtCompletion.append(Task.isCancelled)
        completions.increment()
    }

    func waitForInvocationCount(_ count: Int) async {
        await invocations.wait(for: count)
    }

    func completeNext() {
        guard continuations.isEmpty == false else { return }
        continuations.removeFirst().resume()
    }
}
