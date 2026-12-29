import CloudKit
import Observation

/// This phone's GPS.
@MainActor
public protocol LocationSource: AnyObject {
    var latest: Position? { get }
    var isDenied: Bool { get }
    /// Keeps positions coming, and Tuber running, while something else is on screen.
    var runsInBackground: Bool { get set }
    /// Asks for permission if needed. Safe to call again.
    func start()
}

/// This phone's live view of its party, and what its owner can do there.
@MainActor @Observable
public final class PartySession {
    let me: MemberID
    public private(set) var party = Party() { didSet { updatePhase() } }
    public private(set) var phase = Phase.free(requests: [])
    /// Why the last sync failed, or `nil` if it worked.
    public private(set) var trouble: CloudError?

    private let zone: any PartyZone
    private let location: any LocationSource
    private let time: Time
    private var isSubscribed = false
    private var rideChangesUnderway = 0
    private var isDue = false
    private var pause: Task<Void, Never>?

    init(me: MemberID, zone: any PartyZone, location: any LocationSource, time: Time) {
        self.me = me
        self.zone = zone
        self.location = location
        self.time = time
    }

    public var others: [Member] {
        party.members.values.filter { $0.id != me }.sorted { $0.name < $1.name }
    }

    public var isOwner: Bool { zone.isOwner }
    public var isChangingRide: Bool { rideChangesUnderway > 0 }

    public func invitation() async throws -> URL {
        try await zone.invitation()
    }

    public func requestRide() async throws {
        // Even if it fails, because that often means that the screen is out of date.
        defer { wake() }
        try await updateRides { rides in
            // Asking again after a lost reply finds the ride already there.
            if let current = rides[me], current.isActive(at: time.now()) { return [current] }
            return [Ride(rider: me, at: time.now())]
        }
    }

    public func take(_ action: Ride.Action, on ride: Ride) async throws {
        defer { wake() }
        try await change(ride, by: action)
    }

    /// Syncs now instead of waiting for the next round.
    func wake() {
        isDue = true
        pause?.cancel()
    }

    /// Stays in step with the party until it is gone.
    func run() async {
        while !Task.isCancelled {
            isDue = false
            do throws(CloudError) {
                try await sync()
                trouble = nil
            } catch {
                // A sync that was cut short says nothing about the connection.
                guard !Task.isCancelled else { return }
                trouble = error
                if error == .partyGone || error == .signedOut { return }
            }
            if !isDue { await rest(for: interval) }
        }
    }

    func refresh() async throws(CloudError) {
        let before = party
        let latest = Party(try await zone.records())
        // A change made here while that was loading is newer than what loaded.
        if party == before { party = latest }
    }

    func introduce(_ name: String) async throws(CloudError) {
        try await zone.save([Member(id: me, name: name).record(in: zone.id)], policy: .allKeys)
    }

    func leave() async throws(CloudError) {
        if !zone.isOwner {
            // The last ride stays behind, because deleting it would alert everyone.
            try await zone.delete(recordsNamed: [Member.recordName(for: me), SharedPosition.recordName(for: me)])
        }
        try await zone.leave()
    }

    /// The ride someone needs this phone's position for. A request that everyone has turned down only waits for its rider to notice.
    private var sharedRide: Ride? {
        if case .waiting(let ride, _) = phase, !others.contains(where: { ride.isOpen(to: $0.id) }) { return nil }
        return phase.ride
    }

    private var interval: Duration {
        if case .unavailable(let retryAfter?) = trouble { return .seconds(max(3, retryAfter)) }
        let someoneIsWaiting = sharedRide != nil || others.isEmpty
        return .seconds(someoneIsWaiting ? 3 : 15)
    }

    private func sync() async throws(CloudError) {
        try await refresh()
        await giveUpOtherRides()
        try await sharePosition()
        if !isSubscribed {
            try await zone.subscribe()
            isSubscribed = true
        }
    }

    /// Nobody can pick up two people at once, or be picked up in the meantime. If this doesn't work, the next sync tries again.
    private func giveUpOtherRides() async {
        guard case .driving(let current) = phase else { return }
        for ride in party.rides.values where ride.id != current.id && ride.isActive(at: time.now()) {
            if ride.rider == me { try? await change(ride, by: .cancel) }
            if ride.status == .accepted(driver: me) { try? await change(ride, by: .decline) }
        }
    }

    /// Publishes this phone's position while someone needs it, and erases it afterwards.
    private func sharePosition() async throws(CloudError) {
        guard let ride = sharedRide else {
            guard party.positions[me] != nil else { return }
            try await zone.delete(recordsNamed: [SharedPosition.recordName(for: me)])
            return party.positions[me] = nil
        }
        guard let position = location.latest else { return }
        let shared = SharedPosition(member: me, ride: ride.id, position: position)
        guard shared != party.positions[me] else { return }
        try await zone.save([shared.record(in: zone.id)], policy: .allKeys)
        party.positions[me] = shared
    }

    private func change(_ ride: Ride, by action: Ride.Action) async throws {
        try await updateRides { rides in
            guard let current = rides[ride.rider], current.id == ride.id else { throw Ride.MovedOn() }
            let changed = try current.applying(action, by: me, at: time.now())
            guard action == .accept, let own = rides[me], own.isActive(at: time.now()) else { return [changed] }
            // Accepting takes back this member's own request in the same step. So whoever is too late keeps asking, and when two people
            // accept each other, only the first one gets through. It counts as the older of the two changes, because everyone else hears
            // about the latest one, and needs to know who drives.
            return [changed, try own.applying(.cancel, by: me, at: time.now() - 1)]
        }
    }

    /// Changes rides, all or none of them, and only if nobody else has changed one since this phone last looked.
    private func updateRides(_ transition: ([MemberID: Ride]) throws -> [Ride]) async throws {
        // Can't wait for the answer, because iOS only lets this start while Tuber is on screen.
        location.runsInBackground = true
        rideChangesUnderway += 1
        var isSent = false
        defer {
            rideChangesUnderway -= 1
            // Nothing has changed, and without a connection no sync will come along to stop following this phone.
            if !isSent { updatePhase() }
        }
        // Losing means someone else's change landed, so real contention is over within a few attempts.
        for _ in 0..<5 {
            let records = try await zone.records()
            let current = Party(records).rides
            let rides = try transition(current)
            let changes = rides.filter { $0 != current[$0.rider] }
            if !changes.isEmpty {
                isSent = true
                do throws(CloudError) {
                    try await zone.save(changes.map { $0.record(in: zone.id, replacing: records) }, policy: .ifServerRecordUnchanged)
                } catch .conflict {
                    continue
                }
            }
            return party.rides.merge(rides.map { ($0.rider, $0) }) { $1 }
        }
        throw CloudError.conflict
    }

    /// Works out what this member is in the middle of by now, and whether that takes following this phone.
    private func updatePhase() {
        phase = party.phase(for: me, at: time.now())
        // A position that is still out there has yet to be erased.
        location.runsInBackground = sharedRide != nil || party.positions[me] != nil || rideChangesUnderway > 0
    }

    private func rest(for duration: Duration) async {
        let pause = Task { [clock = time.clock] in _ = try? await clock.sleep(for: duration) }
        self.pause = pause
        await withTaskCancellationHandler { await pause.value } onCancel: { pause.cancel() }
    }
}

/// What time it is, and how to wait.
struct Time: Sendable {
    var now: @Sendable () -> Date = { Date() }
    var clock: any Clock<Duration> = ContinuousClock()
}
