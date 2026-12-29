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
        checkHistory(world.icloud.rideHistory)
        try checkAgreement(phones)
    }

    @Test(arguments: 0..<40)
    func everyoneEndsUpInThePartyTheySee(seed: UInt64) async throws {
        var dice = Dice(state: seed)
        var phones: [Phone] = []
        for name in ["Taylor", "Alex", "Sam"] { phones.append(await world.phone(of: name)) }
        let everyone = phones
        await letLoose(phones, times: 60, using: &dice) { phone, dice in
            let host = everyone.randomElement(using: &dice)!
            switch Int.random(in: 0..<6, using: &dice) {
            case 0: await phone.model.leave()
            case 1, 2: await phone.enterNameIfAsked()
            default: if let code = try? await host.session?.invitation() { await phone.scan(code) }
            }
        }
        for phone in phones { await phone.enterNameIfAsked() }
        await world.advance(by: .seconds(15))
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
            if let previous = latest[ride.rider], previous != ride {
                let isNewRide = ride.id != previous.id && ride.status == .requested(declinedBy: [])
                #expect(isNewRide ? !previous.isActive(at: ride.requestedAt) : previous.canBecome(ride))
            }
            latest[ride.rider] = ride
        }
    }

    private func checkAgreement(_ phones: [Phone]) throws {
        var driving: [Ride.ID: MemberID] = [:]
        var riding: [Ride.ID: MemberID] = [:]
        for phone in phones {
            let session = try #require(phone.session)
            let truth = world.icloud.party(in: try #require(world.icloud.zone(of: phone.member)))
            #expect(session.party.rides == truth.rides)
            #expect(session.party.members == truth.members)
            #expect(truth.members[phone.member]?.name == phone.name)

            let isFollowed = switch session.phase {
            case .free: false
            case .waiting(let ride, _): session.others.contains { ride.isOpen(to: $0.id) }
            case .riding, .driving: true
            }
            #expect(phone.location.runsInBackground == isFollowed)
            #expect((truth.positions[phone.member] != nil) == (isFollowed && phone.location.latest != nil))
            if case .riding(let ride, let driver) = session.phase { riding[ride.id] = driver }
            if case .driving(let ride) = session.phase { driving[ride.id] = phone.member }
        }
        #expect(driving == riding)
        for phone in phones {
            #expect(!phone.requests.contains { driving.values.contains($0.rider) })
            for other in phones where phone.others?.contains(other.name) == true {
                #expect(other.others?.contains(phone.name) == true, "\(phone.name) sees \(other.name)")
            }
        }
    }
}

extension Ride {
    fileprivate func canBecome(_ next: Ride) -> Bool {
        let members = [rider] + ["_taylor", "_alex", "_sam", "_robin"].map(MemberID.init)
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
        let request = requests.first
        switch phase {
        case .free where request == nil: try await requestRide()
        case .waiting(let ride, _) where request == nil || Bool.random(using: &dice): try await take(.cancel, on: ride)
        case .free, .waiting: try await take([.accept, .accept, .decline].randomElement(using: &dice)!, on: request)
        case .riding(let ride, _): try await take([.cancel, .pickUp].randomElement(using: &dice)!, on: ride)
        case .driving(let ride): try await take([.pickUp, .pickUp, .decline].randomElement(using: &dice)!, on: ride)
        case nil: comeToForeground()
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
