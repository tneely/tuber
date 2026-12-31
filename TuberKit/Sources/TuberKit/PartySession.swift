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
    /// Whether anyone at all is in the middle of a ride.
    public var hasRideUnderway: Bool { party.rides.values.contains { $0.match != nil && $0.isActive(at: time.now()) } }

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
        let name = name.trimmed()
        if let name {
            try await zone.save([PartyName(text: name).record(in: zone.id)], policy: .allKeys)
        } else {
            try await zone.delete(recordsNamed: [PartyName.recordName(for: PartyName.key)])
        }
        party.name = name
    }

    public func rename(currency: Currency) async throws(CloudError) {
        try await zone.save([currency.record(in: zone.id)], policy: .allKeys)
        party.currency = currency
    }

    public var balance: Int { party.balance(of: me) }
    public var openFavors: [Favor] { party.openFavors(of: me) }

    /// The ride this member has just taken, if they have yet to say what it was worth.
    public var unpaidTrip: Trip? {
        let taken = party.trips.values.lazy.filter { $0.rider == self.me }
        let last = taken.max { $0.pickedUpAt < $1.pickedUpAt }
        guard let trip = last, canPay(for: trip) else { return nil }
        return time.now() < trip.pickedUpAt + 3 * 60 * 60 ? trip : nil
    }

    public func canPay(for trip: Trip) -> Bool {
        party.payableTrip(trip.id, by: me) != nil
    }

    public func pay(_ amount: Int, for trip: Trip) async throws {
        defer { wake() }
        let now = time.now()
        party.payments[trip.id] = try await commit { current in
            // An attempt whose reply got lost may have been for another amount.
            if let earlier = current.payments[trip.id], earlier.rider == me { return (earlier, []) }
            guard let trip = current.payableTrip(trip.id, by: me) else { throw Payment.NotPayable() }
            let payment = Payment(amount, for: trip, at: now)
            return (payment, [payment])
        }
    }

    public func cashIn(_ price: Int, for text: String, from helper: MemberID) async throws {
        defer { wake() }
        let new = Favor(text, by: me, from: helper, for: price, at: time.now())
        let favor = try await commit { current in
            // Asking again after a lost reply finds the favor already there.
            if let earlier = current.openFavors(of: me).first(where: { $0.asksTheSame(as: new) }) { return (earlier, []) }
            guard current.members[helper] != nil else { throw Favor.HelperGone() }
            guard new.price <= current.balance(of: me) else { throw Favor.TooExpensive(currency: current.currency) }
            guard let member = current.members[me] else { throw CloudError.partyGone }
            // Two new favors can't conflict, but two changes to the same member do. So nobody can spend the same money twice at once.
            return (new, [new, member])
        }
        party.favors[favor.id] = favor
    }

    public func take(_ action: Favor.Action, on favor: Favor) async throws {
        defer { wake() }
        party.favors[favor.id] = try await commit { current in
            guard let latest = current.favors[favor.id] else { throw Favor.MovedOn() }
            let changed = try latest.applying(action, by: me, at: time.now())
            return (changed, changed == latest ? [] : [changed])
        }
    }

    /// Whether this member is the one to answer.
    public func isAsked(for favor: Favor) -> Bool { favor.isOpen && favor.helper == me }
    /// Whether this member is one of the two people whose business it is.
    public func isPrivy(to favor: Favor) -> Bool { favor.asker == me || favor.helper == me }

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
                guard !Task.isCancelled else { return }
                trouble = nil
            } catch {
                // A sync that was cut short says nothing about the connection.
                guard !Task.isCancelled else { return }
                trouble = error
                if error == .partyGone { updatePhase() }
                if error == .partyGone || error == .signedOut { return }
            }
            if !isDue { await rest(for: interval) }
        }
    }

    func refresh() async throws(CloudError) {
        let before = party
        let latest = try await zone.contents().party
        // A change made here while that was loading is newer than what loaded.
        guard !Task.isCancelled, party == before else { return }
        // A ride can expire even if nobody writes to the party.
        if latest == before { updatePhase() } else { party = latest }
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
        guard !Task.isCancelled else { return }
        await giveUpOtherRides()
        guard !Task.isCancelled else { return }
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

    private func sharePosition() async throws(CloudError) {
        guard !location.isDenied, let ride = sharedRide else {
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

    /// Changes rides, and keeps following this phone while that takes.
    private func updateRides(_ transition: ([MemberID: Ride]) throws -> [Ride]) async throws {
        // Can't wait for the answer, because iOS only lets this start while Tuber is on screen.
        rideChangesUnderway += 1
        updatePhase()
        var isSent = false
        defer {
            rideChangesUnderway -= 1
            // Nothing has changed, and without a connection no sync will come along to stop following this phone.
            if !isSent { updatePhase() }
        }
        let rides = try await commit { current in
            let latest = try transition(current.rides)
            let changes = latest.filter { $0 != current.rides[$0.asker] }
            if !changes.isEmpty { isSent = true }
            // In the same step, so that a ride that ends well goes down in history exactly once.
            return (latest, changes + changes.compactMap(Trip.init))
        }
        party.rides.merge(rides.map { ($0.asker, $0) }) { $1 }
    }

    /// Changes what the party shares, all or none of it, and only if nobody else has changed it since this phone last looked. Returns the
    /// outcome that `transition` works out along with the changes it takes, which are none if an earlier attempt got through.
    private func commit<Outcome>(_ transition: (Party) throws -> (Outcome, [any PartyRecord])) async throws -> Outcome {
        // Losing means someone else's change landed, so real contention is over within a few attempts.
        for _ in 0..<5 {
            let (records, party) = try await zone.contents()
            let (outcome, changes) = try transition(party)
            guard !changes.isEmpty else { return outcome }
            do throws(CloudError) {
                try await zone.save(changes.map { $0.record(in: zone.id, replacing: records) }, policy: .ifServerRecordUnchanged)
                return outcome
            } catch .conflict {
                continue
            }
        }
        throw CloudError.conflict
    }

    /// Works out what this member is in the middle of by now, and whether that takes following this phone.
    private func updatePhase() {
        phase = party.phase(for: me, at: time.now())
        // A position that is still out there has yet to be erased, unless it is gone along with the party.
        let isNeeded = sharedRide != nil || party.positions[me] != nil || rideChangesUnderway > 0
        location.setNeeded(isNeeded && trouble != .partyGone, by: id)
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
