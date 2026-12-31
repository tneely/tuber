import Foundation
import Testing
@testable import TuberKit

@MainActor
struct LinkingTests {
    let world = World()

    /// A phone that has a name, and an empty party of its own.
    private func phone(of name: String) async -> Phone {
        let phone = await world.phone(of: name)
        await phone.enterName()
        await world.settle()
        return phone
    }

    @Test func scanningACodeLinksBothPhones() async throws {
        let taylor = await world.phone(of: "Taylor")
        #expect(taylor.session == nil)
        await taylor.enterName()
        let alex = await phone(of: "Alex")

        await alex.scan(try await taylor.code())
        await world.advance(by: .seconds(3))
        #expect(taylor.others == ["Alex"])
        #expect(alex.others == ["Taylor"])
        #expect(world.icloud.zones.count == 1)
    }

    @Test func scanningWithTheCameraBeforeEverOpeningTuber() async throws {
        let taylor = await phone(of: "Taylor")
        let alex = await world.phone(of: "Alex")
        await alex.scan(try await taylor.code())
        #expect(alex.session == nil)

        await alex.enterName()
        #expect(alex.others == ["Taylor"])
        #expect(world.icloud.zones.count == 1)
    }

    @Test(arguments: 0..<5)
    func scanningWithTheCameraWhileTuberSetsUp(step: Int) async throws {
        let taylor = await phone(of: "Taylor")
        let code = try await taylor.code()
        let alex = await world.phone(of: "Alex")

        alex.network.failOnce(.heldReply, after: step)
        async let entering: Void = alex.enterName()
        await alex.network.waitUntilHoldingReply()
        async let scan: Void = alex.scan(code)
        alex.network.releaseReply()
        _ = await (entering, scan)
        #expect(alex.others == ["Taylor"])
    }

    @Test func scanningWithTheCameraWhileTuberIsClosed() async throws {
        let taylor = await phone(of: "Taylor")
        let alex = await phone(of: "Alex")
        await alex.relaunch(scanning: try await taylor.code())
        #expect(alex.others == ["Taylor"])
    }

    @Test func aCodeLetsEveryoneInUntilThePartyEnds() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        #expect(phones[2].others == ["Alex", "Taylor"])
        let code = try await phones[0].code()
        try await phones[0].leave()

