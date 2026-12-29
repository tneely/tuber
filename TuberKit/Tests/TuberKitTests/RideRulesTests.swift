import Foundation
import Testing
@testable import TuberKit

private let rider = MemberID(rawValue: "rider")
private let driver = MemberID(rawValue: "driver")
private let other = MemberID(rawValue: "other")
private let noon = Date(timeIntervalSinceReferenceDate: 0)

private func ride(after steps: [(Ride.Action, MemberID)] = []) throws -> Ride {
    try steps.reduce(Ride(rider: rider, at: noon)) { try $0.applying($1.0, by: $1.1, at: noon) }
}

struct RideRulesTests {
    struct Step: Hashable {
        let action: Ride.Action
        let member: MemberID
    }

    /// Every step each kind of ride allows, and where it leads. Anything not listed must be refused.
    @Test func onlyTheseStepsAreAllowed() throws {
        let asks = try ride()
        let accepted = try ride(after: [(.accept, driver)])
        let pickedUp = try ride(after: [(.accept, driver), (.pickUp, driver)])
        let cancelled = try ride(after: [(.cancel, rider)])
        let allowed: [(Ride, [Step: Ride.Status])] = [
            (asks, [
                Step(action: .accept, member: driver): .accepted(driver: driver),
                Step(action: .accept, member: other): .accepted(driver: other),
                Step(action: .decline, member: driver): .requested(declinedBy: [driver]),
                Step(action: .decline, member: other): .requested(declinedBy: [other]),
                Step(action: .cancel, member: rider): .cancelled(driver: nil),
            ]),
            (accepted, [
                Step(action: .accept, member: driver): accepted.status,
                Step(action: .decline, member: driver): .requested(declinedBy: [driver]),
                Step(action: .decline, member: other): accepted.status,
                Step(action: .pickUp, member: driver): .pickedUp(driver: driver),
                Step(action: .pickUp, member: rider): .pickedUp(driver: driver),
                Step(action: .cancel, member: rider): .cancelled(driver: driver),
            ]),
            (pickedUp, [
                Step(action: .decline, member: driver): pickedUp.status,
                Step(action: .decline, member: other): pickedUp.status,
                Step(action: .pickUp, member: driver): pickedUp.status,
                Step(action: .pickUp, member: rider): pickedUp.status,
            ]),
            (cancelled, [
                Step(action: .decline, member: driver): cancelled.status,
                Step(action: .decline, member: other): cancelled.status,
                Step(action: .cancel, member: rider): cancelled.status,
            ]),
        ]
        for (ride, steps) in allowed {
            for action in Ride.Action.allCases {
                for member in [rider, driver, other] {
                    let result = try? ride.applying(action, by: member, at: noon + 60)
                    #expect(result?.status == steps[Step(action: action, member: member)], "\(ride.status) \(action) \(member)")
                    // A step that leads nowhere isn't news.
                    if let result, result.status == ride.status { #expect(result == ride) }
                }
            }
        }
    }

    @Test func decliningAddsUp() throws {
        let ride = try ride(after: [(.decline, driver), (.decline, other)])
        #expect(ride.status == .requested(declinedBy: [driver, other]))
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

    @Test func everyoneHearsWhatConcernsThem() throws {
        var party = Party()
        for (id, name) in [(rider, "Alex"), (driver, "Taylor"), (other, "Sam")] {
            party.members[id] = Member(id: id, name: name)
        }
        func news(after steps: [(Ride.Action, MemberID)]) throws -> [String] {
            party.rides[rider] = try ride(after: steps)
            return [rider, driver, other].map { member in
                guard let news = party.news(for: member, at: noon) else { return "" }
                return "\(news.title). \(news.body)" + (news.isUrgent ? " !" : "")
            }
        }
        let nothing = "There’s nothing you need to do."
        #expect(try news(after: []) == [
            "Alex needs a ride. \(nothing)",
            "Alex needs a ride. Open Tuber to answer. !",
            "Alex needs a ride. Open Tuber to answer. !",
        ])
        #expect(try news(after: [(.decline, driver)]) == [
            "Taylor can’t make it. Open Tuber to see who’s left. !",
            "Alex still needs a ride. \(nothing)",
            "Alex still needs a ride. Open Tuber to answer. !",
        ])
        #expect(try news(after: [(.decline, driver), (.decline, other)]) == [
            "Sam and Taylor can’t make it. You’ll have to find another way this time. !",
            "Alex still needs a ride. \(nothing)",
            "Alex still needs a ride. \(nothing)",
        ])
        #expect(try news(after: [(.accept, driver)]) == [
            "Taylor is on the way. Open Tuber to follow along on the map. !",
            "You’re picking up Alex. Open Tuber to see where.",
            "Taylor is picking up Alex. You’re off the hook.",
        ])
        #expect(try news(after: [(.accept, driver), (.pickUp, driver)])
            == Array(repeating: "Taylor picked up Alex. The ride is over.", count: 3))
        #expect(try news(after: [(.accept, driver), (.cancel, rider)]) == [
            "Alex no longer needs a ride. \(nothing)",
            "Alex cancelled. You don’t need to pick them up. !",
            "Alex no longer needs a ride. \(nothing)",
        ])
        #expect(try news(after: [(.cancel, rider)]) == Array(repeating: "Alex no longer needs a ride. \(nothing)", count: 3))
    }

    /// Nobody can answer in the middle of a ride, so there is no point in calling them. But a ride that they forgot to finish must not
    /// keep everyone from hearing about the next one.
    @Test(arguments: [(minutes: 5.0, isUrgent: false), (minutes: 45, isUrgent: true)])
    func someoneAsksDuringARide(minutes: TimeInterval, isUrgent: Bool) throws {
        let now = noon + minutes * 60
        var party = Party()
        party.rides[rider] = try ride(after: [(.accept, driver)])
        party.rides[other] = Ride(rider: other, at: now)
        for member in [rider, driver] {
            let news = try #require(party.news(for: member, at: now))
            #expect(news.body == "Finish your ride first, then you can answer.")
            #expect(news.isUrgent == isUrgent)
        }
    }
}
