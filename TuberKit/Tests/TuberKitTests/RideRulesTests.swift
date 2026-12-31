import Foundation
import Testing
@testable import TuberKit

private let rider = MemberID(rawValue: "rider")
private let driver = MemberID(rawValue: "driver")
private let other = MemberID(rawValue: "other")
private let noon = Date(timeIntervalSinceReferenceDate: 0)

private func ride(_ kind: Ride.Kind = .request, after steps: [(Ride.Action, MemberID)] = []) throws -> Ride {
    let asker = kind == .request ? rider : driver
    return try steps.reduce(Ride(kind, by: asker, at: noon)) { try $0.applying($1.0, by: $1.1, at: noon) }
}

struct RideRulesTests {
    struct Step: Hashable {
        let action: Ride.Action
        let member: MemberID
    }

    /// Every step each kind of ride allows, and where it leads. Anything not listed must be refused.
    @Test(arguments: [Ride.Kind.request, .offer])
    func onlyTheseStepsAreAllowed(kind: Ride.Kind) throws {
        let (asker, taker) = kind == .request ? (rider, driver) : (driver, rider)
        func match(by taker: MemberID, at date: Date) -> Ride.Match {
            Ride.Match(driver: kind == .request ? taker : asker, rider: kind == .request ? asker : taker, acceptedAt: date)
        }
        let later = noon + 60
        let agreed = match(by: taker, at: noon)
        var agreedAndHere = agreed
        agreedAndHere.arrivedAt = later
        let asks = try ride(kind)
        let accepted = try ride(kind, after: [(.accept, taker)])
        let arrived = try ride(kind, after: [(.accept, taker), (.arrive, driver)])
        let pickedUp = try ride(kind, after: [(.accept, taker), (.pickUp, driver)])
        let cancelled = try ride(kind, after: [(.cancel, asker)])
        let arrivedMatch = try #require(arrived.match)
        func waysOut(of ride: Ride, for match: Ride.Match) -> [Step: Ride.Status] {
            [
                Step(action: .accept, member: taker): ride.status,
                Step(action: .decline, member: taker): .open(declinedBy: [taker]),
                Step(action: .decline, member: other): ride.status,
                Step(action: .pickUp, member: driver): .pickedUp(match),
                Step(action: .pickUp, member: rider): .pickedUp(match),
                Step(action: .cancel, member: asker): .cancelled(match),
            ]
        }
        let allowed: [(Ride, [Step: Ride.Status])] = [
            (asks, [
                Step(action: .accept, member: taker): .accepted(match(by: taker, at: later)),
                Step(action: .accept, member: other): .accepted(match(by: other, at: later)),
                Step(action: .decline, member: taker): .open(declinedBy: [taker]),
                Step(action: .decline, member: other): .open(declinedBy: [other]),
                Step(action: .cancel, member: asker): .cancelled(nil),
            ]),
            (accepted, waysOut(of: accepted, for: agreed).merging([
                Step(action: .arrive, member: driver): .accepted(agreedAndHere),
            ]) { $1 }),
            (arrived, waysOut(of: arrived, for: arrivedMatch).merging([
                Step(action: .arrive, member: driver): arrived.status,
            ]) { $1 }),
            (pickedUp, [
                Step(action: .decline, member: taker): pickedUp.status,
                Step(action: .decline, member: other): pickedUp.status,
                Step(action: .arrive, member: driver): pickedUp.status,
                Step(action: .pickUp, member: driver): pickedUp.status,
                Step(action: .pickUp, member: rider): pickedUp.status,
            ]),
            (cancelled, [
                Step(action: .decline, member: taker): cancelled.status,
                Step(action: .decline, member: other): cancelled.status,
                Step(action: .cancel, member: asker): cancelled.status,
            ]),
        ]
        for (ride, steps) in allowed {
            for action in Ride.Action.allCases {
                for member in [rider, driver, other] {
                    let result = try? ride.applying(action, by: member, at: later)
                    #expect(result?.status == steps[Step(action: action, member: member)], "\(ride.status) \(action) \(member)")
                    // A step that leads nowhere isn't news.
                    if let result, result.status == ride.status { #expect(result == ride) }
                }
            }
        }
    }

    @Test func notesAreTidiedUp() {
        #expect(Ride(.request, by: rider, note: "  Back door\n", at: noon).note == "Back door")
        #expect(Ride(.request, by: rider, note: " \n ", at: noon).note == nil)
        #expect(Ride(.offer, by: driver, note: String(repeating: "🥔", count: 999), at: noon).note?.count == Ride.longestNote)
    }

    /// By then, the driver has long since left.
    @Test func anOfferStandsForHalfAnHour() throws {
        let offer = try ride(.offer)
        #expect(offer.isActive(at: noon + 30 * 60 - 1))
        #expect(throws: Ride.MovedOn.self) { try offer.applying(.accept, by: rider, at: noon + 30 * 60) }
        let taken = try offer.applying(.accept, by: rider, at: noon + 30 * 60 - 1)
        #expect(taken.isActive(at: noon + 60 * 60))
    }

    @Test func decliningAddsUp() throws {
        let ride = try ride(after: [(.decline, driver), (.decline, other)])
        #expect(ride.status == .open(declinedBy: [driver, other]))
        #expect(try ride.applying(.decline, by: driver, at: noon + 60) == ride)
    }

    @Test func aForgottenRideEndsByItself() throws {
        let ride = try ride().applying(.decline, by: other, at: noon + 60)
        #expect(ride.isActive(at: noon + Ride.lifetime - 1))
        #expect(!ride.isActive(at: noon + Ride.lifetime))
    }

    @Test func aLateAnswerGetsAsMuchTimeAsAnyOther() throws {
        let answered = noon + Ride.lifetime - 1
        let ride = try ride().applying(.decline, by: other, at: answered).applying(.accept, by: driver, at: answered)
        #expect(ride.isActive(at: answered + Ride.lifetime - 1))
        #expect(!ride.isActive(at: answered + Ride.lifetime))
    }

    @Test func nobodyCanAnswerARequestThatHasRunOut() throws {
        let ride = try ride()
        #expect(throws: Ride.MovedOn.self) { try ride.applying(.accept, by: driver, at: noon + Ride.lifetime) }
        #expect(try ride.applying(.decline, by: driver, at: noon + Ride.lifetime) == ride)
    }

    private func party(_ rides: Ride...) -> Party {
        var party = Party()
        for (id, name) in [(rider, "Alex"), (driver, "Taylor"), (other, "Sam")] { party.members[id] = Member(id: id, name: name) }
        for ride in rides { party.rides[ride.asker] = ride }
        return party
    }

    private func news(for member: MemberID, in parties: Party..., at now: Date = noon) -> Announcement? {
        let ids = parties.indices.map { PartyID(rawValue: "\($0)") }
        return News(me: member, now: now, parties: Dictionary(uniqueKeysWithValues: zip(ids, parties))).headline
    }

    /// What Alex, Taylor and Sam each hear.
    private func news(about ride: Ride) -> [String] {
        [rider, driver, other].map { member in
            guard let news = news(for: member, in: party(ride)) else { return "" }
            let marks = [Announcement.Urgency.low: "", .medium: " ?", .high: " !"]
            return "\(news.title). \(news.body)\(marks[news.urgency]!)"
        }
    }

    private let nothing = "There’s nothing you need to do."

    @Test func everyoneHearsWhatConcernsThem() throws {
        #expect(try news(about: ride()) == [
            "Alex needs a ride. \(nothing)",
            "Alex needs a ride. Open Tuber to answer. !",
            "Alex needs a ride. Open Tuber to answer. !",
        ])
        #expect(try news(about: ride(after: [(.decline, driver)])) == [
            "Taylor can’t make it. Open Tuber to see who’s left. !",
            "Alex still needs a ride. \(nothing)",
            "Alex still needs a ride. Open Tuber to answer. !",
        ])
        #expect(try news(about: ride(after: [(.decline, driver), (.decline, other)])) == [
            "Sam and Taylor can’t make it. You’ll have to find another way this time. !",
            "Alex still needs a ride. \(nothing)",
            "Alex still needs a ride. \(nothing)",
        ])
        #expect(try news(about: ride(after: [(.accept, driver)])) == [
            "Taylor is on the way. Open Tuber to follow along on the map. !",
            "You’re picking up Alex. Open Tuber to see where.",
            "Taylor is picking up Alex. You’re off the hook.",
        ])
        #expect(try news(about: ride(after: [(.accept, driver), (.arrive, driver)])) == [
            "Taylor is here. Your ride is waiting for you. !",
            "You’re picking up Alex. Open Tuber to see where.",
            "Taylor is picking up Alex. You’re off the hook.",
        ])
        #expect(try news(about: ride(after: [(.accept, driver), (.pickUp, driver)]))
            == Array(repeating: "Taylor picked up Alex. The ride is over.", count: 3))
        #expect(try news(about: ride(after: [(.accept, driver), (.cancel, rider)])) == [
            "Alex no longer needs a ride. \(nothing)",
            "Alex cancelled. You don’t need to pick them up. !",
            "Alex no longer needs a ride. \(nothing)",
        ])
        #expect(try news(about: ride(after: [(.cancel, rider)]))
            == Array(repeating: "Alex no longer needs a ride. \(nothing)", count: 3))
    }

    @Test func everyoneHearsAboutAnOffer() throws {
        #expect(try news(about: ride(.offer)) == [
            "Taylor is offering a ride. Open Tuber to answer. ?",
            "Taylor is offering a ride. \(nothing)",
            "Taylor is offering a ride. Open Tuber to answer. ?",
        ])
        #expect(try news(about: ride(.offer, after: [(.decline, other)])) == [
            "Taylor is offering a ride. Open Tuber to answer.",
            "No thanks from Sam. Open Tuber to see who’s left. !",
            "Taylor is offering a ride. \(nothing)",
        ])
        #expect(try news(about: ride(.offer, after: [(.decline, other), (.decline, rider)]))[1]
            == "No thanks from Alex and Sam. Nobody needs a ride this time. !")
        #expect(try news(about: ride(.offer, after: [(.accept, rider)])) == [
            "Taylor is on the way. Open Tuber to follow along on the map. !",
            "Alex wants a ride. Open Tuber to see where. !",
            "Taylor is picking up Alex. \(nothing)",
        ])
        #expect(try news(about: ride(.offer, after: [(.accept, rider), (.arrive, driver)]))[0]
            == "Taylor is here. Your ride is waiting for you. !")
        #expect(try news(about: ride(.offer, after: [(.accept, rider), (.cancel, driver)])) == [
            "Taylor can’t make it. You’ll have to find another way this time. !",
            "Taylor is no longer offering a ride. \(nothing)",
            "Taylor is no longer offering a ride. \(nothing)",
        ])
    }

    /// Alex backs out once the offer has run out, so Taylor has nobody left to wait for.
    @Test func backingOutLate() throws {
        let late = noon + Ride.Kind.offer.lifetime
        let offer = try ride(.offer, after: [(.accept, rider)]).applying(.decline, by: rider, at: late)
        #expect(news(for: driver, in: party(offer), at: late)?.body == "Nobody needs a ride this time.")
    }

    @Test func aNoteMakesItToTheLockScreen() {
        let ride = Ride(.request, by: rider, note: "Back door", at: noon)
        #expect(news(for: driver, in: party(ride))?.body == "“Back door”")
    }

    /// Nobody can answer in the middle of a ride, so there is no point in calling them. But a ride that they forgot to finish must not
    /// keep everyone from hearing about the next one.
    @Test(arguments: [(minutes: 5.0, urgency: Announcement.Urgency.low), (minutes: 45, urgency: .high)], [false, true])
    func someoneAsksDuringARide(ride: (minutes: TimeInterval, urgency: Announcement.Urgency), inAnotherParty: Bool) throws {
        let now = noon + ride.minutes * 60
        let current = try TuberKitTests.ride(after: [(.accept, driver)])
        let request = Ride(.request, by: other, at: now)
        for member in [rider, driver] {
            let news = inAnotherParty
                ? news(for: member, in: party(current), party(request), at: now) : news(for: member, in: party(current, request), at: now)
            #expect(news?.title == "Sam needs a ride")
            #expect(news?.body == "Finish your ride first, then you can answer.")
            #expect(news?.urgency == ride.urgency)
        }
    }

    @Test func newsSaysWhichPartyItIsAboutIfThatIsNotObvious() throws {
        var family = party(Ride(.request, by: rider, at: noon))
        family.name = "Family"
        #expect(news(for: driver, in: family)?.partyTitle == nil)
        // Something less important has happened elsewhere since.
        let band = party(try Ride(.request, by: other, at: noon).applying(.cancel, by: other, at: noon + 300))
        let news = try #require(news(for: driver, in: band, family, at: noon + 300))
        #expect(news.title == "Alex needs a ride")
        #expect(news.partyTitle == "Family")
        #expect(news.party == PartyID(rawValue: "1"))
    }
}

