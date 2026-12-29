import Testing
@testable import TuberKit

@MainActor
struct RideTests {
    let world = World()

    @Test func aRideFromStartToFinish() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let (taylor, alex) = (phones[0], phones[1])
        taylor.isInBackground = true
        alex.location.move(to: 10)

        try await alex.requestRide()
        await world.advance(by: .seconds(3))
        #expect(taylor.alerts.last?.title == "Alex needs a ride")

        taylor.comeToForeground()
        await world.settle()
        let ride = try #require(taylor.requests.first)
        #expect(taylor.session?.party.position(of: alex.member, during: ride) == alex.location.latest)

        alex.isInBackground = true
        taylor.location.move(to: 1)
        try await taylor.take(.accept, on: ride)
        await world.settle()
        #expect(alex.alerts.last?.title == "Taylor is on the way")

        // Taylor switches to a navigation app, and Alex watches the car approach.
        taylor.isInBackground = true
        alex.comeToForeground()
        for latitude in stride(from: 2.0, through: 9, by: 1) {
            taylor.location.move(to: latitude)
            await world.advance(by: .seconds(6))
            #expect(alex.position(of: taylor) == taylor.location.latest)
        }

        // Alex wanders to another door, and Taylor can tell.
        alex.location.move(to: 11)
        await world.advance(by: .seconds(6))
        #expect(taylor.position(of: alex) == alex.location.latest)

