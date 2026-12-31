import Testing
@testable import TuberKit

/// Someone with more than one circle of people to share rides with.
@MainActor
struct PartiesTests {
    let world = World()

    /// Taylor and Alex live together. Taylor and Sam are in a band, which Sam has started.
    private func twoParties() async throws -> (taylor: Phone, alex: Phone, sam: Phone) {
        let phones = try await world.party(of: "Taylor", "Alex")
        let sam = await world.phone(of: "Sam")
        await sam.enterName()
        try await sam.session?.rename(to: "Band")
        await phones[0].scan(try await sam.code())
        await world.advance(by: .seconds(15))
        return (phones[0], phones[1], sam)
    }

    @Test func namingAParty() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        #expect(phones[0].titles == ["Alex and Sam"])
        try await phones[1].session?.rename(to: " Family ")
        await world.advance(by: .seconds(15))
        #expect(phones.map(\.titles) == [["Family"], ["Family"], ["Family"]])

        try await phones[2].session?.rename(to: " ")
        await world.advance(by: .seconds(15))
        #expect(phones.map(\.titles) == [["Alex and Sam"], ["Sam and Taylor"], ["Alex and Taylor"]])
    }

    @Test func scanningACodeAddsAParty() async throws {
        let (taylor, alex, sam) = try await twoParties()
        #expect(taylor.titles == ["Alex", "Band"])
        #expect(taylor.others == ["Sam"])
        #expect(alex.others == ["Taylor"])
        #expect(sam.others == ["Taylor"])

        try taylor.show("Alex")
        #expect(taylor.others == ["Alex"])
        await taylor.relaunch()
        #expect(taylor.others == ["Alex"])
    }

    @Test func scanningTheSameCodeTwiceOnlyShowsTheParty() async throws {
        let (taylor, _, sam) = try await twoParties()
        try taylor.show("Alex")
        await taylor.scan(try await sam.code())
        #expect(taylor.titles == ["Alex", "Band"])
        #expect(taylor.others == ["Sam"])
        #expect(taylor.model.problem == nil)
    }

    @Test(arguments: 0..<7, [SimulatedNetwork.Fault.lostRequest, .lostReply])
    func startingAPartyWithABadConnection(step: Int, fault: SimulatedNetwork.Fault) async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        phones[0].network.failOnce(fault, after: step)
        await phones[0].model.startParty(named: "Band")
        await world.advance(by: .seconds(20))
        #expect(phones[0].titles == ["Alex", "Band"])
        #expect(phones[0].others == [])
        #expect(world.icloud.zones.count == 2)
    }

    /// A name means that someone has plans for it.
    @Test func joiningKeepsAnEmptyPartyWithAName() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let sam = await world.phone(of: "Sam")
        await sam.enterName()
        try await sam.session?.rename(to: "Band")
        await sam.scan(try await phones[0].code())
        #expect(sam.titles == ["Alex and Taylor", "Band"])
    }

    @Test func joiningKeepsAnEmptyPartyWithAHistory() async throws {
        let (taylor, alex) = try await world.rideInProgress()
        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        await world.settle()
        try await alex.leave()
        await world.advance(by: .seconds(15))
        #expect(taylor.titles == ["New party"])

        let sam = await world.phone(of: "Sam")
        await sam.enterName()
        await taylor.scan(try await sam.code())
        #expect(taylor.titles == ["New party", "Sam"])
        try taylor.show("New party")
        #expect(taylor.session?.party.history.count == 1)
    }

    @Test func leavingOnePartyKeepsTheOther() async throws {
        let (taylor, _, sam) = try await twoParties()
        try await taylor.leave()
        await world.advance(by: .seconds(15))
        #expect(taylor.titles == ["Alex"])
        #expect(sam.others == [])
    }

    @Test func aPartyThatEndsLeavesTheOthersAlone() async throws {
        let (taylor, alex, sam) = try await twoParties()
        try taylor.show("Alex")
        try await alex.requestRide()
        await world.settle()
        try await taylor.take(.accept, on: taylor.asks.first)
        let session = taylor.session

        try await sam.leave()
        await world.advance(by: .seconds(15))
        #expect(taylor.titles == ["Alex"])
        #expect(taylor.session === session)
        #expect(taylor.model.problem?.localizedDescription == "“Band” is over")
    }

    /// Nobody is left there to follow Taylor, but Tuber keeps running for the other party.
    @Test(arguments: [false, true])
    func nobodyIsFollowedOnceTheirPartyIsOver(isUnderway: Bool) async throws {
        let (taylor, _, sam) = try await twoParties()
        taylor.location.move(to: 1)
        try await taylor.requestRide()
        await world.settle()
        if isUnderway { try await sam.take(.accept, on: sam.asks.first) }
        #expect(taylor.location.runsInBackground)
        #expect(sam.session?.hasRideUnderway == isUnderway)

        try await sam.leave()
        await world.advance(by: .seconds(15))
        #expect(taylor.titles == ["Alex"])
        #expect(!taylor.location.runsInBackground)
    }

    /// Alex starts a party, but has no room for one. That is no reason to keep them from the party they are in.
    @Test func startingAPartyWithFullStorage() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        world.icloud.membersWithFullStorage = [phones[1].member]
        await phones[1].model.startParty(named: "Band")
        #expect(phones[1].model.problem as? CloudError == .storageFull)
        #expect(phones[1].titles == ["Taylor"])
        #expect(world.icloud.zones.count == 1)
    }

    @Test func joiningAPartyWithFullStorage() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let sam = await world.phone(of: "Sam")
        await sam.enterName()
        let code = try await sam.code()
        world.icloud.membersWithFullStorage = [sam.member]
        await phones[1].scan(code)
        #expect(phones[1].model.problem as? CloudError == .hostStorageFull)
        #expect(phones[1].titles == ["Taylor"])

        world.icloud.membersWithFullStorage = []
        await phones[1].scan(code)
        #expect(phones[1].titles == ["Sam", "Taylor"])
    }

    /// Closing the screen where someone does both saves their name once the other is underway.
    @Test(arguments: [0, 1, 4, 8, 16])
    func fixingATypoWhileJoiningAParty(yields: Int) async throws {
        let phones = try await world.party(of: "Taylor", "Alexx")
        let sam = await world.phone(of: "Sam")
        await sam.enterName()
        let code = try await sam.code()
        async let scan: Void = phones[1].scan(code)
        for _ in 0..<yields { await Task.yield() }
        try await phones[1].model.rename(to: "Alex")
        await scan
        await world.advance(by: .seconds(15))
        #expect(phones[0].others == ["Alex"])
        #expect(sam.others == ["Alex"])
    }

    @Test func yourNameIsTheSameEverywhere() async throws {
        let (taylor, alex, sam) = try await twoParties()
        try await taylor.model.rename(to: "Tay")
        await world.advance(by: .seconds(15))
        #expect(alex.others == ["Tay"])
        #expect(sam.others == ["Tay"])
    }

    @Test func aRequestInAnotherPartyIsHardToMiss() async throws {
        let (taylor, alex, _) = try await twoParties()
        try await alex.requestRide()
        await world.settle()
        #expect(taylor.others == ["Sam"])
        #expect(taylor.parties?.asking.map(\.title) == ["Alex"])
        #expect(taylor.alerts.last?.partyTitle == "Alex")

        // What tapping the alert does, even if that is what launches Tuber.
        let party = try #require(taylor.alerts.last?.party)
        await taylor.relaunch()
        taylor.model.show(party)
        #expect(taylor.asks.count == 1)
        #expect(taylor.parties?.asking.isEmpty == true)
    }

    /// Taylor asks everyone they know, and turns to whoever answers.
    @Test func askingTwoPartiesAtOnce() async throws {
        let (taylor, alex, sam) = try await twoParties()
        taylor.location.move(to: 1)
        try await taylor.requestRide()
        try taylor.show("Alex")
        try await taylor.requestRide()
        await world.settle()
        try await sam.take(.accept, on: sam.asks.first)
        await world.advance(by: .seconds(6))
        #expect(taylor.others == ["Sam"])
        #expect(taylor.phase?.ride?.match?.driver == sam.member)
        #expect(alex.asks.isEmpty)
        #expect(alex.alerts.last?.title == "Taylor no longer needs a ride")

        try await sam.take(.pickUp, on: sam.phase?.ride)
        await world.advance(by: .seconds(15))
        #expect(world.peopleFollowed.isEmpty)
        #expect(!taylor.location.runsInBackground)
    }

    /// Both say yes before Taylor's phone can take back the other request.
    @Test func bothPartiesSayYesAtOnce() async throws {
        let (taylor, alex, sam) = try await twoParties()
        try await taylor.requestRide()
        await world.advance(by: .seconds(1))
        try taylor.show("Alex")
        try await taylor.requestRide()
        await world.settle()
        taylor.network.nextFault = { .lostRequest }
        try await sam.take(.accept, on: sam.asks.first)
        try await alex.take(.accept, on: alex.asks.first)
        taylor.network.nextFault = { nil }
        await world.advance(by: .seconds(15))
        // Sam's request came first.
        #expect(taylor.phase?.ride?.match?.driver == sam.member)
        #expect(sam.phase?.ride == taylor.phase?.ride)
        #expect(alex.phase == .free(asks: []))
        #expect(alex.alerts.last?.title == "Taylor cancelled")
    }

    @Test func nobodyTurnsAwayFromTheirRide() async throws {
        let (taylor, alex, _) = try await twoParties()
        try await alex.requestRide()
        await world.settle()
        try taylor.show("Alex")
        try await taylor.take(.accept, on: taylor.asks.first)
        try taylor.show("Band")
        #expect(taylor.others == ["Alex"])

        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        #expect(taylor.others == ["Sam"])
    }

    /// The other party loads first and has no use for this phone's location. Letting go of it would stop Tuber for good.
    @Test func iOSRelaunchingTuberDuringARide() async throws {
        let (taylor, alex, _) = try await twoParties()
        taylor.location.move(to: 1)
        try await alex.requestRide()
        await world.settle()
        try taylor.show("Alex")
        try await taylor.take(.accept, on: taylor.asks.first)
        taylor.isInBackground = true
        await taylor.relaunch()
        #expect(!taylor.isSuspended)

        taylor.location.move(to: 3)
        await world.advance(by: .seconds(6))
        #expect(alex.position(of: taylor)?.latitude == 3)
    }
}