struct StatsTests {
    private func party(_ rides: [Ride]) throws -> Party {
        var party = Party()
        for (id, name) in [(rider, "Alex"), (driver, "Taylor")] { party.members[id] = Member(id: id, name: name) }
        party.trips = Dictionary(uniqueKeysWithValues: rides.compactMap(Trip.init).map { ($0.id, $0) })
        return party
    }

    private func finishedRide(
        _ kind: Ride.Kind = .request, minutes: Double, with taker: MemberID, confirmedLate: Bool = false
    ) throws -> Ride {
        let asker = kind == .request ? rider : driver
        let accepted = try Ride(kind, by: asker, at: noon).applying(.accept, by: taker, at: noon + 60)
        let end = noon + 60 + minutes * 60
        guard confirmedLate else { return try accepted.applying(.pickUp, by: rider, at: end) }
        let driver = try #require(accepted.match).driver
        return try accepted.applying(.arrive, by: driver, at: end).applying(.pickUp, by: rider, at: end + 3600)
    }

    @Test func onlyAPickupMakesATrip() throws {
        #expect(Trip(try ride(after: [(.accept, driver)])) == nil)
        #expect(Trip(try ride(after: [(.accept, driver), (.cancel, rider)])) == nil)
        #expect(Trip(try ride(after: [(.accept, driver), (.pickUp, rider)]))?.driver == driver)
    }

    @Test func whoGaveAndTookRides() throws {
        // Sam has left since, and only counts towards the others.
        let party = try party([
            finishedRide(minutes: 5, with: driver), finishedRide(.offer, minutes: 5, with: rider), finishedRide(minutes: 5, with: other),
        ])
        #expect(party.tallies.map(\.member.name) == ["Taylor", "Alex"])
        #expect(party.tallies.map(\.given) == [2, 0])
        #expect(party.tallies.map(\.taken) == [0, 3])
    }

    @Test func howLongPickupsTake() throws {
        #expect(try party([]).typicalPickupTime == nil)
        let short = try finishedRide(minutes: 4, with: driver)
        let medium = try finishedRide(minutes: 8, with: driver, confirmedLate: true)
        let forgotten = try finishedRide(minutes: 170, with: driver)
        #expect(try party([short, medium]).typicalPickupTime == 6 * 60)
        #expect(try party([short, medium, forgotten]).typicalPickupTime == 8 * 60)
    }
}
