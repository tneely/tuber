import CloudKit
import Synchronization
import os

public struct CloudKitCloud: PartyCloud {
    private static let zonePrefix = "Party"
    private let container: CKContainer

    /// Uses the container named in Info.plist, which the app and its notification service extension share.
    public init() {
        let id = Bundle.main.object(forInfoDictionaryKey: "CloudKitContainer") as! String
        container = CKContainer(identifier: id)
    }

    public func me() async throws(CloudError) -> MemberID {
        try await container.request { MemberID(rawValue: try await $0.userRecordID().recordName) }
    }

    public func zones() async throws(CloudError) -> [any PartyZone] {
        var zones: [any PartyZone] = []
        for database in [container.sharedCloudDatabase, container.privateCloudDatabase] {
            let ids = try await database.request { try await $0.allRecordZones() }.map(\.zoneID)
            zones += ids.filter { $0.zoneName.hasPrefix(Self.zonePrefix) }.map { CloudKitZone(database: database, id: $0) }
        }
        return zones
    }

    public func createZone(_ id: UUID) async throws(CloudError) -> any PartyZone {
        let database = container.privateCloudDatabase
        let saved = try await database.request { try await $0.save(CKRecordZone(zoneName: "\(Self.zonePrefix)-\(id.uuidString)")) }
        return CloudKitZone(database: database, id: saved.zoneID)
    }

    public func join(_ invitation: URL) async throws(CloudError) -> any PartyZone {
        let zoneID = try await container.request { container in
            do {
                let metadata = try await container.shareMetadata(for: invitation)
                guard metadata.participantRole != .owner else { throw CloudError.badInvitation }
                if metadata.participantStatus != .accepted {
                    _ = try await container.accept(metadata)
                }
                return metadata.share.recordID.zoneID
            } catch let error as CKError where error.isAboutInvitation {
                throw CloudError.badInvitation
            }
        }
        let database = container.sharedCloudDatabase
        // Accepting can be done before the zone is there: see `CKAcceptSharesOperation`.
        for _ in 0..<10 {
            do throws(CloudError) {
                _ = try await database.request { try await $0.recordZone(for: zoneID) }
                break
            } catch .partyGone {
                try? await Task.sleep(for: .seconds(1))
            }
        }
        return CloudKitZone(database: database, id: zoneID)
    }
}

struct CloudKitZone: PartyZone {
    /// What was in the zone at some point. The token stands for that point, so the two belong together.
    private struct Snapshot {
        var records: [CKRecord.ID: CKRecord] = [:]
        var token: CKServerChangeToken?
    }

    private final class Cache: Sendable {
        let latest = Mutex(Snapshot())
    }

    let database: CKDatabase
    let id: CKRecordZone.ID
    private let cache = Cache()

    init(database: CKDatabase, id: CKRecordZone.ID) {
        self.database = database
        self.id = id
    }

    var isOwner: Bool { database.databaseScope == .private }

    @concurrent func contents() async throws(CloudError) -> (records: [CKRecord], party: Party) {
        let records = try await records()
        return (records, Party(records))
    }

    /// Only loads what has changed since the last time, because a party's history keeps growing.
    private func records() async throws(CloudError) -> [CKRecord] {
        try await database.request { database in
            var snapshot = cache.latest.withLock { $0 }
            do {
                try await update(&snapshot, from: database)
            } catch CKError.changeTokenExpired {
                snapshot = Snapshot()
                try await update(&snapshot, from: database)
            }
            cache.latest.withLock { [snapshot] in $0 = snapshot }
            return Array(snapshot.records.values)
        }
    }

    private func update(_ snapshot: inout Snapshot, from database: CKDatabase) async throws {
        var isIncomplete = true
        while isIncomplete {
            let page = try await database.recordZoneChanges(inZoneWith: id, since: snapshot.token)
            for (id, result) in page.modificationResultsByID {
                snapshot.records[id] = try result.get().record
            }
            for deletion in page.deletions {
                snapshot.records[deletion.recordID] = nil
            }
            snapshot.token = page.changeToken
            isIncomplete = page.moreComing
        }
    }

    func save(_ records: [CKRecord], policy: CKModifyRecordsOperation.RecordSavePolicy) async throws(CloudError) {
        try await database.request { database in
            try await database.modifyRecords(saving: records, deleting: [], savePolicy: policy).saveResults.check()
        }
    }

    func delete(recordsNamed names: [String]) async throws(CloudError) {
        let ids = names.map { CKRecord.ID(recordName: $0, zoneID: id) }
        try await database.request { database in
            let results = try await database.modifyRecords(saving: [], deleting: ids, atomically: false).deleteResults
            for result in results.values {
                do {
                    try result.get()
                } catch CKError.unknownItem {
                    // Already gone, which is all anyone wanted.
                }
            }
        }
    }

    func invitation() async throws(CloudError) -> URL {
        if let url = try await currentShare()?.url { return url }
        let share = CKShare(recordZoneID: id)
        share.publicPermission = .readWrite
        share[CKShare.SystemFieldKey.title] = "Tuber"
        let saved = try await database.request { database in
            try await database.modifyRecords(saving: [share], deleting: []).saveResults[share.recordID]?.get() as? CKShare
        }
        guard let url = saved?.url else { throw .unavailable(retryAfter: nil) }
        return url
    }

