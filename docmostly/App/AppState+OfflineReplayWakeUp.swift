import Foundation

/// Sends queued changes when they become due, even if nothing else in the app reaches the server until then.
extension AppState {
    /// Keeps one timer for the earliest change that can be sent. It ends with the session.
    func scheduleOfflineReplayWakeUp(now: Date = .now) {
        guard let nextOfflineReplayAt else {
            cancelOfflineReplayWakeUp()
            return
        }
        // A change that is already due did not get through just now, so it waits as well, and longer each time the
        // server stays out of reach.
        let isDue = nextOfflineReplayAt <= now
        let pause = isDue || offlineReplayFailureCount > 0
            ? OfflineMutationBackoff.delay(afterAttempt: offlineReplayFailureCount)
            : 0
        let wakeUpAt = max(nextOfflineReplayAt, now.addingTimeInterval(pause))
        // An earlier timer finds nothing to do and is set again. Replacing it on every change could put it off forever.
        if let current = offlineReplayWakeUpAt, current <= wakeUpAt, offlineReplayWakeUp != nil { return }

        cancelOfflineReplayWakeUp()
        offlineReplayWakeUpAt = wakeUpAt
        let generation = sessionGeneration
        let sleep = offlineReplaySleep
        offlineReplayWakeUp = Task { [weak self] in
            do {
                try await sleep(.seconds(wakeUpAt.timeIntervalSince(now)))
            } catch {
                return
            }
            guard let self, Task.isCancelled == false, generation == sessionGeneration else { return }
            offlineReplayWakeUp = nil
            offlineReplayWakeUpAt = nil
            scheduleOfflineQueueReconciliation()
            if offlineReplayTask == nil {
                scheduleOfflineReplayWakeUp()
            }
        }
    }

    func cancelOfflineReplayWakeUp() {
        offlineReplayWakeUp?.cancel()
        offlineReplayWakeUp = nil
        offlineReplayWakeUpAt = nil
    }
}
