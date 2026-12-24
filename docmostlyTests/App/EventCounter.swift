import Foundation

/// Counts events and lets a test wait for them.
///
/// A wait has no limit of its own, so suites that use it set a time limit. Reaching that limit cancels the test, which
/// ends the wait.
@MainActor
final class EventCounter {
    private(set) var count = 0
    private var waiters: [UUID: (target: Int, continuation: CheckedContinuation<Void, Never>)] = [:]

    func increment() {
        count += 1
        for (id, waiter) in waiters where waiter.target <= count {
            waiters[id] = nil
            waiter.continuation.resume()
        }
    }

    func reset() {
        count = 0
    }

    func wait(for target: Int = 1) async {
        let id = UUID()
        await withTaskCancellationHandler {
            guard count < target, Task.isCancelled == false else { return }
            await withCheckedContinuation { waiters[id] = (target, $0) }
        } onCancel: {
            Task { @MainActor in
                self.waiters.removeValue(forKey: id)?.continuation.resume()
            }
        }
    }
}