        let robin = await phone(of: "Robin")
        await robin.scan(code)
        #expect(robin.model.problem as? CloudError == .badInvitation)
        #expect(robin.others == [])
    }

    @Test func aBadCodeDoesNotGetInTheWayOfStartingAParty() async throws {
        let alex = await world.phone(of: "Alex")
        await alex.scan(try #require(URL(string: "https://example.com/menu")))
        await alex.enterName()
        #expect(alex.model.problem as? CloudError == .badInvitation)
        #expect(alex.others == [])

        alex.model.problem = nil
        await alex.model.start()
        #expect(alex.model.problem == nil)
    }

    /// iCloud may know more about a useless code than that it doesn't work. Trying it over and over would get in the way as well.
    @Test func aCodeForAPartyThatIsOver() async throws {
        let taylor = await phone(of: "Taylor")
        let alex = await phone(of: "Alex")
        alex.network.failOnce(.refused(.partyGone), after: 4)
        await alex.scan(try await taylor.code())
        #expect(alex.model.problem as? CloudError == .partyGone)
        #expect(alex.others == [])
    }

    @Test func yourOwnCodeIsNoUse() async throws {
        let taylor = await phone(of: "Taylor")
        await taylor.scan(try await taylor.code())
        #expect(taylor.model.problem as? CloudError == .badInvitation)
        #expect(taylor.others == [])
    }

    /// Each could end up in the other's party, looking linked but never seeing the other's requests.
    @Test func scanningEachOtherAtOnceDoesNotSplitThem() async throws {
        let taylor = await phone(of: "Taylor")
        let alex = await phone(of: "Alex")
        let codes = (taylor: try await taylor.code(), alex: try await alex.code())

        async let first: Void = taylor.scan(codes.alex)
        async let second: Void = alex.scan(codes.taylor)
        _ = await (first, second)
        await world.advance(by: .seconds(15))
        #expect(taylor.others?.isEmpty == alex.others?.isEmpty)

        if alex.others == [] { await alex.scan(try await taylor.code()) }
        await world.advance(by: .seconds(3))
        #expect(taylor.others == ["Alex"])
        #expect(alex.others == ["Taylor"])
        #expect(world.icloud.zones.count == 1)
    }

    @Test(arguments: 0..<9)
    func takingAWhileToLink(step: Int) async throws {
        let taylor = await phone(of: "Taylor")
        let alex = await phone(of: "Alex")
        let code = try await taylor.code()

        alex.network.failOnce(.heldReply, after: step)
        async let scan: Void = alex.scan(code)
        await alex.network.waitUntilHoldingReply()
        await world.advance(by: .seconds(6))
        alex.network.releaseReply()
        await scan
        await world.advance(by: .seconds(3))
        #expect(alex.others == ["Taylor"])
        #expect(taylor.others == ["Alex"])
        #expect(alex.model.problem == nil)
    }

    @Test(arguments: 0..<9, [SimulatedNetwork.Fault.lostRequest, .lostReply])
    func losingTheConnectionWhileLinking(step: Int, fault: SimulatedNetwork.Fault) async throws {
        let taylor = await phone(of: "Taylor")
        let alex = await phone(of: "Alex")
        alex.network.failOnce(fault, after: step)
        await alex.scan(try await taylor.code())
        await world.advance(by: .seconds(20))
        #expect(alex.others == ["Taylor"])
        #expect(taylor.others == ["Alex"])
        #expect(world.icloud.zones.count == 1)
        #expect(alex.model.problem == nil)
    }

    /// Tuber may just be trying again by itself, with an outdated idea of where things stand.
    @Test func scanningWhileTuberIsTryingAgain() async throws {
        let taylor = await phone(of: "Taylor")
        let alex = await phone(of: "Alex")
        let code = try await taylor.code()

        alex.network.failOnce(.heldReply)
        async let retry: Void = alex.model.start()
        await alex.network.waitUntilHoldingReply()
        async let scan: Void = alex.scan(code)
        await world.settle()
        alex.network.releaseReply()
        _ = await (retry, scan)
        #expect(alex.others == ["Taylor"])
    }

    @Test func aSecondCodeCanArriveWhileTheFirstIsJoining() async throws {
        let taylor = await phone(of: "Taylor")
        let robin = await phone(of: "Robin")
        let alex = await phone(of: "Alex")
        let codes = (try await taylor.code(), try await robin.code())

        alex.network.failOnce(.heldReply, after: 4)
        async let first: Void = alex.scan(codes.0)
        await alex.network.waitUntilHoldingReply()
        async let second: Void = alex.scan(codes.1)
        await world.settle()
        alex.network.releaseReply()
        _ = await (first, second)

        #expect(alex.titles == ["Robin", "Taylor"])
        #expect(alex.session?.id == robin.session?.id)
    }

    /// How the last sync with the old party ends says nothing about the connection or the new one.
    @Test(arguments: [false, true])
    func scanningDuringASync(dropsCancelledRequests: Bool) async throws {
        let taylor = await phone(of: "Taylor")
        let alex = await phone(of: "Alex")
        let oldSession = try #require(alex.session)
        alex.network.dropsCancelledRequests = dropsCancelledRequests
        alex.network.failOnce(.slowRequest(.seconds(5)))
        alex.model.wake()
        await world.settle()

        await alex.scan(try await taylor.code())
        await world.advance(by: .seconds(5))
        #expect(oldSession.trouble == nil)
        #expect(alex.others == ["Taylor"])
    }

    @Test func nobodyCanScanTheCodeOfAPhoneThatIsLinking() async throws {
        let taylor = await phone(of: "Taylor")
        let alex = await phone(of: "Alex")
        let code = try await taylor.code()

        // Alex's own party is about to end.
        alex.network.failOnce(.heldReply, after: 3)
        async let scan: Void = alex.scan(code)
        await alex.network.waitUntilHoldingReply()
        let isShowingItsCode = alex.session != nil
        alex.network.releaseReply()
        await scan
        #expect(!isShowingItsCode)
        #expect(alex.others == ["Taylor"])
    }

    @Test func aCodeFromSomeoneWhoHasSinceJoinedAnotherPartyIsRefused() async throws {
        let taylor = await phone(of: "Taylor")
        let alex = await phone(of: "Alex")
        let oldCode = try await alex.code()
        await alex.scan(try await taylor.code())

        let sam = await phone(of: "Sam")
        await sam.scan(oldCode)
        #expect(sam.model.problem as? CloudError == .badInvitation)
    }

    @Test func joiningTakesNoStorageOfYourOwn() async throws {
        let taylor = await phone(of: "Taylor")
        let alex = await world.phone(of: "Alex")
        world.icloud.membersWithFullStorage = [alex.member]
        await alex.enterName()
        guard case .unavailable(.storageFull) = alex.model.screen else { Issue.record("Nothing was stored."); return }

        await alex.scan(try await taylor.code())
        #expect(alex.others == ["Taylor"])
    }

    @Test func fixingATypoInYourName() async throws {
        let phones = try await world.party(of: "Taylor", "Alexx")
        try await phones[1].model.rename(to: "Alex")
        await world.advance(by: .seconds(15))
        #expect(phones[0].others == ["Alex"])

        try await phones[1].leave()
        #expect(phones[1].model.name == "Alex")
    }

    @Test func relaunchingPicksUpWhereYouLeftOff() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        await phones[1].relaunch()
        #expect(phones[1].others == ["Taylor"])
        #expect(phones[1].model.name == "Alex")
    }

    @Test func leavingAParty() async throws {
        let phones = try await world.party(of: "Taylor", "Alex", "Sam")
        try await phones[2].requestRide()
        try await phones[2].take(.cancel, on: phones[2].phase?.ride)
        await world.settle()

        try await phones[2].leave()
        await world.advance(by: .seconds(15))
        #expect(phones[0].others == ["Alex"])
        #expect(phones[2].others == [])
        // The one about the ride. Leaving is nobody's business.
        #expect(phones[0].alerts.count == 1)
    }

    @Test func nobodyIsFollowedOnceTheyHaveLeft() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        phones[1].location.move(to: 1)
        try await phones[1].requestRide()
        await world.settle()
        #expect(world.peopleFollowed == [phones[1].member])

        try await phones[1].take(.cancel, on: phones[1].phase?.ride)
        try await phones[1].leave()
        #expect(world.peopleFollowed.isEmpty)
    }

    @Test func endingAPartyLetsEveryoneGo() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        try await phones[0].leave()
        await world.advance(by: .seconds(15))
        #expect(phones.map(\.others) == [[], []])
        #expect(phones[0].model.problem == nil)
        #expect(phones[1].model.problem is AppModel.PartyOver)

        await phones[1].scan(try await phones[0].code())
        await world.advance(by: .seconds(3))
        #expect(phones[0].others == ["Alex"])
    }

    /// A new party is in the same place in iCloud as the last one of whoever started it.
    @Test func goingStraightFromOnePartyToTheNext() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        try await phones[0].leave()
        await phones[1].scan(try await phones[0].code())
        await world.advance(by: .seconds(15))
        #expect(phones[0].others == ["Alex"])
        #expect(phones[1].others == ["Taylor"])
        #expect(phones[1].model.problem == nil)
    }

    @Test func aPartyThatEndsWhileTuberIsStarting() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        phones[1].network.failOnce(.heldReply)
        async let start: Void = phones[1].model.start()
        await phones[1].network.waitUntilHoldingReply()
        try await phones[0].leave()
        phones[1].network.releaseReply()
        await start
        #expect(phones[1].others == [])
    }

    @Test func nobodyCanUseAPartyThatIsOver() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        try await phones[0].leave()
        phones[1].network.failOnce(.heldReply, after: 1)
        phones[1].model.wake()
        await phones[1].network.waitUntilHoldingReply()
        #expect(phones[1].session == nil)
        phones[1].network.releaseReply()
        await world.settle()
        #expect(phones[1].others == [])
    }

    @Test func nobodyCanUseAPartyTheyAreLeaving() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        phones[1].network.failOnce(.heldReply)
        async let leaving: Void = phones[1].leave()
        await phones[1].network.waitUntilHoldingReply()
        #expect(phones[1].session == nil)
        phones[1].network.releaseReply()
        try await leaving
        #expect(phones[1].others == [])
    }

    @Test(arguments: 0..<2, [SimulatedNetwork.Fault.lostRequest, .lostReply])
    func losingTheConnectionWhileLeaving(step: Int, fault: SimulatedNetwork.Fault) async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        phones[1].network.failOnce(fault, after: step)
        try await phones[1].leave()
        await world.advance(by: .seconds(15))
        #expect(phones[1].model.problem is CloudError)
        #expect(phones[1].model.name == "Alex")
        let isStillIn = phones[1].others == ["Taylor"]
        #expect(phones[0].others == (isStillIn ? ["Alex"] : []))
    }

    /// Whoever is halfway out of a party has to leave it for good before joining another.
    @Test func leavingIsNotLeftHalfDone() async throws {
        let phones = try await world.party(of: "Taylor", "Alex")
        let sam = await phone(of: "Sam")
        phones[1].network.failOnce(.lostRequest, after: 1)
        async let leaving: Void = phones[1].leave()
        async let scan: Void = phones[1].scan(try await sam.code())
        _ = try await (leaving, scan)
        await world.advance(by: .seconds(30))
        #expect(phones[1].titles == ["Sam"])
        #expect(phones[0].others == [])
        #expect(world.icloud.zones(of: phones[1].member).count == 1)
    }
}
