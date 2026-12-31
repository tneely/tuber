import Foundation

/// Two people finding each other for a ride, from one of them asking until it is over.
public struct Ride: Codable, Equatable, Identifiable, Sendable {
    /// What whoever started it wants to know.
    public enum Kind: String, Codable, Sendable {
        /// Can anyone pick me up?
        case request
        /// Does anyone want to be picked up?
        case offer

        /// How long the question stands. Whoever offers a ride is about to leave.
        var lifetime: TimeInterval {
            switch self {
            case .request: Ride.lifetime
            case .offer: 30 * 60
            }
        }
    }

    /// Who drives whom, once someone has said yes.
    struct Match: Codable, Equatable, Sendable {
        let driver: MemberID
        let rider: MemberID
        let acceptedAt: Date
        /// When the driver said that they were there.
        var arrivedAt: Date?

        func includes(_ member: MemberID) -> Bool { member == driver || member == rider }
    }

    enum Status: Codable, Equatable, Sendable {
        case open(declinedBy: Set<MemberID>)
        case accepted(Match)
        case pickedUp(Match)
        case cancelled(Match?)
    }

    public enum Action: CaseIterable, Sendable {
        case accept
        /// Turns down whoever asked, or backs out after accepting.
        case decline
        /// Tells the rider to come outside.
        case arrive
        /// Ends the ride. Either of the two can do it, because a driver has their hands full.
        case pickUp
        /// Takes back what this member asked, even if someone has said yes.
        case cancel
    }

    /// The ride no longer allows the action, because someone else changed it first or it has run out.
    struct MovedOn: LocalizedError {
        var errorDescription: String? { "The ride just changed" }
        var recoverySuggestion: String? { "Take another look." }
    }

    /// A ride that nobody answers or finishes is over after this long, so a forgotten one can't share locations forever.
    static let lifetime: TimeInterval = 3 * 60 * 60
    static let longestNote = 200

    public let id: UUID
    public let kind: Kind
    public let asker: MemberID
    /// Whatever else the others should know.
    public let note: String?
    let requestedAt: Date
    private(set) var changedAt: Date
    private(set) var status: Status

    init(_ kind: Kind, by asker: MemberID, note: String = "", at now: Date) {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.longestNote)
        id = UUID()
        self.kind = kind
        self.asker = asker
        self.note = note.isEmpty ? nil : String(note)
        requestedAt = now
        changedAt = now
        status = .open(declinedBy: [])
    }

    /// The two people in it, while it is underway.
    var match: Match? {
        if case .accepted(let match) = status { match } else { nil }
    }

    /// Whether the driver is there and waiting for the rider.
    public var hasArrived: Bool { match?.arrivedAt != nil }

    func applying(_ action: Action, by member: MemberID, at now: Date) throws(MovedOn) -> Ride {
        var ride = self
        ride.changedAt = now
        switch (action, status) {
        case (.accept, .open) where member != asker && isActive(at: now):
            let (driver, rider) = kind == .request ? (member, asker) : (asker, member)
            ride.status = .accepted(Match(driver: driver, rider: rider, acceptedAt: now))
        case (.decline, .open(let declinedBy)) where isOpen(to: member) && isActive(at: now):
            ride.status = .open(declinedBy: declinedBy.union([member]))
        case (.decline, .accepted(let match)) where member != asker && match.includes(member):
            ride.status = .open(declinedBy: [member])
        case (.arrive, .accepted(var match)) where member == match.driver && match.arrivedAt == nil:
            match.arrivedAt = now
            ride.status = .accepted(match)
        case (.pickUp, .accepted(let match)) where match.includes(member):
            ride.status = .pickedUp(match)
        case (.cancel, .open) where member == asker:
            ride.status = .cancelled(nil)
        case (.cancel, .accepted(let match)) where member == asker:
            ride.status = .cancelled(match)
        // Already done, by an attempt whose reply got lost or by the other person, or no longer matters.
        case (.accept, .accepted(let match)) where member != asker && match.includes(member),
             (.arrive, .accepted(let match)) where member == match.driver,
             (.arrive, .pickedUp(let match)) where member == match.driver,
             (.pickUp, .pickedUp(let match)) where match.includes(member):
            return self
        case (.cancel, .cancelled) where member == asker, (.decline, _) where member != asker:
            return self
        default:
            throw MovedOn()
        }
        return ride
    }

    /// Whether `member` has yet to answer.
    public func isOpen(to member: MemberID) -> Bool {
        guard case .open(let declinedBy) = status else { return false }
        return member != asker && !declinedBy.contains(member)
    }

    func isActive(at now: Date) -> Bool {
        switch status {
        case .open: now < requestedAt + kind.lifetime
        case .accepted: now < changedAt + Self.lifetime
        case .pickedUp, .cancelled: false
        }
    }
}