        taylor.comeToForeground()
        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        await world.advance(by: .seconds(15))
        expectNobodyIsFollowed(phones)
    }

    /// Whoever is driving may not get to it.
    @Test func theRiderCanEndTheRideToo() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        taylor.isInBackground = true
        await world.advance(by: .seconds(6))

        try await alex.take(.pickUp, on: alex.phase?.ride)
        await world.advance(by: .seconds(15))
        expectNobodyIsFollowed([taylor, alex])
    }

    /// Alex's own ride is still in iCloud when it's Alex's turn to drive.
    @Test func takingTurns() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        try await taylor.requestRide()
        await world.settle()

        try await alex.take(.accept, on: alex.requests.first)
        await world.settle()
        #expect(taylor.phase == .riding(try #require(alex.phase?.ride), driver: alex.member))
    }

    @Test func onlyOneDriverWins() async throws {
        let phones = try await world.party(of: "Alex", "Taylor", "Sam")
        try await phones[0].requestRide()
        await world.settle()
        let (taylor, sam) = (phones[1], phones[2])

        async let taylorWins = taylor.acceptsFirstRequest()
        async let samWins = sam.acceptsFirstRequest()
        let wins = await (taylor: taylorWins, sam: samWins)
        await world.settle()

        #expect(wins.taylor != wins.sam)
        #expect((taylor.phase?.ride != nil) == wins.taylor)
        #expect((sam.phase?.ride != nil) == wins.sam)
    }

    /// Taylor's phone never hears that the first one worked, so it still offers both.
    @Test func acceptingTwoPeopleAtOnce() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        try await alex.requestRide()
        await world.advance(by: .seconds(1))
        try await sam.requestRide()
        await world.settle()

        taylor.network.failOnce(.lostReply, after: 1)
        await #expect(throws: CloudError.self) { try await taylor.take(.accept, on: taylor.requests.first) }
        try await taylor.take(.accept, on: taylor.requests.last)
        await world.settle()
        #expect(taylor.phase?.ride?.rider == alex.member)
        #expect(alex.phase?.ride?.status == .accepted(driver: taylor.member))
        #expect(sam.phase?.ride?.status == .requested(declinedBy: [taylor.member]))
        #expect(sam.alerts.last?.title == "Taylor can’t make it")
    }

    /// With a bad connection, Taylor's own request can get through after they have accepted Alex's, and Sam is quick to answer.
    @Test func beingAcceptedWhileDrivingSomeoneElse() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        try await alex.requestRide()
        await world.settle()
        try await taylor.take(.accept, on: taylor.requests.first)

        let zone = try #require(world.icloud.zone(of: taylor.member))
        let now = try #require(alex.phase?.ride?.requestedAt)
        let request = try Ride(rider: taylor.member, at: now).applying(.accept, by: sam.member, at: now)
        try world.icloud.save([request.record(in: zone)], policy: .allKeys, in: zone, by: sam.member)
        await world.settle()
        #expect(alex.phase == .riding(try #require(taylor.phase?.ride), driver: taylor.member))
        #expect(sam.phase == .free(requests: []))
    }

    @Test func whoeverIsTooLateToAcceptKeepsAsking() async throws {
        let phones = try await world.party(of: "Alex", "Taylor", "Sam")
        let (alex, taylor, sam) = (phones[0], phones[1], phones[2])
        try await alex.requestRide()
        try await taylor.requestRide()
        await world.settle()

        let request = alex.requests.first
        try await sam.take(.accept, on: request)
        await #expect(throws: Ride.MovedOn.self) { try await alex.take(.accept, on: request) }
        await world.settle()
        #expect(sam.phase?.ride?.rider == taylor.member)
        #expect(alex.phase?.ride?.status == .requested(declinedBy: []))
    }

    @Test func aRequestDuringARideWaitsUntilItIsOver() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        try await alex.requestRide()
        await world.settle()
        try await taylor.take(.accept, on: taylor.requests.first)
        try await sam.requestRide()
        await world.settle()
        #expect(taylor.requests.isEmpty)

        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        #expect(taylor.requests == [sam.phase?.ride])
    }

    @Test func decliningAtTheSameMomentCountsForBoth() async throws {
        let phones = try await world.party(of: "Alex", "Taylor", "Sam")
        try await phones[0].requestRide()
        await world.settle()
        let (taylor, sam) = (phones[1], phones[2])

        async let taylorDeclines: Void = taylor.take(.decline, on: taylor.requests.first)
        async let samDeclines: Void = sam.take(.decline, on: sam.requests.first)
        _ = try await (taylorDeclines, samDeclines)
        await world.settle()

        #expect(phones[0].phase?.ride?.status == .requested(declinedBy: [taylor.member, sam.member]))
        #expect(phones[0].alerts.last?.title == "Sam and Taylor can’t make it")
    }

    @Test func aDriverWhoBacksOutPutsTheRequestBackUp() async throws {
        let phones = try await world.party(of: "Alex", "Taylor", "Sam")
        try await phones[0].requestRide()
        await world.settle()
        try await phones[1].take(.accept, on: phones[1].requests.first)
        await world.settle()
        #expect(phones[2].requests.isEmpty)

        try await phones[1].take(.decline, on: phones[1].phase?.ride)
        await world.settle()
        #expect(phones[0].alerts.last?.title == "Taylor can’t make it")
        #expect(phones[1].requests.isEmpty)
        #expect(phones[2].requests.count == 1)
        #expect(phones[2].alerts.last?.title == "Alex still needs a ride")
    }

    @Test func cancellingTellsTheDriver() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        taylor.isInBackground = true

        try await alex.take(.cancel, on: alex.phase?.ride)
        await world.advance(by: .seconds(3))
        #expect(taylor.alerts.last?.title == "Alex cancelled")
        #expect(taylor.alerts.last?.isUrgent == true)
        #expect(taylor.isSuspended)
    }

    /// Whoever asked during the ride only made it onto the driver's list of notifications, without a sound.
    @Test func cancellingTellsTheDriverWhoElseIsWaiting() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        try await sam.requestRide()
        await world.settle()
        try await taylor.take(.accept, on: taylor.requests.first)
        try await alex.requestRide()
        await world.advance(by: .seconds(1))
        #expect(taylor.alerts.last?.isUrgent == false)

        try await sam.take(.cancel, on: sam.phase?.ride)
        await world.settle()
        #expect(taylor.alerts.last?.title == "Sam cancelled")
        #expect(taylor.alerts.last?.body == "Alex needs a ride. Open Tuber to answer.")
    }

    @Test func acceptingARideThatWasCancelledIsRefused() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        try await phones[1].requestRide()
        await world.settle()
        let ride = phones[0].requests.first
        try await phones[1].take(.cancel, on: ride)
        try await phones[1].requestRide()
        // Taylor's phone gets the alert before Tuber is on screen, so only being refused can tell Tuber.
        phones[0].isInBackground = true
        await world.settle()
        phones[0].isInBackground = false

        await #expect(throws: Ride.MovedOn.self) { try await phones[0].take(.accept, on: ride) }
        await world.settle()
        #expect(phones[0].requests == [phones[1].phase?.ride])
    }

    /// Someone who opens Tuber hours later may tap before the screen has caught up.
    @Test func acceptingARequestThatHasRunOutIsRefused() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        try await phones[1].requestRide()
        await world.settle()
        let ride = phones[0].requests.first
        phones[0].isInBackground = true
        await world.advance(by: .seconds(Ride.lifetime))
        #expect(phones[1].phase == .free(requests: []))

        await #expect(throws: Ride.MovedOn.self) { try await phones[0].take(.accept, on: ride) }
        #expect(world.icloud.rideHistory.count == 1)
    }

    @Test func aForgottenRideStopsSharingLocations() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        taylor.isInBackground = true
        alex.isInBackground = true

        await world.advance(by: .seconds(Ride.lifetime + 5))
        expectNobodyIsFollowed([taylor, alex])
    }

    /// Whoever asked may only ever read the answers on the lock screen.
    @Test func nobodyIsFollowedOnceEveryoneHasSaidNo() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        alex.location.move(to: 1)
        try await alex.requestRide()
        await world.settle()
        alex.isInBackground = true

        try await taylor.take(.decline, on: taylor.requests.first)
        alex.location.move(to: 2)
        await world.advance(by: .seconds(15))
        let ride = try #require(sam.requests.first)
        #expect(sam.session?.party.position(of: alex.member, during: ride) == alex.location.latest)

        try await sam.take(.decline, on: ride)
        await world.advance(by: .seconds(15))
        #expect(alex.isSuspended)
        #expect(world.peopleFollowed.isEmpty)
    }

    @Test func thePickupSpotFromLastTimeIsNeverShown() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        // Alex's phone dies before it can clean up after itself, and comes back without a fix.
        alex.network.nextFault = { .lostRequest }
        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        alex.location.latest = nil
        alex.network.nextFault = { nil }

        try await alex.requestRide()
        await world.settle()
        let ride = try #require(taylor.requests.first)
        #expect(taylor.session?.party.position(of: alex.member, during: ride) == nil)
    }

    /// Both would wait for the other forever if they only saw their own request.
    @Test(arguments: 0..<2)
    func askingEachOtherAtOnce(whoDrives: Int) async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (driver, rider, sam) = (phones[whoDrives], phones[1 - whoDrives], phones[2])
        phones.forEach { $0.isInBackground = true }
        async let first: Void = driver.requestRide()
        async let second: Void = rider.requestRide()
        _ = try await (first, second)
        await world.settle()
        #expect(driver.alerts.map(\.title) == ["\(rider.name) needs a ride"])
        #expect(rider.alerts.map(\.title) == ["\(driver.name) needs a ride"])

        driver.comeToForeground()
        await world.settle()
        try await driver.take(.accept, on: driver.requests.first)
        rider.comeToForeground()
        sam.comeToForeground()
        await world.settle()
        #expect(rider.phase == .riding(try #require(driver.phase?.ride), driver: driver.member))
        // Nobody should set off for someone who is driving.
        #expect(sam.requests.isEmpty)
        #expect(sam.alerts.last?.title == "\(driver.name) is picking up \(rider.name)")

        try await driver.take(.pickUp, on: driver.phase?.ride)
        await world.advance(by: .seconds(15))
        expectNobodyIsFollowed(phones)
    }

    /// Both could end up on the way to each other, or neither.
    @Test(arguments: 0..<20)
    func acceptingEachOtherAtOnce(seed: UInt64) async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let (taylor, alex) = (phones[0], phones[1])
        async let first: Void = taylor.requestRide()
        async let second: Void = alex.requestRide()
        _ = try await (first, second)
        await world.settle()

        var dice = Dice(state: seed)
        for phone in phones {
            var delays = Dice(state: dice.next())
            phone.network.nextFault = { .slowRequest(.seconds(Int.random(in: 0...2, using: &delays))) }
        }
        async let taylorAccepts = taylor.acceptsFirstRequest()
        async let alexAccepts = alex.acceptsFirstRequest()
        await world.advance(by: .seconds(30))
        let wins = await (taylor: taylorAccepts, alex: alexAccepts)
        #expect(wins.taylor != wins.alex)
        let (driver, rider) = wins.taylor ? (taylor, alex) : (alex, taylor)
        #expect(rider.phase == .riding(try #require(driver.phase?.ride), driver: driver.member))
    }

    /// Only accepting takes back your own request.
    @Test func decliningKeepsYourOwnRequest() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let (taylor, alex) = (phones[0], phones[1])
        try await taylor.requestRide()
        try await alex.requestRide()
        await world.settle()

        try await alex.take(.decline, on: alex.requests.first)
        await world.settle()
        #expect(taylor.requests == [alex.phase?.ride])
    }

    /// A single alert can stand for several changes, and the last one may matter the least.
    @Test func newsAboutOthersNeverHidesARequest() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam", "Robin")
        let (taylor, alex, sam, robin) = (phones[0], phones[1], phones[2], phones[3])
        try await alex.requestRide()
        await world.settle()
        try await taylor.take(.accept, on: taylor.requests.first)
        await world.settle()
        #expect(robin.alerts.last?.title == "Taylor is picking up Alex")

        try await sam.requestRide()
        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        await world.settle()
        #expect(robin.alerts.last?.title == "Sam needs a ride")

        await world.advance(by: .seconds(120))
        try await alex.requestRide()
        try await alex.take(.cancel, on: alex.phase?.ride)
        await world.settle()
        #expect(robin.alerts.last?.title == "Sam needs a ride")
    }

    @Test func newsAboutOthersNeverHidesAnAnswer() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        try await alex.requestRide()
        await world.advance(by: .seconds(1))
        try await sam.requestRide()
        await world.settle()

        try await taylor.take(.accept, on: taylor.requests.first)
        await world.advance(by: .seconds(10))
        try await sam.take(.cancel, on: sam.phase?.ride)
        await world.settle()
        #expect(alex.alerts.last?.title == "Taylor is on the way")
    }

    private func expectNobodyIsFollowed(_ phones: [Phone], sourceLocation: SourceLocation = #_sourceLocation) {
        for phone in phones {
            #expect(phone.phase == .free(requests: []), sourceLocation: sourceLocation)
            #expect(!phone.location.runsInBackground, sourceLocation: sourceLocation)
        }
        #expect(world.peopleFollowed.isEmpty, sourceLocation: sourceLocation)
    }
}

extension Phone {
    fileprivate func acceptsFirstRequest() async -> Bool {
        do {
            try await take(.accept, on: requests.first)
            return true
        } catch {
            return false
        }
    }
}
