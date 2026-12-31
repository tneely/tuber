import CloudKit
import Testing
@testable import TuberKit

/// Several phones running the real app logic against one simulated iCloud.
@MainActor
final class World {
    let icloud = SimulatedICloud()
    private let time = SimulatedTime()
    private var phones: [Phone] = []

    func phone(of name: String) async -> Phone {
        let phone = Phone(name: name, icloud: icloud, time: time)
        phones.append(phone)
        await phone.model.start()
        await settle()
        return phone
    }

    /// Phones that are already in a party together. The first one started it.
    func party(of names: String...) async throws -> [Phone] {
        let host = await phone(of: names[0])
        await host.enterName()
        let code = try await host.code()
        var party = [host]
        for name in names.dropFirst() {
            let guest = await phone(of: name)
            await guest.enterName()
            await guest.scan(code)
            party.append(guest)
        }
        await advance(by: .seconds(15))
        return party
    }

    /// Taylor, who is on the way, and Alex, who is waiting.
    func rideInProgress() async throws -> (taylor: Phone, alex: Phone) {
        let phones = try await party(of: "Taylor", "Alex")
        phones.forEach { $0.location.move(to: 1) }
        try await phones[1].requestRide()
        await settle()
        try await phones[0].take(.accept, on: phones[0].asks.first)
        await settle()
        return (phones[0], phones[1])
    }

    /// Taylor, who has just given a ride, and Alex, who hasn't paid for it yet.
    func finishedRide() async throws -> (taylor: Phone, alex: Phone) {
        let (taylor, alex) = try await rideInProgress()
        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        await settle()
        return (taylor, alex)
    }

    /// Everyone whose position is in iCloud right now.
    var peopleFollowed: Set<MemberID> {
        Set(icloud.zones.keys.flatMap { icloud.party(in: $0).positions.keys })
    }

    func advance(by duration: Duration) async {
        await settle()
        // One second at a time, so phones interleave the way they would for real.
        let end = time.now.advanced(by: duration)
        while time.now < end {
            time.now = min(end, time.now.advanced(by: .seconds(1)))
            for phone in phones where !phone.isSuspended { phone.clock.wakeSleepers() }
            await settle()
        }
    }

    /// Waits until iCloud has delivered its alerts, and every phone has caught up and is resting.
    func settle() async {
        var calmRounds = 0
        for _ in 0..<100_000 {
            await Task.yield()
            calmRounds = phones.allSatisfy(\.isResting) ? calmRounds + 1 : 0
            // Someone may be just about to start on something.
            guard calmRounds == 10 else { continue }
            guard let phone = phones.first(where: { icloud.pendingAlerts.contains($0.member) }) else { return }
            icloud.pendingAlerts.remove(phone.member)
            await phone.receiveAlert()
            calmRounds = 0
        }
        Issue.record("The phones never came to rest.")
    }
}

@MainActor
final class Phone {
    let name: String
    let member: MemberID
    let network: SimulatedNetwork
    let location = SimulatedLocation()
    let memory = SimulatedMemory()
    private(set) var clock: SimulatedClock
    private(set) var model: AppModel
    private(set) var alerts: [Announcement] = []
    private let account: SimulatedAccount
    /// Where the notification service extension runs, apart from the app and whatever goes wrong there.
    private let alertService: SimulatedAccount
    private let time: SimulatedTime

    init(name: String, icloud: SimulatedICloud, time: SimulatedTime) {
        self.name = name
        self.time = time
        member = MemberID(rawValue: "_\(name.lowercased())")
        clock = SimulatedClock(time: time)
        network = SimulatedNetwork(clock: clock)
        account = SimulatedAccount(member: member, icloud: icloud, network: network)
        alertService = SimulatedAccount(member: member, icloud: icloud, network: SimulatedNetwork(clock: clock))
        model = AppModel(cloud: account, location: location, memory: memory, time: Time(now: { time.date }, clock: clock))
    }

    var isInBackground: Bool {
        get { !location.isOnScreen }
        set { location.isOnScreen = !newValue }
    }

