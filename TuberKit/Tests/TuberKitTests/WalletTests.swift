import Foundation
import Testing
@testable import TuberKit

private let rider = MemberID(rawValue: "rider")
private let driver = MemberID(rawValue: "driver")
private let other = MemberID(rawValue: "other")
private let noon = Date(timeIntervalSinceReferenceDate: 0)

struct WalletRulesTests {
    @Test func theCurrencyHasASensibleName() throws {
        #expect(Party().currency.title == "Tubles")
        #expect(Party().currency.describe(1) == "1 tuble")
        #expect(Party().currency.describe(0) == "0 tubles")

        let schmeckles = try #require(Currency(plural: " schmeckles\n"))
        #expect([1, 2].map(schmeckles.describe) == ["1 schmeckle", "2 schmeckles"])
        #expect(Currency(plural: "kisses", singular: "kiss")?.describe(1) == "1 kiss")
        #expect(["potatoes", "shoes", "wishes"].map { Currency(plural: $0)?.singular } == ["potato", "shoe", "wish"])
        #expect(Currency(plural: "s")?.singular == "s")
        #expect(Currency(plural: "🥔")?.title == "🥔")
        #expect(Currency(plural: " \n", singular: "tuble") == nil)
        #expect(Currency(plural: String(repeating: "a", count: 99))?.plural.count == Currency.longestName)
    }

    private func trip(from date: Date = noon, by driver: MemberID = driver) throws -> Trip {
        let ride = try Ride(.request, by: rider, at: date).applying(.accept, by: driver, at: date)
        return try #require(Trip(ride.applying(.pickUp, by: driver, at: date)))
    }

    private func party(payments: [Payment] = [], favors: [Favor] = []) -> Party {
        var party = Party()
        for (id, name) in [(rider, "Alex"), (driver, "Taylor"), (other, "Sam")] { party.members[id] = Member(id: id, name: name) }
        party.payments = Dictionary(uniqueKeysWithValues: payments.map { ($0.trip, $0) })
        party.favors = Dictionary(uniqueKeysWithValues: favors.map { ($0.id, $0) })
        return party
    }

    @Test(arguments: [(-5, 1), (0, 1), (20, 20), (.max, 1000)])
    func aPaymentIsNeitherNothingNorAFortune(amount: Int, paid: Int) throws {
        #expect(Payment(amount, for: try trip(), at: noon).amount == paid)
    }

    @Test func ridesEarnAndFavorsSpend() throws {
        let payments = [Payment(10, for: try trip(), at: noon), Payment(5, for: try trip(), at: noon)]
        let asked = Favor("Back rub", by: driver, from: rider, for: 6, at: noon + 60)
        let promised = try asked.applying(.promise, by: rider, at: noon + 120)
        let declined = try asked.applying(.decline, by: rider, at: noon + 120)
        let withdrawn = try asked.applying(.withdraw, by: driver, at: noon + 120)

        for (favor, left, lines) in [(asked, 9, 2), (promised, 9, 3), (declined, 15, 3), (withdrawn, 15, 2)] {
            let party = party(payments: payments, favors: [favor])
            #expect(party.balance(of: driver) == left)
            // Neither paying nor helping changes what someone has.
            #expect(party.balance(of: rider) == 0)
            #expect(party.balances.map(\.member.name) == ["Taylor", "Alex", "Sam"])
            #expect(party.entries.count == lines)
            #expect(party.entries.map(\.date) == party.entries.map(\.date).sorted(by: >))
        }
    }

    /// Every step a favor allows. Anything not listed must be refused.
    @Test func onlyTheseStepsAreAllowed() throws {
        let asked = Favor("Back rub", by: driver, from: rider, for: 6, at: noon)
        let answers: [(Favor.Action, MemberID, Favor.Status)] = [
            (.promise, rider, .promised), (.decline, rider, .declined), (.withdraw, driver, .withdrawn),
        ]
        for action in Favor.Action.allCases {
            for member in [rider, driver, other] {
                let answer = answers.first { $0.0 == action && $0.1 == member }
                let result = try? asked.applying(action, by: member, at: noon + 60)
                #expect(result?.status == answer?.2)
                // Once there is an answer, it stands. Giving the same one again isn't news.
                guard let result else { continue }
                for next in Favor.Action.allCases {
                    for someone in [rider, driver, other] {
                        let isRepeated = next == action && someone == member
                        #expect((try? result.applying(next, by: someone, at: noon + 120)) == (isRepeated ? result : nil))
                    }
                }
            }
        }
    }

    /// What Alex, Taylor and Sam each hear.
    private func news(in party: Party) -> [String] {
        [rider, driver, other].map { member in
            guard let news = News(me: member, now: noon, parties: [PartyID(rawValue: ""): party]).headline else { return "" }
            #expect(news.urgency < .high)
            return "\(news.title). \(news.body)\(news.urgency == .medium ? " ?" : "")"
        }
    }

    private let nothing = "There’s nothing you need to do."

