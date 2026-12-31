import CloudKit
import Testing
@testable import TuberKit

/// People tapping whatever their screens offer, on phones that lose connection, sleep, and get relaunched.
@MainActor
struct ChaosTests {
    let world = World()

    @Test(arguments: 0..<40)
    func everyoneEndsUpAgreeingAboutTheRides(seed: UInt64) async throws {
        var dice = Dice(state: seed)
        let phones = try await world.party(of: "Taylor", "Alex", "Sam", "Robin")
        await letLoose(phones, times: 150, using: &dice) { phone, dice in
            guard !phone.isInBackground else { return }
            try? await phone.tapSomething(using: &dice)
        }
        try checkAgreement(phones)
    }

    /// Everyone is in two parties, asks and answers in both, and could end up with a ride in each.
    @Test(arguments: 0..<40)
    func nobodyEndsUpInTwoRidesAtOnce(seed: UInt64) async throws {
        var dice = Dice(state: seed)
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        await phones[2].model.startParty(named: "Band")
        for phone in phones.dropLast() { await phone.scan(try await phones[2].code()) }
        await letLoose(phones, times: 100, using: &dice) { phone, dice in
            guard !phone.isInBackground else { return }
            if Bool.random(using: &dice), let party = phone.parties?.all.randomElement(using: &dice) { phone.model.show(party.id) }
            try? await phone.tapSomething(using: &dice)
        }
        try checkAgreement(phones)
        for phone in phones {
            #expect(phone.titles.count == 2)
            #expect(phone.parties?.all.count { $0.phase.commitment != nil } ?? 0 <= 1)
        }
    }

    @Test(arguments: 0..<40)
    func nobodySpendsMoreThanTheyWerePaid(seed: UInt64) async throws {
        var dice = Dice(state: seed)
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        await letLoose(phones, times: 100, using: &dice) { phone, dice in
            guard !phone.isInBackground else { return }
            if Bool.random(using: &dice) { try? await phone.settleUp(using: &dice) } else { try? await phone.tapSomething(using: &dice) }
        }
        try checkAgreement(phones)
        let party = try #require(phones[0].session?.party)
        #expect(party.balances.allSatisfy { $0.amount >= 0 })
        #expect(party.payments.values.allSatisfy { party.trips[$0.trip]?.rider == $0.rider && party.trips[$0.trip]?.driver == $0.driver })
    }

    @Test(arguments: 0..<40)
    func everyoneEndsUpInThePartiesTheySee(seed: UInt64) async throws {
        var dice = Dice(state: seed)
        var phones: [Phone] = []
        for name in ["Taylor", "Alex", "Sam"] { phones.append(await world.phone(of: name)) }
        let everyone = phones
        await letLoose(phones, times: 150, using: &dice) { phone, dice in
            let host = everyone.randomElement(using: &dice)!
            switch Int.random(in: 0..<20, using: &dice) {
            case 0, 1:
                // Tuber doesn't let anyone leave in the middle of a ride.
                if let party = phone.parties?.all.randomElement(using: &dice), party.phase.ride == nil { await phone.model.leave(party) }
            case 2: await phone.model.startParty(named: "Party of \(phone.name)")
            case 3, 4: await phone.enterNameIfAsked()
            case 5...15: if !phone.isInBackground { try? await phone.tapSomething(using: &dice) }
            default: if let code = try? await host.session?.invitation() { await phone.scan(code) }
            }
        }
        for phone in phones { await phone.enterNameIfAsked() }
        await world.advance(by: .seconds(60))
        try checkAgreement(phones)
    }

    /// Nobody waits for anything to finish before they go on. In the end, everyone has a good connection and the time to catch up.
    private func letLoose(
        _ phones: [Phone], times: Int, using dice: inout Dice, tap: @escaping @MainActor (Phone, inout Dice) async -> Void
    ) async {
        for phone in phones { phone.network.dropsCancelledRequests = Bool.random(using: &dice) }
        for _ in 0..<times {
            for phone in phones.shuffled(using: &dice).prefix(2) {
                var choices = Dice(state: dice.next())
                Task { await phone.doSomething(using: &choices, tap: tap) }
            }
            await world.advance(by: .seconds(Int.random(in: 0...5, using: &dice)))
        }
        for phone in phones {
            phone.network.nextFault = { nil }
            phone.comeToForeground()
        }
        await world.advance(by: .seconds(60))
    }

    /// Each version of a ride must follow from the one before it. A lost update would show up here as a skipped step.
    private func checkHistory(_ history: [Ride]) {
        var latest: [MemberID: Ride] = [:]
        for ride in history {
            if let previous = latest[ride.asker], previous != ride {
                let isNewRide = ride.id != previous.id && ride.status == .open(declinedBy: [])
                #expect(isNewRide ? !previous.isActive(at: ride.requestedAt) : previous.canBecome(ride))
            }
            latest[ride.asker] = ride
        }
    }

