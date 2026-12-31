import Foundation

extension String {
    /// What someone typed, without the space around it and cut to `length`, or `nil` if they typed nothing.
    public func trimmed(to length: Int = .max) -> String? {
        let text = trimmingCharacters(in: .whitespacesAndNewlines).prefix(length)
        return text.isEmpty ? nil : String(text)
    }
}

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

/// What the members decided to call their party.
struct PartyName: Codable, Equatable {
    let text: String
}

/// Everything the members of a party share, as of one moment.
public struct Party: Equatable, Sendable {
    /// `nil` until someone thinks of one.
    public internal(set) var name: String?
    var members: [MemberID: Member] = [:]
    var rides: [MemberID: Ride] = [:]
    var positions: [MemberID: SharedPosition] = [:]
    public internal(set) var trips: [Trip.ID: Trip] = [:]
    var payments: [Trip.ID: Payment] = [:]
    var favors: [Favor.ID: Favor] = [:]
    public internal(set) var currency = Currency.standard

    public func name(of member: MemberID) -> String {
        members[member]?.name ?? "Someone"
    }

    /// What someone wants to know from the others.
    public func question(_ ride: Ride) -> String {
        let asker = name(of: ride.asker)
        return ride.kind == .request ? "\(asker) needs a ride" : "\(asker) is offering a ride"
    }

    /// Everyone but `me`, in alphabetical order.
    func others(than me: MemberID) -> [Member] {
        members.values.filter { $0.id != me }.sorted { $0.name < $1.name }
    }

    /// What to call the party on the phone of `me`. Without a name, it goes by who else is in it.
    func title(for me: MemberID) -> String {
        if let name { return name }
        let others = others(than: me).map(\.name)
        return others.isEmpty ? "New party" : others.formatted(.list(type: .and))
    }

    public func position(of member: MemberID, during ride: Ride) -> Position? {
        guard let shared = positions[member], shared.ride == ride.id else { return nil }
        return shared.position
    }

    func phase(for me: MemberID, at now: Date) -> Phase {
        let active = rides.values.filter { $0.isActive(at: now) }.sorted { $0.requestedAt < $1.requestedAt }
        let underway = active.compactMap { ride in ride.match.map { (ride: ride, match: $0) } }
        if let (ride, match) = underway.first(where: { $0.match.driver == me }) { return .driving(ride, rider: match.rider) }
        if let (ride, match) = underway.first(where: { $0.match.rider == me }) { return .riding(ride, driver: match.driver) }
        let asks = active.filter { $0.isOpen(to: me) }
        guard let own = active.first(where: { $0.asker == me }) else { return .free(asks: asks) }
        return .waiting(own, asks: asks)
    }
}

/// What one member is in the middle of. `asks` are the requests and offers they have yet to answer, oldest first.
public enum Phase: Equatable, Sendable {
    case free(asks: [Ride])
    case waiting(Ride, asks: [Ride])
    case riding(Ride, driver: MemberID)
    case driving(Ride, rider: MemberID)

    /// The ride this member is part of.
    public var ride: Ride? {
        switch self {
        case .free: nil
        case .waiting(let ride, _), .riding(let ride, _), .driving(let ride, _): ride
        }
    }

    public var asks: [Ride] {
        switch self {
        case .free(let asks), .waiting(_, let asks): asks
        case .riding, .driving: []
        }
    }

    /// How firmly this member is spoken for, or `nil` if nobody is counting on them. The lowest comes first: whoever drives has to keep at
    /// it, and otherwise the older ride counts.
    var commitment: (rank: Int, since: Date)? {
        switch self {
        case .free, .waiting: nil
        case .driving(let ride, _): (0, ride.requestedAt)
        case .riding(let ride, _): (1, ride.requestedAt)
        }
    }
}