    @Test func everyoneHearsAboutAPayment() throws {
        var party = party(payments: [Payment(1, for: try trip(), at: noon - 3600), Payment(10, for: try trip(), at: noon)])
        #expect(news(in: party) == [
            "Alex paid Taylor 10 tubles. \(nothing)",
            "Alex paid you 10 tubles. You have 11 tubles now. ?",
            "Alex paid Taylor 10 tubles. \(nothing)",
        ])
        party.currency = try #require(Currency(plural: "schmeckles"))
        #expect(news(in: party)[1] == "Alex paid you 10 schmeckles. You have 11 schmeckles now. ?")
    }

    /// Sam hears that there was a favor, but not which.
    @Test func whatAFavorIsStaysBetweenTwoPeople() throws {
        let asked = Favor("Back rub", by: driver, from: rider, for: 6, at: noon)
        let bystander = "Taylor asked Alex for a favor. \(nothing)"
        #expect(news(in: party(favors: [asked])) == ["Taylor is cashing in 6 tubles. “Back rub” ?", bystander, bystander])
        #expect(news(in: party(favors: [try asked.applying(.promise, by: rider, at: noon)]))
            == [bystander, "It’s a deal. Alex promised you “Back rub”. ?", bystander])
        #expect(news(in: party(favors: [try asked.applying(.decline, by: rider, at: noon)]))
            == [bystander, "Alex can’t do “Back rub”. You have your 6 tubles back. ?", bystander])
        #expect(news(in: party(favors: [try asked.applying(.withdraw, by: driver, at: noon)]))
            == ["Taylor no longer needs “Back rub”. \(nothing)", bystander, bystander])
    }
}

@MainActor
struct WalletTests {
    let world = World()

    @Test func fromARideToAFavor() async throws {
        let (taylor, alex) = try await world.finishedRide()
        taylor.isInBackground = true
        #expect(taylor.session?.unpaidTrip == nil)
        #expect(alex.session?.unpaidTrip != nil)

        try await alex.pay(20)
        await world.settle()
        #expect(alex.session?.unpaidTrip == nil)
        #expect(taylor.alerts.last?.title == "Alex paid you 20 tubles")

        taylor.comeToForeground()
        await world.settle()
        #expect(taylor.session?.balance == 20)
        alex.isInBackground = true
        try await taylor.cashIn(15, for: "Back rub", from: alex)
        #expect(taylor.session?.balance == 5)
        await world.settle()
        #expect(alex.alerts.last?.body == "“Back rub”")

        alex.comeToForeground()
        await world.settle()
        let favor = try #require(alex.session?.openFavors.first)
        #expect(alex.session?.isAsked(for: favor) == true)
        #expect(taylor.session?.isAsked(for: favor) == false)
        #expect([taylor, alex].allSatisfy { $0.session?.isPrivy(to: favor) == true })
        await world.advance(by: .seconds(5))
        try await alex.take(.promise, on: favor)
        await world.settle()
        #expect(taylor.alerts.last?.title == "It’s a deal")
        #expect(taylor.session?.openFavors == [])
        #expect(taylor.session?.balance == 5)
        #expect(taylor.session?.party == alex.session?.party)
    }

    @Test func aNoGivesTheMoneyBack() async throws {
        let (taylor, alex) = try await world.finishedRide()
        try await alex.pay(20)
        try await taylor.cashIn(20, for: "Back rub", from: alex)
        await world.settle()
        try await alex.take(.decline, on: alex.session?.openFavors.first)
        await world.settle()
        #expect(taylor.session?.balance == 20)
    }

    @Test func nobodySpendsMoreThanTheyHave() async throws {
        let (taylor, alex) = try await world.finishedRide()
        await #expect(throws: Favor.TooExpensive.self) { try await taylor.cashIn(1, for: "Back rub", from: alex) }
        try await alex.pay(20)
        try await taylor.cashIn(15, for: "Back rub", from: alex)
        await #expect(throws: Favor.TooExpensive.self) { try await taylor.cashIn(6, for: "Dinner", from: alex) }
        await world.settle()
        #expect(taylor.session?.balance == 5)
    }

    /// Taylor had the form open for a while.
    @Test func nobodyAsksAFavorOfSomeoneWhoHasLeft() async throws {
        let (taylor, alex) = try await world.finishedRide()
        try await alex.pay(20)
        await world.settle()
        try await alex.leave()
        await #expect(throws: Favor.HelperGone.self) { try await taylor.cashIn(5, for: "Back rub", from: alex) }
        await world.settle()
        #expect(taylor.session?.balance == 20)
    }

    /// Taylor has two phones.
    @Test func nobodySpendsTheSameMoneyTwiceAtOnce() async throws {
        let (taylor, alex) = try await world.finishedRide()
        try await alex.pay(20)
        let otherPhone = await world.phone(of: "Taylor")
        async let backRub: Void = taylor.cashIn(15, for: "Back rub", from: alex)
        async let dinner: Void = otherPhone.cashIn(15, for: "Dinner", from: alex)
        let successes = [(try? await backRub) != nil, (try? await dinner) != nil]
        await world.settle()
        #expect(successes.count { $0 } == 1)
        #expect([taylor, otherPhone].allSatisfy { $0.session?.balance == 5 })
    }