    private func checkAgreement(_ phones: [Phone]) throws {
        for (zone, history) in world.icloud.rideHistories {
            checkHistory(history)
            guard world.icloud.zones[zone] != nil else { continue }
            let pickups = Set(history.compactMap(Trip.init).map(\.id))
            #expect(Set(world.icloud.party(in: zone).trips.keys) == pickups, "Every pickup goes down in history once.")
        }
        for phone in phones {
            let parties = try #require(phone.parties)
            #expect(Set(parties.all.map(\.id)) == Set(world.icloud.zones(of: phone.member).map(PartyID.init)))
            #expect(phone.location.runsInBackground == parties.all.contains { $0.isFollowing })
        }
        for zone in world.icloud.zones.keys {
            try checkAgreement(phones, in: zone)
        }
    }

    private func checkAgreement(_ phones: [Phone], in zone: CKRecordZone.ID) throws {
        let truth = world.icloud.party(in: zone)
        var driving: [Ride.ID: MemberID] = [:]
        var riding: [Ride.ID: MemberID] = [:]
        for phone in phones {
            guard let session = phone.parties?.all.first(where: { $0.id == PartyID(zone) }) else { continue }
            #expect(session.party == truth)
            #expect(truth.members[phone.member]?.name == phone.name)
            #expect((truth.positions[phone.member] != nil) == (session.isFollowing && phone.location.latest != nil))
            if case .riding(let ride, let driver) = session.phase { riding[ride.id] = driver }
            if case .driving(let ride, _) = session.phase { driving[ride.id] = phone.member }
            #expect(!session.phase.asks.contains { truth.isBusy($0.asker) })
        }
        #expect(driving == riding)
        #expect(truth.members.keys.allSatisfy { member in phones.contains { $0.member == member && $0.parties != nil } })
    }
}

extension Party {
    fileprivate func isBusy(_ member: MemberID) -> Bool {
        rides.values.contains { $0.match?.includes(member) == true && $0.asker != member }
    }
}

extension PartySession {
    /// Whether anyone in this party needs to know where this phone is.
    fileprivate var isFollowing: Bool {
        switch phase {
        case .free: false
        case .waiting(let ride, _): others.contains { ride.isOpen(to: $0.id) }
        case .riding, .driving: true
        }
    }
}

extension Ride {
    fileprivate func canBecome(_ next: Ride) -> Bool {
        let members = ["_taylor", "_alex", "_sam", "_robin"].map(MemberID.init)
        return Action.allCases.contains { action in
            members.contains { (try? applying(action, by: $0, at: next.changedAt)) == next }
        }
    }
}

extension Phone {
    fileprivate func doSomething(using dice: inout Dice, tap: @MainActor (Phone, inout Dice) async -> Void) async {
        switch Int.random(in: 0..<20, using: &dice) {
        case 0: network.nextFault = { .lostRequest }
        case 1, 2:
            var bad = Dice(state: dice.next())
            network.nextFault = { .random(using: &bad) }
        case 3: network.nextFault = { nil }
        case 4: isInBackground = true
        case 5: comeToForeground()
        case 6: await relaunch()
        case 7...10: location.move(to: Double.random(in: 0...90, using: &dice))
        default: await tap(self, &dice)
        }
    }

    /// Losing a race or the connection is fine. Everyone still has to agree afterwards.
    fileprivate func tapSomething(using dice: inout Dice) async throws {
        let ask = asks.first
        switch phase {
        case .free where ask == nil && Bool.random(using: &dice): try await offerRide()
        case .free where ask == nil: try await requestRide()
        case .waiting(let ride, _) where ask == nil || Bool.random(using: &dice): try await session?.backOut(of: ride)
        case .free, .waiting: try await take([.accept, .accept, .decline].randomElement(using: &dice)!, on: ask)
        case .riding(let ride, _) where Bool.random(using: &dice): try await session?.backOut(of: ride)
        case .riding(let ride, _): try await take(.pickUp, on: ride)
        case .driving(let ride, _) where Int.random(in: 0..<4, using: &dice) == 0: try await session?.backOut(of: ride)
        case .driving(let ride, _): try await take([.arrive, .pickUp].randomElement(using: &dice)!, on: ride)
        case nil: comeToForeground()
        }
    }

    /// Does something about money, if there is anything to do.
    fileprivate func settleUp(using dice: inout Dice) async throws {
        guard let session else { return }
        let favor = session.openFavors.randomElement(using: &dice)
        if let trip = session.unpaidTrip {
            try await session.pay(Int.random(in: 1...20, using: &dice), for: trip)
        } else if let favor, Bool.random(using: &dice) {
            let answer: Favor.Action = Bool.random(using: &dice) ? .promise : .decline
            try await session.take(session.isAsked(for: favor) ? answer : .withdraw, on: favor)
        } else if let helper = session.others.randomElement(using: &dice) {
            try await session.cashIn(Int.random(in: 1...20, using: &dice), for: "Favor \(dice.next() % 3)", from: helper.id)
        }
    }

    fileprivate func enterNameIfAsked() async {
        if case .welcome = model.screen { await enterName() }
    }
}

extension SimulatedNetwork.Fault {
    fileprivate static func random(using dice: inout Dice) -> Self? {
        switch Int.random(in: 0..<10, using: &dice) {
        case 0: .lostRequest
        case 1: .lostReply
        case 2, 3: .slowRequest(.seconds(Int.random(in: 1...8, using: &dice)))
        case 4, 5: .slowReply(.seconds(Int.random(in: 1...8, using: &dice)))
        default: nil
        }
    }
}

/// SplitMix64, so that a seed always rolls the same dice. How the phones interleave can still vary.
struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
