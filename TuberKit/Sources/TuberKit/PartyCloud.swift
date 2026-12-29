import CloudKit

/// iCloud as one person's phone sees it.
public protocol PartyCloud: Sendable {
    func me() async throws(CloudError) -> MemberID
    /// The party this person is in: one they joined, or failing that, one they started.
    func currentZone() async throws(CloudError) -> (any PartyZone)?
    func createZone() async throws(CloudError) -> any PartyZone
    func join(_ invitation: URL) async throws(CloudError) -> any PartyZone
}

/// The storage a party shares, reduced to what CloudKit guarantees about it.
public protocol PartyZone: Sendable {
    var id: CKRecordZone.ID { get }
    /// Only the person who started a party can add people to it.
    var isOwner: Bool { get }

    func records() async throws(CloudError) -> [CKRecord]
    /// Saves all of them or none.
    func save(_ records: [CKRecord], policy: CKModifyRecordsOperation.RecordSavePolicy) async throws(CloudError)
    func delete(recordsNamed names: [String]) async throws(CloudError)

    /// A link that lets people in for as long as the party lasts.
    func invitation() async throws(CloudError) -> URL
    /// Asks iCloud to alert this person whenever a ride changes, even if Tuber isn't running.
    func subscribe() async throws(CloudError)
    /// Leaves the party, or ends it for everyone if this person started it.
    func leave() async throws(CloudError)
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
    /// What to tell whoever owns this phone, now that something about a ride has changed.
    public func latestAnnouncement(at now: Date = Date()) async throws(CloudError) -> Announcement? {
        guard let zone = try await currentZone() else { return nil }
        return Party(try await zone.records()).news(for: try await me(), at: now)
    }
}
