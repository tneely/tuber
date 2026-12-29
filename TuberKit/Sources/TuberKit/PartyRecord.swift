import CloudKit

/// Something a member publishes to their party. Each member has at most one of each type.
protocol PartyRecord: Codable {
    static var recordType: CKRecord.RecordType { get }
    var publisher: MemberID { get }
}

extension Member: PartyRecord {
    static let recordType = "Member"
    var publisher: MemberID { id }
}

extension Ride: PartyRecord {
    static let recordType = "Ride"
    var publisher: MemberID { rider }
}

extension SharedPosition: PartyRecord {
    static let recordType = "Position"
    var publisher: MemberID { member }
}

extension PartyRecord {
    static func recordName(for publisher: MemberID) -> String {
        "\(recordType)-\(publisher.rawValue)"
    }

    static func emptyRecord(for publisher: MemberID, in zone: CKRecordZone.ID) -> CKRecord {
        let id = CKRecord.ID(recordName: recordName(for: publisher), zoneID: zone)
        return CKRecord(recordType: recordType, recordID: id)
    }

    /// Builds on the record it replaces, if there is one, because that is how iCloud notices when someone else has changed it.
    func record(in zone: CKRecordZone.ID, replacing records: [CKRecord] = []) -> CKRecord {
        let name = Self.recordName(for: publisher)
        let record = records.first { $0.recordID.recordName == name } ?? Self.emptyRecord(for: publisher, in: zone)
        record.store(self)
        return record
    }
}

/// One encrypted field holds everything, so the CloudKit schema never has to change.
private let payload = "payload"

extension CKRecord {
    func store(_ value: some PartyRecord) {
        // Can only fail for non-finite numbers, which none of these types hold.
        encryptedValues[payload] = try! JSONEncoder().encode(value)
    }

    /// `nil` if the record is of another type, empty, or was written by a version of Tuber this one doesn't understand.
    func value<Value: PartyRecord>(as type: Value.Type) -> Value? {
        guard recordType == type.recordType, let data: Data = encryptedValues[payload] else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

extension Party {
    init(_ records: [CKRecord]) {
        members = Self.published(in: records)
        rides = Self.published(in: records)
        positions = Self.published(in: records)
    }

    private static func published<Value: PartyRecord>(in records: [CKRecord]) -> [MemberID: Value] {
        records.compactMap { $0.value(as: Value.self) }.reduce(into: [:]) { $0[$1.publisher] = $1 }
    }
}
