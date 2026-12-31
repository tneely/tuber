import CloudKit
import Observation

/// This phone's live view of its party, and what its owner can do there.
@MainActor @Observable
public final class PartySession: Identifiable {
    public let id: PartyID
    let me: MemberID
    public private(set) var party = Party() { didSet { updatePhase() } }
    public private(set) var phase = Phase.free(asks: [])
    /// Why the last sync failed, or `nil` if it worked.
    public private(set) var trouble: CloudError?

    private let zone: any PartyZone
    private let location: BackgroundLocation
    private let time: Time
    /// Whether this person's ride in another party comes before anything here.
    var isOutranked: () -> Bool = { false }
    private var isSubscribed = false
    private var rideChangesUnderway = 0
    private var isDue = false
    private var pause: Task<Void, Never>?

    init(me: MemberID, zone: any PartyZone, location: BackgroundLocation, time: Time) {
        id = PartyID(zone.id)
        self.me = me
        self.zone = zone
        self.location = location
        self.time = time
    }

    public var others: [Member] { party.others(than: me) }
    public var title: String { party.title(for: me) }

    public var isOwner: Bool { zone.isOwner }
    public var isChangingRide: Bool { rideChangesUnderway > 0 }

    public func invitation() async throws -> URL {
        try await zone.invitation()
    }

    /// Asks everyone else for a ride, or whether they want one.
    public func ask(_ kind: Ride.Kind, note: String = "") async throws {
        // Even if it fails, because that often means that the screen is out of date.
        defer { wake() }
        try await updateRides { rides in
            // Asking again after a lost reply finds the ride already there.
            if let current = rides[me], current.isActive(at: time.now()) { return [current] }
            return [Ride(kind, by: me, note: note, at: time.now())]
        }
    }

    public func take(_ action: Ride.Action, on ride: Ride) async throws {
        defer { wake() }
        try await change(ride, by: action)
    }

    /// Gets this member out of a ride, whether they asked, answered, or have yet to.
    public func backOut(of ride: Ride) async throws {
        try await take(wayOut(of: ride), on: ride)
    }

    private func wayOut(of ride: Ride) -> Ride.Action { ride.asker == me ? .cancel : .decline }

    /// An empty name makes the party go by its members again.
    public func rename(to name: String) async throws(CloudError) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            try await zone.delete(recordsNamed: [PartyName.recordName(for: PartyName.key)])
        } else {
            try await zone.save([PartyName(text: name).record(in: zone.id)], policy: .allKeys)
        }
        party.name = name.isEmpty ? nil : name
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
            try await zone.delete(recordsNamed: [Member.recordName(for: me.rawValue), SharedPosition.recordName(for: me.rawValue)])
        }
        try await zone.leave()
    }

    /// What this person goes by here, or `nil` if they are only halfway into the party or out of it.
    var ownName: String? { party.members[me]?.name }

    /// Whether nobody would miss this party: it has no name, no history and nobody else in it. Or, if it is someone else's, whether this
    /// member has yet to finish leaving.
    var isExpendable: Bool {
        zone.isOwner ? others.isEmpty && party.name == nil && party.trips.isEmpty : ownName == nil
    }

    /// The ride someone needs this phone's position for. One that everyone has turned down only waits for whoever asked to notice.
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

    /// Nobody can be in two rides at once. If this doesn't work, the next sync tries again.
    private func giveUpOtherRides() async {
        let isOutranked = isOutranked()
        guard isOutranked || phase.commitment != nil else { return }
        let current = isOutranked ? nil : phase.ride?.id
        for ride in party.rides.values where ride.id != current && ride.isActive(at: time.now()) {
            guard ride.asker == me || ride.match?.includes(me) == true else { continue }
            try? await change(ride, by: wayOut(of: ride))
        }
    }

    /// Publishes this phone's position while someone needs it, and erases it afterwards.
    private func sharePosition() async throws(CloudError) {
        guard let ride = sharedRide else {
            guard party.positions[me] != nil else { return }
            try await zone.delete(recordsNamed: [SharedPosition.recordName(for: me.rawValue)])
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
            guard let current = rides[ride.asker], current.id == ride.id else { throw Ride.MovedOn() }
            let changed = try current.applying(action, by: me, at: time.now())
            guard action == .accept, let own = rides[me], own.isActive(at: time.now()) else { return [changed] }
            // Accepting takes back whatever this member asked in the same step. So whoever is too late keeps asking, and when two people
            // accept each other, only the first one gets through. It counts as the older of the two changes, because everyone else hears
            // about the latest one, and needs to know who drives.
            return [changed, try own.applying(.cancel, by: me, at: time.now() - 1)]
        }
    }

    /// Changes rides, all or none of them, and only if nobody else has changed one since this phone last looked.
    private func updateRides(_ transition: ([MemberID: Ride]) throws -> [Ride]) async throws {
        // Can't wait for the answer, because iOS only lets this start while Tuber is on screen.
        location.setNeeded(true, by: id)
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
            let changes = rides.filter { $0 != current[$0.asker] }
            if !changes.isEmpty {
                isSent = true
                // In the same step, so that a ride that ends well goes down in history exactly once.
                let trips = changes.compactMap(Trip.init).map { $0.record(in: zone.id) }
                let rides = changes.map { $0.record(in: zone.id, replacing: records) }
                do throws(CloudError) {
                    try await zone.save(rides + trips, policy: .ifServerRecordUnchanged)
                } catch .conflict {
                    continue
                }
            }
            return party.rides.merge(rides.map { ($0.asker, $0) }) { $1 }
        }
        throw CloudError.conflict
    }

    /// Works out what this member is in the middle of by now, and whether that takes following this phone.
    private func updatePhase() {
        phase = party.phase(for: me, at: time.now())
        // A position that is still out there has yet to be erased.
        location.setNeeded(sharedRide != nil || party.positions[me] != nil || rideChangesUnderway > 0, by: id)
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
