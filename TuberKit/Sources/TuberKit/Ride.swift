import Foundation

/// One person's request for a ride, from asking until it is over.
public struct Ride: Codable, Equatable, Identifiable, Sendable {
    enum Status: Codable, Equatable, Sendable {
        case requested(declinedBy: Set<MemberID>)
        case accepted(driver: MemberID)
        case pickedUp(driver: MemberID)
        case cancelled(driver: MemberID?)
    }

    public enum Action: CaseIterable, Sendable {
        case accept
        /// Turns a request down, or backs out after accepting it.
        case decline
        /// Ends the ride. Either of the two can do it, because a driver has their hands full.
        case pickUp
        case cancel
    }

    /// The ride no longer allows the action, because someone else changed it first or it has run out.
    struct MovedOn: LocalizedError {
        var errorDescription: String? { "The ride just changed" }
        var recoverySuggestion: String? { "Take another look." }
    }

    /// A ride that nobody answers or finishes is over after this long, so a forgotten one can't share locations forever.
    static let lifetime: TimeInterval = 3 * 60 * 60

    public let id: UUID
    public let rider: MemberID
    let requestedAt: Date
    private(set) var changedAt: Date
    private(set) var status: Status

    init(rider: MemberID, at now: Date) {
        id = UUID()
        self.rider = rider
        requestedAt = now
        changedAt = now
        status = .requested(declinedBy: [])
    }

    func applying(_ action: Action, by member: MemberID, at now: Date) throws(MovedOn) -> Ride {
        var ride = self
        ride.changedAt = now
        switch (action, status) {
        case (.accept, .requested) where member != rider && isActive(at: now):
            ride.status = .accepted(driver: member)
        case (.decline, .requested(let declinedBy)) where isOpen(to: member) && isActive(at: now):
            ride.status = .requested(declinedBy: declinedBy.union([member]))
        case (.decline, .accepted(driver: member)):
            ride.status = .requested(declinedBy: [member])
        case (.pickUp, .accepted(let driver)) where member == driver || member == rider:
            ride.status = .pickedUp(driver: driver)
        case (.cancel, .requested) where member == rider:
            ride.status = .cancelled(driver: nil)
        case (.cancel, .accepted(let driver)) where member == rider:
            ride.status = .cancelled(driver: driver)
        // Already done, by an attempt whose reply got lost or by the other person, or no longer matters.
        case (.accept, .accepted(driver: member)),
             (.pickUp, .pickedUp(driver: member)),
             (.pickUp, .pickedUp) where member == rider,
             (.cancel, .cancelled) where member == rider,
             (.decline, _) where member != rider:
            return self
        default:
            throw MovedOn()
        }
        return ride
    }

    /// Whether this is a request that `member` has yet to answer.
    public func isOpen(to member: MemberID) -> Bool {
        guard case .requested(let declinedBy) = status else { return false }
        return member != rider && !declinedBy.contains(member)
    }

    func isActive(at now: Date) -> Bool {
        switch status {
        case .requested: now < requestedAt + Self.lifetime
        case .accepted: now < changedAt + Self.lifetime
        case .pickedUp, .cancelled: false
        }
    }
}