    /// iOS stops an app that isn't on screen, unless it is allowed to follow the phone's location.
    var isSuspended: Bool { isInBackground && !location.runsInBackground }

    /// Whether the app has nothing left to do until time passes or someone taps something.
    var isResting: Bool {
        if network.isBusy { return false }
        if case .welcome = model.screen { return true }
        return clock.isAnyoneSleeping || network.isHoldingReply
    }

    var parties: Parties? {
        guard case .party(let parties) = model.screen else { return nil }
        return parties
    }

    /// The party on screen.
    var session: PartySession? { parties?.current }
    /// What each party is called on this phone.
    var titles: [String] { parties?.all.map(\.title).sorted() ?? [] }

    /// The names of everyone else in the party on screen, or `nil` without one.
    var others: [String]? { session?.others.map(\.name) }
    var phase: Phase? { session?.phase }
    var asks: [Ride] { phase?.asks ?? [] }

    /// Starts Tuber afresh, the way iOS does after stopping it. Everything it needs to know is in iCloud.
    func relaunch(scanning code: URL? = nil) async {
        // Nobody moves the old clock's sleepers any more, so the app this replaces stops.
        clock = SimulatedClock(time: time)
        network.clock = clock
        let now = { @Sendable [time] in time.date }
        model = AppModel(cloud: account, location: location, memory: memory, time: Time(now: now, clock: clock))
        async let start: Void = model.start()
        if let code { await scan(code) }
        await start
    }

    func enterName() async {
        await model.enter(as: name)
    }

    func code() async throws -> URL {
        try await #require(session).invitation()
    }

    func scan(_ code: URL) async {
        await model.open(code)
    }

    /// Turns to the party with that title.
    func show(_ title: String) throws {
        model.show(try #require(parties?.all.first { $0.title == title }).id)
    }

    func leave() async throws {
        await model.leave(try #require(session))
    }

    /// Pays for the last ride that this person took.
    func pay(_ amount: Int) async throws {
        let session = try #require(session)
        try await session.pay(amount, for: #require(session.party.history.first { $0.rider == member }))
    }

    func cashIn(_ price: Int, for text: String, from helper: Phone) async throws {
        try await #require(session).cashIn(price, for: text, from: helper.member)
    }

    func take(_ action: Favor.Action, on favor: Favor?) async throws {
        try await #require(session).take(action, on: #require(favor))
    }

    func requestRide(note: String = "") async throws {
        try await #require(session).ask(.request, note: note)
    }

    func offerRide(note: String = "") async throws {
        try await #require(session).ask(.offer, note: note)
    }

    func take(_ action: Ride.Action, on ride: Ride?) async throws {
        try await #require(session).take(action, on: #require(ride))
    }

    func comeToForeground() {
        isInBackground = false
        model.wake()
    }

    /// What the notification service extension does, whether the app is running or not. On screen, the app hears about it too.
    func receiveAlert() async {
        let vague = Announcement(
            title: "Tuber", body: "There’s news from your party.", urgency: .high, party: PartyID(rawValue: ""), partyTitle: nil
        )
        alerts.append((try? await alertService.latestAnnouncement(at: time.date)) ?? vague)
        if !isInBackground { model.wake() }
    }

    /// Where `other` appears on this phone's map during the current ride.
    func position(of other: Phone) -> Position? {
        guard let session, let ride = session.phase.ride else { return nil }
        return session.party.position(of: other.member, during: ride)
    }
}

final class SimulatedMemory: PhoneMemory {
    var selectedParty: PartyID?
}

final class SimulatedLocation: LocationSource {
    var latest: Position?
    var isDenied = false
    var isOnScreen = true
    private var isFollowing = false

    /// iOS lets an app start following the location only while it is on screen, and keep doing so from then on.
    var runsInBackground: Bool {
        get { isFollowing }
        set { isFollowing = newValue && (isFollowing || isOnScreen) }
    }

    func start() {}

    func move(to latitude: Double) {
        latest = Position(latitude: latitude, longitude: 0, date: Date(timeIntervalSinceReferenceDate: latitude))
    }
}
