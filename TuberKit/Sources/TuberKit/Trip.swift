import Foundation

/// A ride that ended with a pickup, kept for the record. Says who and when, but not where.
public struct Trip: Codable, Equatable, Identifiable, Sendable {
    public let id: Ride.ID
    let match: Ride.Match
    let requestedAt: Date
    public let pickedUpAt: Date

    /// `nil` unless `ride` ended that way.
    init?(_ ride: Ride) {
        guard case .pickedUp(let match) = ride.status else { return nil }
        id = ride.id
        self.match = match
        requestedAt = ride.requestedAt
        pickedUpAt = ride.changedAt
    }

    public var driver: MemberID { match.driver }
    public var rider: MemberID { match.rider }

    /// How long the driver took to get there. People forget to confirm a pickup, so their arrival says more if they announced it.
    public var pickupTime: TimeInterval {
        // The two dates can come from different phones, whose clocks may disagree.
        max(0, (match.arrivedAt ?? pickedUpAt).timeIntervalSince(match.acceptedAt))
    }
}

/// How often someone has driven, and been driven.
public struct Tally: Equatable, Identifiable, Sendable {
    public let member: Member
    public let given: Int
    public let taken: Int

    public var id: MemberID { member.id }
}

extension Party {
    /// Newest first.
    public var history: [Trip] {
        trips.values.sorted { $0.pickedUpAt > $1.pickedUpAt }
    }

    /// Everyone who is still in the party, starting with whoever drives the most.
    public var tallies: [Tally] {
        let given = trips.values.reduce(into: [:]) { $0[$1.driver, default: 0] += 1 }
        let taken = trips.values.reduce(into: [:]) { $0[$1.rider, default: 0] += 1 }
        let tallies = members.values.map { Tally(member: $0, given: given[$0.id] ?? 0, taken: taken[$0.id] ?? 0) }
        return tallies.sorted { ($1.given, $0.member.name) < ($0.given, $1.member.name) }
    }

    /// The median, because a single forgotten ride would throw off an average.
    public var typicalPickupTime: TimeInterval? {
        let times = trips.values.map(\.pickupTime).sorted()
        return times.isEmpty ? nil : (times[(times.count - 1) / 2] + times[times.count / 2]) / 2
    }
}