    private func currentShare() async throws(CloudError) -> CKShare? {
        try await database.request { database in
            do {
                return try await database.record(for: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: id)) as? CKShare
            } catch CKError.unknownItem {
                return nil
            }
        }
    }

    func subscribe() async throws(CloudError) {
        do throws(CloudError) {
            try await watch()
        } catch {
            guard case .unavailable(retryAfter: nil) = error else { throw error }
            // A container learns about a type from the first record of it, and may refuse to watch for any before that.
            let known = Set(try await records().map(\.recordType))
            let unknown = announcedRecords.filter { !known.contains($0.recordType) }
            guard !unknown.isEmpty else { throw error }
            try await save(unknown.map { $0.emptyRecord(for: "blank", in: id) }, policy: .changedKeys)
            try await watch()
        }
    }

    private func watch() async throws(CloudError) {
        let subscriptions = announcedRecords.map(subscription)
        try await database.request { try await $0.modifySubscriptions(saving: subscriptions, deleting: []).saveResults.check() }
    }

    private func subscription(to type: any PartyRecord.Type) -> CKDatabaseSubscription {
        // One covers every party in the same database, and an ID has to be unique across both databases.
        let id = "\(isOwner ? "own" : "shared")-\(type.recordType.lowercased())s"
        let subscription = CKDatabaseSubscription(subscriptionID: id)
        subscription.recordType = type.recordType
        let info = CKSubscription.NotificationInfo()
        // The notification service extension replaces this with who and what. It shows as is if iCloud is out of reach.
        info.title = "Tuber"
        info.alertBody = "There’s news from your party."
        info.soundName = "default"
        info.shouldSendMutableContent = true
        subscription.notificationInfo = info
        return subscription
    }

    func leave() async throws(CloudError) {
        guard isOwner else { return try await delete(recordsNamed: [CKRecordNameZoneWideShare]) }
        _ = try await database.request { try await $0.deleteRecordZone(withID: id) }
    }
}

extension Dictionary {
    /// Throws what went wrong as a single error, so that `CloudError` can tell the cause from its consequences.
    fileprivate func check<Saved>() throws where Value == Result<Saved, any Error> {
        let failures = compactMapValues { if case .failure(let error) = $0 { error } else { nil } }
        if !failures.isEmpty { throw CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: failures]) }
    }
}

extension CKContainer {
    fileprivate func request<Response>(
        _ body: @Sendable (CKContainer) async throws -> Response
    ) async throws(CloudError) -> Response {
        do {
            return try await configuredWith(configuration: .interactive, body: body)
        } catch {
            throw CloudError(error)
        }
    }
}

extension CKDatabase {
    fileprivate func request<Response>(
        _ body: @Sendable (CKDatabase) async throws -> Response
    ) async throws(CloudError) -> Response {
        do {
            return try await configuredWith(configuration: .interactive, body: body)
        } catch {
            let error = CloudError(error)
            throw error == .storageFull && databaseScope == .shared ? .hostStorageFull : error
        }
    }
}

extension CKOperation.Configuration {
    /// For someone waiting on the answer. CloudKit's defaults pause in Low Power Mode and retry for up to a week.
    fileprivate static var interactive: CKOperation.Configuration {
        let configuration = CKOperation.Configuration()
        configuration.qualityOfService = .userInitiated
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        return configuration
    }
}

extension CloudError {
    init(_ error: any Error) {
        let logger = Logger(subsystem: "Tuber", category: "iCloud")
        switch error {
        case let error as CloudError: self = error
        case let error as CKError:
            logger.error("CloudKit error \(error.code.rawValue, privacy: .public)")
            self.init(error)
        default:
            logger.error("Unexpected iCloud error")
            self = .unavailable(retryAfter: nil)
        }
    }

    fileprivate init(_ error: CKError) {
        let error = error.cause
        switch error.code {
        case .notAuthenticated, .accountTemporarilyUnavailable: self = .signedOut
        case .zoneNotFound, .userDeletedZone: self = .partyGone
        case .serverRecordChanged: self = .conflict
        case .quotaExceeded: self = .storageFull
        default: self = .unavailable(retryAfter: error.retryAfterSeconds)
        }
    }
}

extension CKError {
    /// Every other item in a batch fails with `batchRequestFailed`, which says nothing about why.
    fileprivate var cause: CKError {
        let causes = partialErrorsByItemID?.values.compactMap { $0 as? CKError } ?? []
        return causes.first { $0.code != .batchRequestFailed } ?? self
    }

    /// Whether someone who wants to join a party needs another invitation. If in doubt, they do, because Tuber keeps trying any other one,
    /// and they can't get to the rest of their parties until that works.
    var isAboutInvitation: Bool {
        guard case .unavailable = CloudError(self) else { return false }
        switch cause.code {
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy, .serverResponseLost,
             .operationCancelled: return false
        default: return true
        }
    }
}
