import Testing
@testable import TuberKit

/// Dead spots, lost replies, phones in pockets, and iOS stopping Tuber whenever it likes.
@MainActor
struct InterruptionTests {
    let world = World()

    @Test func askingAgainAfterALostReplyIsStillOneRide() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        phones[1].network.failOnce(.lostReply, after: 1)
        await #expect(throws: CloudError.self) { try await phones[1].requestRide() }

        try await phones[1].requestRide()
        #expect(world.icloud.rideHistory.count == 1)
    }

    @Test(arguments: Ride.Action.allCases)
    func tryingAgainAfterALostReplyIsFine(action: Ride.Action) async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        try await phones[1].requestRide()
        await world.settle()
        let ride = phones[0].requests.first
        if action == .pickUp { try await phones[0].take(.accept, on: ride) }
        await world.settle()

        let phone = action == .cancel ? phones[1] : phones[0]
        phone.network.failOnce(.lostReply, after: 1)
        await #expect(throws: CloudError.self) { try await phone.take(action, on: ride) }
        let history = world.icloud.rideHistory

        try await phone.take(action, on: ride)
        #expect(world.icloud.rideHistory == history)
    }

    @Test func aSlowSyncNeverUndoesWhatYouJustDid() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let alex = phones[1]
        await alex.beginSlowSync()
        try await alex.requestRide()

        alex.network.releaseReply()
        for _ in 0..<50 {
            #expect(alex.phase?.ride != nil)
            await Task.yield()
        }
    }

    @Test func newsThatArrivesDuringASlowSyncIsNotMissed() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let taylor = phones[0]
        await taylor.beginSlowSync()
        try await phones[1].requestRide()
        await world.settle()
        #expect(taylor.alerts.count == 1)

        taylor.network.releaseReply()
        await world.settle()
        #expect(taylor.requests.count == 1)
    }

    @Test func aDeadSpotOnTheWayHeals() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        await world.advance(by: .seconds(6))

        taylor.network.nextFault = { .lostRequest }
        taylor.location.move(to: 2)
        await world.advance(by: .seconds(60))
        #expect(taylor.session?.trouble != nil)
        #expect(alex.position(of: taylor)?.latitude == 1)

        taylor.network.nextFault = { nil }
        await world.advance(by: .seconds(6))
        #expect(taylor.session?.trouble == nil)
        #expect(alex.position(of: taylor)?.latitude == 2)
    }

    /// iOS lets an app follow the location in the background only if it started doing so on screen.
    @Test(arguments: [false, true])
    func lockingThePhoneRightAfterAccepting(syncsInTheMeantime: Bool) async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let (taylor, alex) = (phones[0], phones[1])
        try await alex.requestRide()
        await world.settle()

        taylor.network.failOnce(.heldReply)
        async let accept: Void = taylor.take(.accept, on: taylor.requests.first)
        await taylor.network.waitUntilHoldingReply()
        #expect(taylor.session?.isChangingRide == true)
        if syncsInTheMeantime { taylor.model.wake() }
        await world.settle()
        taylor.isInBackground = true
        taylor.network.releaseReply()
        try await accept
        #expect(taylor.session?.isChangingRide == false)
        await world.settle()

        taylor.location.move(to: 5)
        await world.advance(by: .seconds(6))
        #expect(alex.position(of: taylor)?.latitude == 5)
    }

    /// iCloud got the message, so Alex is waiting for a car that the phone in it knows nothing about.
    @Test func steppingIntoAnElevatorRightAfterAccepting() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let (taylor, alex) = (phones[0], phones[1])
        try await alex.requestRide()
        await world.settle()

        taylor.network.loseConnection(after: nil, .lostReply)
        await #expect(throws: CloudError.self) { try await taylor.take(.accept, on: taylor.requests.first) }
        taylor.isInBackground = true
        await world.advance(by: .seconds(60))

        taylor.network.nextFault = { nil }
        taylor.location.move(to: 5)
        await world.advance(by: .seconds(20))
        #expect(alex.position(of: taylor)?.latitude == 5)
    }

    /// Without a connection, no sync comes along that would notice.
    @Test func aTapInADeadSpotDoesNotKeepTuberRunning() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        phones[1].network.nextFault = { .lostRequest }
        await #expect(throws: CloudError.self) { try await phones[1].requestRide() }
        phones[1].isInBackground = true
        #expect(phones[1].isSuspended)
    }

    @Test func takingBackARequestIsNotLeftUndone() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        let (taylor, alex, sam) = (phones[0], phones[1], phones[2])
        try await taylor.requestRide()
        try await alex.requestRide()
        await world.settle()

        // Taylor's phone loses the connection as soon as iCloud knows who drives.
        taylor.network.loseConnection(after: nil, nil)
        try await taylor.take(.accept, on: taylor.requests.first)
        await world.settle()
        #expect(sam.requests.isEmpty)
    }

    @Test func erasingAPositionIsNotLeftUndone() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        await world.advance(by: .seconds(6))
        alex.isInBackground = true

        // Alex's phone hears that the ride is over, and loses the connection right after.
        alex.network.failOnce(.lostRequest, after: 1)
        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        await world.advance(by: .seconds(20))
        #expect(alex.isSuspended)
        #expect(world.peopleFollowed.isEmpty)
    }

    /// The phone has to know by itself that its position is out there, because no sync has brought that back yet.
    @Test func erasingAPositionThatWasJustPublished() async throws {
        let (taylor, _) = try await world.rideInProgress()
        taylor.network.loseConnection(after: nil, nil)
        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        await #expect(throws: CloudError.self) { try await taylor.requestRide() }
        taylor.isInBackground = true
        await world.settle()

        taylor.network.nextFault = { nil }
        await world.advance(by: .seconds(20))
        #expect(taylor.isSuspended)
        #expect(world.peopleFollowed.isEmpty)
    }

    @Test func iOSRelaunchingTuberInADeadSpot() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        taylor.isInBackground = true
        taylor.network.nextFault = { .lostRequest }
        await taylor.relaunch()
        await world.advance(by: .seconds(60))
        #expect(taylor.session == nil)

        taylor.network.nextFault = { nil }
        taylor.location.move(to: 3)
        await world.advance(by: .seconds(20))
        #expect(alex.position(of: taylor)?.latitude == 3)
    }

    /// Tuber may be trying again by itself just when it wakes up. By the time the second attempt is through, a ride can be underway.
    @Test func startingOverTwiceKeepsTheFirstSession() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        phones[0].network.failOnce(.lostRequest)
        await phones[0].relaunch()
        let first = Task { await phones[0].model.start() }
        let second = Task { await phones[0].model.start() }
        await first.value
        let session = try #require(phones[0].session)
        await second.value
        #expect(phones[0].session === session)
    }

    /// Someone scans the code with the Camera app when Tuber, having failed once, has just settled for a party of their own.
    @Test func scanningWhileTuberTriesAgain() async throws {
        let taylor = await world.phone(of: "Taylor")
        await taylor.enterName()
        let code = try await taylor.code()
        let alex = await world.phone(of: "Alex")
        alex.network.failOnce(.lostRequest)
        await alex.enterName()

        alex.network.failOnce(.heldReply, after: 4)
        async let retry: Void = alex.model.start()
        await alex.network.waitUntilHoldingReply()
        async let scan: Void = alex.scan(code)
        await world.settle()
        alex.network.releaseReply()
        _ = await (retry, scan)
        #expect(alex.others == ["Taylor"])
    }

    @Test func nobodyIsFollowedOutsideOfAParty() async {
        let taylor = await world.phone(of: "Taylor")
        taylor.location.runsInBackground = true
        await taylor.relaunch()
        #expect(!taylor.location.runsInBackground)
    }

    @Test func signingOutOfICloudAndBackIn() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        phones[1].network.nextFault = { .refused(.signedOut) }
        await world.advance(by: .seconds(30))
        guard case .unavailable(.signedOut) = phones[1].model.screen else { Issue.record("Nobody noticed."); return }

        phones[1].network.nextFault = { nil }
        phones[1].comeToForeground()
        await world.settle()
        #expect(phones[1].others == ["Taylor"])
    }

    @Test func iCloudIsLeftAloneForAsLongAsItAsks() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        phones[0].network.failOnce(.refused(.unavailable(retryAfter: 60)))
        phones[0].model.wake()
        await world.settle()
        let count = phones[0].network.requestCount

        await world.advance(by: .seconds(59))
        #expect(phones[0].network.requestCount == count)
        await world.advance(by: .seconds(1))
        #expect(phones[0].network.requestCount > count)
    }

    @Test func iCloudIsNotKeptBusyForNothing() async throws {
        let (taylor, _) = try await world.rideInProgress()
        func requests(during duration: Duration) async -> Int {
            let count = taylor.network.requestCount
            await world.advance(by: duration)
            return taylor.network.requestCount - count
        }
        // Nobody moves, so there is nothing to do but look.
        #expect(await requests(during: .seconds(30)) == 10)

        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        await world.settle()
        #expect(await requests(during: .seconds(60)) == 4)
    }
}

extension Phone {
    /// Leaves this phone waiting for a sync that iCloud has already answered.
    fileprivate func beginSlowSync() async {
        network.failOnce(.heldReply)
        model.wake()
        await network.waitUntilHoldingReply()
    }
}
