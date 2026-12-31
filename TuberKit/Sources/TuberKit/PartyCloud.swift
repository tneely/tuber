import CloudKit

/// iCloud as one person's phone sees it.
public protocol PartyCloud: Sendable {
    func me() async throws(CloudError) -> MemberID
    /// Every party this person is in, whether they joined or started it.
    func zones() async throws(CloudError) -> [any PartyZone]
    /// Starts a party. Doing so again with the same ID finds the one that is already there.
    func createZone(_ id: UUID) async throws(CloudError) -> any PartyZone
    func join(_ invitation: URL) async throws(CloudError) -> any PartyZone
}

/// The storage a party shares, reduced to what CloudKit guarantees about it.
public protocol PartyZone: Sendable {
    var id: CKRecordZone.ID { get }
    /// Only the person who started a party can add people to it.
    var isOwner: Bool { get }

    /// Everything in it, both as it is stored and what that means. Making sense of a long history takes a while, so this does it in the
    /// background rather than leave it to the caller.
    func contents() async throws(CloudError) -> (records: [CKRecord], party: Party)
    /// Saves all of them or none.
    func save(_ records: [CKRecord], policy: CKModifyRecordsOperation.RecordSavePolicy) async throws(CloudError)
    func delete(recordsNamed names: [String]) async throws(CloudError)

    /// A link that lets people in for as long as the party lasts.
    func invitation() async throws(CloudError) -> URL
    /// Asks iCloud to alert this person whenever a ride, a payment or a favor changes, even if Tuber isn't running.
    func subscribe() async throws(CloudError)
    /// Leaves the party, or ends it for everyone if this person started it.
    func leave() async throws(CloudError)
}

/// Tells parties apart, both in Tuber and in its alerts.
public struct PartyID: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    init(_ zone: CKRecordZone.ID) {
        rawValue = "\(zone.ownerName)/\(zone.zoneName)"
    }
}

public enum CloudError: Error, Equatable {
    case signedOut
    case partyGone
    case badInvitation
    case conflict
    case storageFull
    /// Everything in a party counts towards the storage of whoever started it.
    case hostStorageFull
    case unavailable(retryAfter: TimeInterval?)

    var isAboutStorage: Bool { self == .storageFull || self == .hostStorageFull }
}

extension CloudError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .signedOut: "You’re not signed in to iCloud"
        case .partyGone: "The party is over"
        case .badInvitation: "That code doesn’t work"
        case .conflict: "Someone else was faster"
        case .storageFull: "Your iCloud storage is full"
        case .hostStorageFull: "This party’s iCloud storage is full"
        case .unavailable: "Can’t reach iCloud"
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .signedOut: "Tuber connects your phones through iCloud. Sign in to it in Settings and turn on iCloud Drive, then try again."
        case .partyGone: "Whoever started it has ended it. Scan a new code to join another."
        case .badInvitation: "Scan the one that Tuber shows on someone else’s phone. Each phone needs its own iCloud account."
        case .conflict: "Take another look, then try again."
        case .storageFull: "Free some up, then try again. To join someone else’s party, scan their code with the Camera app."
        case .hostStorageFull: "Whoever started the party has to free some up."
        case .unavailable: "Check your connection, then try again."
        }
    }
}

extension PartyCloud {
    /// What to tell whoever owns this phone, now that something in one of their parties has changed.
    public func latestAnnouncement(at now: Date = Date()) async throws(CloudError) -> Announcement? {
        let me = try await me()
        let parties = try await parties { zone async throws(CloudError) in try await zone.contents().party }
        return News(me: me, now: now, parties: parties).headline
    }

    /// Loads something about every party this person is in, all at once. Leaves out those that end in the meantime.
    func parties<Value: Sendable>(
        _ load: @escaping @Sendable (any PartyZone) async throws(CloudError) -> Value
    ) async throws(CloudError) -> [PartyID: Value] {
        let zones = try await zones()
        let results = await withTaskGroup { group in
            for zone in zones {
                group.addTask {
                    do throws(CloudError) {
                        return (PartyID(zone.id), Result<Value, CloudError>.success(try await load(zone)))
                    } catch {
                        return (PartyID(zone.id), .failure(error))
                    }
                }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        var parties: [PartyID: Value] = [:]
        for (id, result) in results where result.failure != .partyGone { parties[id] = try result.get() }
        return parties
    }
}

extension Result {
    fileprivate var failure: Failure? {
        if case .failure(let error) = self { error } else { nil }
    }
}
