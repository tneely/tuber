import Foundation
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
        let ride = try #require(taylor.asks.first)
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

        try await alex.take(.accept, on: alex.asks.first)
        await world.settle()
        #expect(taylor.phase == .riding(try #require(alex.phase?.ride), driver: alex.member))
    }

    @Test func onlyOneDriverWins() async throws {
        let phones = try await world.party(of: "Alex", "Taylor", "Sam")
        try await phones[0].requestRide()
        await world.settle()
        let (taylor, sam) = (phones[1], phones[2])

        async let taylorWins = taylor.acceptsFirstAsk()
        async let samWins = sam.acceptsFirstAsk()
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
        await #expect(throws: CloudError.self) { try await taylor.take(.accept, on: taylor.asks.first) }
        try await taylor.take(.accept, on: taylor.asks.last)
        await world.settle()
        #expect(taylor.phase?.ride?.match?.rider == alex.member)
        #expect(alex.phase?.ride?.match?.driver == taylor.member)
        #expect(sam.phase?.ride?.status == .open(declinedBy: [taylor.member]))
        #expect(sam.alerts.last?.title == "Taylor can’t make it")
    }

    /// With a bad connection, Taylor's own request can get through after they have accepted Alex's, and Sam is quick to answer.
    @Test func beingAcceptedWhileDrivingSomeoneElse() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        try await alex.requestRide()
        await world.settle()
        try await taylor.take(.accept, on: taylor.asks.first)

        let zone = try #require(world.icloud.zones(of: taylor.member).first)
        let now = try #require(alex.phase?.ride?.requestedAt)
        let request = try Ride(.request, by: taylor.member, at: now).applying(.accept, by: sam.member, at: now)
        try world.icloud.save([request.record(in: zone)], policy: .allKeys, in: zone, by: sam.member)
        await world.settle()
        #expect(alex.phase == .riding(try #require(taylor.phase?.ride), driver: taylor.member))
        #expect(sam.phase == .free(asks: []))
    }

    @Test func whoeverIsTooLateToAcceptKeepsAsking() async throws {
        let phones = try await world.party(of: "Alex", "Taylor", "Sam")
        let (alex, taylor, sam) = (phones[0], phones[1], phones[2])
        try await alex.requestRide()
        try await taylor.requestRide()
        await world.settle()

        let request = alex.asks.first
        try await sam.take(.accept, on: request)
        await #expect(throws: Ride.MovedOn.self) { try await alex.take(.accept, on: request) }
        await world.settle()
        #expect(sam.phase?.ride?.match?.rider == taylor.member)
        #expect(alex.phase?.ride?.status == .open(declinedBy: []))
    }

    @Test func aRequestDuringARideWaitsUntilItIsOver() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        try await alex.requestRide()
        await world.settle()
        try await taylor.take(.accept, on: taylor.asks.first)
        try await sam.requestRide()
        await world.settle()
        #expect(taylor.asks.isEmpty)

        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        #expect(taylor.asks == [sam.phase?.ride])
    }

    @Test func decliningAtTheSameMomentCountsForBoth() async throws {
        let phones = try await world.party(of: "Alex", "Taylor", "Sam")
        try await phones[0].requestRide()
        await world.settle()
        let (taylor, sam) = (phones[1], phones[2])

        async let taylorDeclines: Void = taylor.take(.decline, on: taylor.asks.first)
        async let samDeclines: Void = sam.take(.decline, on: sam.asks.first)
        _ = try await (taylorDeclines, samDeclines)
        await world.settle()

        #expect(phones[0].phase?.ride?.status == .open(declinedBy: [taylor.member, sam.member]))
        #expect(phones[0].alerts.last?.title == "Sam and Taylor can’t make it")
    }

    @Test func aDriverWhoBacksOutPutsTheRequestBackUp() async throws {
        let phones = try await world.party(of: "Alex", "Taylor", "Sam")
        try await phones[0].requestRide()
        await world.settle()
        try await phones[1].take(.accept, on: phones[1].asks.first)
        await world.settle()
        #expect(phones[2].asks.isEmpty)

        try await phones[1].take(.decline, on: phones[1].phase?.ride)
        await world.settle()
        #expect(phones[0].alerts.last?.title == "Taylor can’t make it")
        #expect(phones[1].asks.isEmpty)
        #expect(phones[2].asks.count == 1)
        #expect(phones[2].alerts.last?.title == "Alex still needs a ride")
    }

    @Test func cancellingTellsTheDriver() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        taylor.isInBackground = true

        try await alex.take(.cancel, on: alex.phase?.ride)
        await world.advance(by: .seconds(3))
        #expect(taylor.alerts.last?.title == "Alex cancelled")
        #expect(taylor.alerts.last?.urgency == .high)
        #expect(taylor.isSuspended)
    }

    /// Whoever asked during the ride only made it onto the driver's list of notifications, without a sound.
    @Test func cancellingTellsTheDriverWhoElseIsWaiting() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        try await sam.requestRide()
        await world.settle()
        try await taylor.take(.accept, on: taylor.asks.first)
        try await alex.requestRide()
        await world.advance(by: .seconds(1))
        #expect(taylor.alerts.last?.urgency == .low)

        try await sam.take(.cancel, on: sam.phase?.ride)
        await world.settle()
        #expect(taylor.alerts.last?.title == "Sam cancelled")
        #expect(taylor.alerts.last?.body == "Alex needs a ride. Open Tuber to answer.")
    }

    @Test func acceptingARideThatWasCancelledIsRefused() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        try await phones[1].requestRide()
        await world.settle()
        let ride = phones[0].asks.first
        try await phones[1].take(.cancel, on: ride)
        try await phones[1].requestRide()
        // Taylor's phone gets the alert before Tuber is on screen, so only being refused can tell Tuber.
        phones[0].isInBackground = true
        await world.settle()
        phones[0].isInBackground = false

        await #expect(throws: Ride.MovedOn.self) { try await phones[0].take(.accept, on: ride) }
        await world.settle()
        #expect(phones[0].asks == [phones[1].phase?.ride])
    }

    /// Someone who opens Tuber hours later may tap before the screen has caught up.
    @Test func acceptingARequestThatHasRunOutIsRefused() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        try await phones[1].requestRide()
        await world.settle()
        let ride = phones[0].asks.first
        phones[0].isInBackground = true
        await world.advance(by: .seconds(Ride.lifetime))
        #expect(phones[1].phase == .free(asks: []))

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

        try await taylor.take(.decline, on: taylor.asks.first)
        alex.location.move(to: 2)
        await world.advance(by: .seconds(15))
        let ride = try #require(sam.asks.first)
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
        let ride = try #require(taylor.asks.first)
        #expect(taylor.session?.party.position(of: alex.member, during: ride) == nil)
    }

    @Test func revokingLocationPermissionErasesTheSharedPosition() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        await world.advance(by: .seconds(6))
        let ride = try #require(taylor.phase?.ride)
        #expect(taylor.position(of: alex) != nil)
        #expect(world.peopleFollowed == [taylor.member, alex.member])

        alex.location.latest = nil
        alex.location.isDenied = true
        await world.advance(by: .seconds(6))

        #expect(taylor.phase?.ride == ride)
        #expect(taylor.position(of: alex) == nil)
        #expect(world.peopleFollowed == [taylor.member])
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
        try await driver.take(.accept, on: driver.asks.first)
        rider.comeToForeground()
        sam.comeToForeground()
        await world.settle()
        #expect(rider.phase == .riding(try #require(driver.phase?.ride), driver: driver.member))
        // Nobody should set off for someone who is driving.
        #expect(sam.asks.isEmpty)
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
        async let taylorAccepts = taylor.acceptsFirstAsk()
        async let alexAccepts = alex.acceptsFirstAsk()
        await world.advance(by: .seconds(30))
        let wins = await (taylor: taylorAccepts, alex: alexAccepts)
        #expect(wins.taylor != wins.alex)
        let (driver, rider) = wins.taylor ? (taylor, alex) : (alex, taylor)
        #expect(rider.phase == .riding(try #require(driver.phase?.ride), driver: driver.member))
    }

    @Test func theDriverSaysThatTheyAreHere() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        alex.isInBackground = true
        #expect(alex.phase?.ride?.hasArrived == false)

        try await taylor.take(.arrive, on: taylor.phase?.ride)
        await world.settle()
        #expect(alex.alerts.last?.title == "Taylor is here")
        #expect(alex.alerts.last?.urgency == .high)
        await world.advance(by: .seconds(3))
        #expect(alex.phase?.ride?.hasArrived == true)

        // Both still see each other while Alex looks for the car.
        taylor.location.move(to: 7)
        await world.advance(by: .seconds(6))
        #expect(alex.position(of: taylor)?.latitude == 7)
        await #expect(throws: Ride.MovedOn.self) { try await alex.take(.arrive, on: alex.phase?.ride) }
    }

    @Test func aNoteReachesWhoeverAnswers() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        try await phones[1].requestRide(note: "Back door, two bags")
        await world.settle()
        #expect(phones[0].alerts.last?.body == "“Back door, two bags”")
        try await phones[0].take(.accept, on: phones[0].asks.first)
        #expect(phones[0].phase?.ride?.note == "Back door, two bags")
    }

    @Test func anOfferFromStartToFinish() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        phones.forEach { $0.location.move(to: 1) }
        try await taylor.offerRide(note: "Leaving at six")
        await world.settle()
        #expect(alex.alerts.last?.title == "Taylor is offering a ride")
        #expect(alex.asks == [taylor.phase?.ride])

        try await alex.take(.accept, on: alex.asks.first)
        await world.settle()
        #expect(taylor.alerts.last?.title == "Alex wants a ride")
        #expect(taylor.phase == .driving(try #require(alex.phase?.ride), rider: alex.member))
        #expect(alex.phase == .riding(try #require(taylor.phase?.ride), driver: taylor.member))
        #expect(sam.asks.isEmpty)
        #expect(taylor.position(of: alex) == alex.location.latest)

        try await alex.take(.pickUp, on: alex.phase?.ride)
        await world.advance(by: .seconds(15))
        expectNobodyIsFollowed(phones)
        #expect(sam.session?.party.history.map(\.driver) == [taylor.member])
    }

    @Test func onlyOnePersonGetsAnOfferedRide() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        try await phones[0].offerRide()
        await world.settle()
        async let alexWins = phones[1].acceptsFirstAsk()
        async let samWins = phones[2].acceptsFirstAsk()
        let wins = await (alex: alexWins, sam: samWins)
        #expect(wins.alex != wins.sam)
    }

    /// Someone else may want it.
    @Test func aRiderWhoBacksOutPutsTheOfferBackUp() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        try await taylor.offerRide()
        await world.settle()
        try await alex.take(.accept, on: alex.asks.first)
        await world.settle()

        try await alex.session?.backOut(of: try #require(alex.phase?.ride))
        await world.settle()
        #expect(taylor.alerts.last?.title == "No thanks from Alex")
        #expect(alex.asks.isEmpty)
        #expect(sam.asks == [taylor.phase?.ride])
    }

    @Test func anOfferNobodyTakesRunsOut() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        phones[0].location.move(to: 1)
        try await phones[0].offerRide()
        await world.advance(by: .seconds(30 * 60 + 15))
        expectNobodyIsFollowed(phones)
    }

    /// Alex asks just as Taylor offers, and both answer at once. Either way, it is one ride with Taylor at the wheel.
    @Test(arguments: 0..<20)
    func requestingAndOfferingAtOnce(seed: UInt64) async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let (taylor, alex) = (phones[0], phones[1])
        async let offer: Void = taylor.offerRide()
        async let request: Void = alex.requestRide()
        _ = try await (offer, request)
        await world.settle()

        var dice = Dice(state: seed)
        for phone in phones {
            var delays = Dice(state: dice.next())
            phone.network.nextFault = { .slowRequest(.seconds(Int.random(in: 0...2, using: &delays))) }
        }
        async let taylorAccepts = taylor.acceptsFirstAsk()
        async let alexAccepts = alex.acceptsFirstAsk()
        await world.advance(by: .seconds(30))
        let wins = await (taylor: taylorAccepts, alex: alexAccepts)
        #expect(wins.taylor != wins.alex)
        #expect(taylor.phase == .driving(try #require(alex.phase?.ride), rider: alex.member))
        #expect(alex.phase == .riding(try #require(taylor.phase?.ride), driver: taylor.member))
    }

    @Test func aPickupGoesDownInHistoryOnce() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        let pickupTime: TimeInterval = 8 * 60
        await world.advance(by: .seconds(pickupTime))
        // Both tap at once, and Taylor's phone never hears that it worked.
        taylor.network.failOnce(.lostReply, after: 1)
        async let first: Void? = try? taylor.take(.pickUp, on: taylor.phase?.ride)
        async let second: Void? = try? alex.take(.pickUp, on: alex.phase?.ride)
        _ = await (first, second)
        await world.advance(by: .seconds(15))
        for phone in [taylor, alex] {
            let party = try #require(phone.session?.party)
            #expect(party.history.count == 1)
            #expect(party.typicalPickupTime?.rounded() == pickupTime)
        }
    }

    /// Only accepting takes back your own request.
    @Test func decliningKeepsYourOwnRequest() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let (taylor, alex) = (phones[0], phones[1])
        try await taylor.requestRide()
        try await alex.requestRide()
        await world.settle()

        try await alex.take(.decline, on: alex.asks.first)
        await world.settle()
        #expect(taylor.asks == [alex.phase?.ride])
    }

    /// A single alert can stand for several changes, and the last one may matter the least.
    @Test func newsAboutOthersNeverHidesARequest() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam", "Robin")
        let (taylor, alex, sam, robin) = (phones[0], phones[1], phones[2], phones[3])
        try await alex.requestRide()
        await world.settle()
        try await taylor.take(.accept, on: taylor.asks.first)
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

        try await taylor.take(.accept, on: taylor.asks.first)
        await world.advance(by: .seconds(10))
        try await sam.take(.cancel, on: sam.phase?.ride)
        await world.settle()
        #expect(alex.alerts.last?.title == "Taylor is on the way")
    }

    private func expectNobodyIsFollowed(_ phones: [Phone], sourceLocation: SourceLocation = #_sourceLocation) {
        for phone in phones {
            #expect(phone.phase == .free(asks: []), sourceLocation: sourceLocation)
            #expect(!phone.location.runsInBackground, sourceLocation: sourceLocation)
        }
        #expect(world.peopleFollowed.isEmpty, sourceLocation: sourceLocation)
    }
}

extension Phone {
    fileprivate func acceptsFirstAsk() async -> Bool {
        do {
            try await take(.accept, on: asks.first)
            return true
        } catch {
            return false
        }
    }
}
