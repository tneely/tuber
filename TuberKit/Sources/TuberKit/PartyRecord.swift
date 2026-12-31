import CloudKit

/// Something the members of a party share.
protocol PartyRecord: Codable, SendableMetatype {
    static var recordType: CKRecord.RecordType { get }
    /// Tells it apart from the party's other records of the same type.
    var key: String { get }
}

extension Member: PartyRecord {
    static let recordType = "Member"
    var key: String { id.rawValue }
}

/// Everyone has at most one, so nobody can ask for a ride and offer one at the same time.
extension Ride: PartyRecord {
    static let recordType = "Ride"
    var key: String { asker.rawValue }
}

extension SharedPosition: PartyRecord {
    static let recordType = "Position"
    var key: String { member.rawValue }
}

extension Trip: PartyRecord {
    static let recordType = "Trip"
    var key: String { id.uuidString }
}

extension Payment: PartyRecord {
    static let recordType = "Payment"
    /// One per ride, so nobody can pay for it twice.
    var key: String { trip.uuidString }
}

extension Favor: PartyRecord {
    static let recordType = "Favor"
    var key: String { id.uuidString }
}

extension PartyName: PartyRecord {
    static let recordType = "Party"
    static let key = "name"
    var key: String { Self.key }
}

extension Currency: PartyRecord {
    static let recordType = "Party"
    static let key = "currency"
    var key: String { Self.key }
}

/// What iCloud alerts everyone else about.
let announcedRecords: [any PartyRecord.Type] = [Ride.self, Payment.self, Favor.self]

extension PartyRecord {
    static func recordName(for key: String) -> String {
        "\(recordType)-\(key)"
    }

    static func emptyRecord(for key: String, in zone: CKRecordZone.ID) -> CKRecord {
        CKRecord(recordType: recordType, recordID: CKRecord.ID(recordName: recordName(for: key), zoneID: zone))
    }

    /// Builds on the record it replaces, if there is one, because that is how iCloud notices when someone else has changed it.
    func record(in zone: CKRecordZone.ID, replacing records: [CKRecord] = []) -> CKRecord {
        let name = Self.recordName(for: key)
        // A copy, because the original still says what iCloud knows if this never gets there.
        let record = records.first { $0.recordID.recordName == name }?.copy() as? CKRecord ?? Self.emptyRecord(for: key, in: zone)
        record.store(self)
        return record
    }
}

/// One encrypted field holds everything, so a type's CloudKit schema never has to change.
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
        func shared<Value: PartyRecord, Key>(by key: (Value) -> Key) -> [Key: Value] {
            records.compactMap { $0.value(as: Value.self) }.reduce(into: [:]) { $0[key($1)] = $1 }
        }
        name = shared(by: \PartyName.key)[PartyName.key]?.text
        members = shared(by: \.id)
        rides = shared(by: \.asker)
        positions = shared(by: \.member)
        trips = shared(by: \.id)
        payments = shared(by: \.trip)
        favors = shared(by: \.id)
        currency = shared(by: \Currency.key)[Currency.key] ?? .standard
    }
}
