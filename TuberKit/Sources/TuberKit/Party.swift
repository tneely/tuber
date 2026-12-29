import Foundation

/// A person's iCloud user record name, which stays the same across reinstalls and new phones.
public struct MemberID: Hashable, Codable, Sendable {
    let rawValue: String
}

public struct Member: Codable, Equatable, Identifiable, Sendable {
    public let id: MemberID
    public let name: String
}

public struct Position: Codable, Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double
    public let date: Date
    /// iOS stops reporting positions while a phone isn't moving, so the last one stays good however old it gets.
    public var isStationary = false

    public init(latitude: Double, longitude: Double, date: Date) {
        self.latitude = latitude
        self.longitude = longitude
        self.date = date
    }
}

/// Where a member is, for one ride only, so a position from yesterday can't pass for today's.
struct SharedPosition: Codable, Equatable {
    let member: MemberID
    let ride: Ride.ID
    let position: Position
}

/// Everything the members of a party share, as of one moment.
public struct Party: Equatable, Sendable {
    var members: [MemberID: Member] = [:]
    var rides: [MemberID: Ride] = [:]
    var positions: [MemberID: SharedPosition] = [:]

    public func name(of member: MemberID) -> String {
        members[member]?.name ?? "Someone"
    }

    public func position(of member: MemberID, during ride: Ride) -> Position? {
        guard let shared = positions[member], shared.ride == ride.id else { return nil }
        return shared.position
    }

    func phase(for me: MemberID, at now: Date) -> Phase {
        let active = rides.values.filter { $0.isActive(at: now) }.sorted { $0.requestedAt < $1.requestedAt }
        if let ride = active.first(where: { $0.status == .accepted(driver: me) }) {
            return .driving(ride)
        }
        let requests = active.filter { $0.isOpen(to: me) }
        guard let ride = active.first(where: { $0.rider == me }) else { return .free(requests: requests) }
        guard case .accepted(let driver) = ride.status else { return .waiting(ride, requests: requests) }
        return .riding(ride, driver: driver)
    }
}

/// What one member is in the middle of. `requests` are the ones they could accept, oldest first.
public enum Phase: Equatable, Sendable {
    case free(requests: [Ride])
    case waiting(Ride, requests: [Ride])
    case riding(Ride, driver: MemberID)
    case driving(Ride)

    /// The ride this member is part of.
    public var ride: Ride? {
        switch self {
        case .free: nil
        case .waiting(let ride, _), .riding(let ride, _), .driving(let ride): ride
        }
    }

    public var requests: [Ride] {
        switch self {
        case .free(let requests), .waiting(_, let requests): requests
        case .riding, .driving: []
        }
    }
}
