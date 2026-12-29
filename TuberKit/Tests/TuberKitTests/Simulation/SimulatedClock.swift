import Foundation
import Synchronization

/// What time it is, for every phone alike. It only moves when the simulation moves it.
final class SimulatedTime: Sendable {
    private let instant = Mutex(SimulatedClock.Instant(offset: .zero))

    var now: SimulatedClock.Instant {
        get { instant.withLock { $0 } }
        set { instant.withLock { $0 = newValue } }
    }

    var date: Date { Date(timeIntervalSinceReferenceDate: now.offset / .seconds(1)) }
}

/// The clock of one running app. It always knows the time, but sleepers wake up only if the app gets to run.
final class SimulatedClock: Clock {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (left: Instant, right: Instant) -> Bool { left.offset < right.offset }
    }

    private struct Sleeper {
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private let time: SimulatedTime
    private let sleepers = Mutex<[UUID: Sleeper]>([:])

    init(time: SimulatedTime) {
        self.time = time
    }

    var now: Instant { time.now }
    var minimumResolution: Duration { .zero }
    var isAnyoneSleeping: Bool { sleepers.withLock { !$0.isEmpty } }

    func wakeSleepers() {
        let due = sleepers.withLock { sleepers in
            let due = sleepers.filter { $0.value.deadline <= now }
            for id in due.keys { sleepers[id] = nil }
            return due.values
        }
        for sleeper in due { sleeper.continuation.resume() }
    }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let isCancelled = sleepers.withLock { sleepers in
                    let isCancelled = Task.isCancelled
                    if !isCancelled { sleepers[id] = Sleeper(deadline: deadline, continuation: continuation) }
                    return isCancelled
                }
                if isCancelled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let sleeper = sleepers.withLock { $0.removeValue(forKey: id) }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }
}