    @Test func comingBackFindsTheMoneyStillThere() async throws {
        let (taylor, alex) = try await world.finishedRide()
        try await taylor.requestRide()
        await world.settle()
        try await alex.take(.accept, on: alex.asks.first)
        try await alex.take(.pickUp, on: alex.phase?.ride)
        await world.settle()
        try await taylor.pay(20)
        try await alex.leave()
        await alex.scan(try await taylor.code())
        await world.advance(by: .seconds(15))
        #expect(alex.session?.balance == 20)
        #expect(alex.session?.party == taylor.session?.party)
    }

    /// Alex doesn't know that the first attempt worked, and picks another amount.
    @Test func aRideIsPaidForOnce() async throws {
        let (taylor, alex) = try await world.finishedRide()
        alex.network.failOnce(.lostReply, after: 1)
        await #expect(throws: CloudError.self) { try await alex.pay(20) }
        try await alex.pay(10)
        await world.settle()
        #expect(taylor.session?.balance == 20)
        #expect(alex.session?.party == taylor.session?.party)
    }

    @Test func onlyTheRiderCanPay() async throws {
        let (taylor, alex) = try await world.finishedRide()
        let trip = try #require(alex.session?.unpaidTrip)
        let driver = try #require(taylor.session)
        await #expect(throws: Payment.NotPayable.self) { try await driver.pay(20, for: trip) }
        #expect(driver.balance == 0)
    }

    @Test func aPaymentRechecksWhetherTheDriverIsStillInTheParty() async throws {
        let phones = try await world.party(of: "Sam", "Taylor", "Alex")
        let (taylor, alex) = (phones[1], phones[2])
        try await alex.requestRide()
        await world.settle()
        try await taylor.take(.accept, on: taylor.asks.first)
        try await taylor.take(.pickUp, on: taylor.phase?.ride)
        await world.settle()

        let rider = try #require(alex.session)
        let trip = try #require(rider.unpaidTrip)
        try await taylor.leave()
        await #expect(throws: Payment.NotPayable.self) { try await rider.pay(20, for: trip) }
        #expect(rider.party.payment(for: trip) == nil)
    }

    @Test func askingAgainAfterALostReplyIsStillOneFavor() async throws {
        let (taylor, alex) = try await world.finishedRide()
        try await alex.pay(20)
        taylor.network.failOnce(.lostReply, after: 1)
        await #expect(throws: CloudError.self) { try await taylor.cashIn(5, for: "Back rub", from: alex) }
        try await taylor.cashIn(5, for: "Back rub", from: alex)
        await world.settle()
        #expect(alex.session?.openFavors.count == 1)
        #expect(taylor.session?.balance == 15)
    }

    /// Whoever comes second finds out, instead of believing that they have a deal.
    @Test func promisingWhatIsNoLongerWanted() async throws {
        let (taylor, alex) = try await world.finishedRide()
        try await alex.pay(20)
        try await taylor.cashIn(5, for: "Back rub", from: alex)
        await world.settle()
        let favor = try #require(alex.session?.openFavors.first)

        async let promise: Void = alex.take(.promise, on: favor)
        async let withdrawal: Void = taylor.take(.withdraw, on: favor)
        let isPromised = (try? await promise) != nil
        let isWithdrawn = (try? await withdrawal) != nil
        await world.settle()

        #expect(isPromised != isWithdrawn)
        #expect(taylor.session?.balance == (isPromised ? 15 : 20))
        #expect(taylor.session?.party == alex.session?.party)
    }

    /// Nobody is asked about old rides, but they can still pay for one.
    @Test func theQuestionGoesAwayByItself() async throws {
        let (_, alex) = try await world.finishedRide()
        await world.advance(by: .seconds(3 * 60 * 60))
        #expect(alex.session?.unpaidTrip == nil)
        try await alex.pay(5)
        #expect(alex.session?.party.payments.count == 1)
    }

    @Test func eachPartyHasItsOwnMoney() async throws {
        let (taylor, alex) = try await world.finishedRide()
        try await alex.pay(20)
        try await alex.session?.rename(currency: #require(Currency(plural: "schmeckles")))
        await world.advance(by: .seconds(15))
        #expect(taylor.session?.party.currency.describe(taylor.session?.balance ?? 0) == "20 schmeckles")

        await taylor.model.startParty(named: "Band")
        #expect(taylor.session?.party.currency == .standard)
        #expect(taylor.session?.balance == 0)

        try await alex.session?.rename(currency: .standard)
        try taylor.show("Alex")
        await world.advance(by: .seconds(15))
        #expect(taylor.session?.party.currency == .standard)
        #expect(taylor.session?.balance == 20)
    }

    /// The two share a record type, but not a record.
    @Test func renamingThePartyKeepsTheCurrency() async throws {
        let (taylor, alex) = try await world.finishedRide()
        try await alex.session?.rename(currency: #require(Currency(plural: "schmeckles")))
        try await taylor.session?.rename(to: "Us")
        try await taylor.session?.rename(to: "")
        await world.advance(by: .seconds(15))
        #expect(alex.session?.party.name == nil)
        #expect(taylor.session?.party.currency.plural == "schmeckles")
    }
}
