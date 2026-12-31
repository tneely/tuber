import CloudKit
import Testing
@testable import TuberKit

/// iCloud, in memory. Follows what CloudKit documents about shared zones, public links, save policies and subscriptions.
@MainActor
final class SimulatedICloud {
    struct Zone {
        let owner: MemberID
        var guests: Set<MemberID> = []
        var records: [String: CKRecord] = [:]
        var invitation: URL?

        var everyone: Set<MemberID> { guests.union([owner]) }
    }

    /// Covers one of a person's two databases: the parties they started, or the ones they joined.
    private struct Subscription: Hashable {
        let member: MemberID
        let isOwner: Bool
    }

    /// Real change tags can't be set by hand, so the simulation keeps its own in a field.
    private static let changeTag = "simulatedChangeTag"

    private(set) var zones: [CKRecordZone.ID: Zone] = [:]
    /// Every version of every ride iCloud ever accepted, in order.
    private(set) var rideHistories: [CKRecordZone.ID: [Ride]] = [:]
    private var subscriptions: Set<Subscription> = []
    var membersWithFullStorage: Set<MemberID> = []
    /// People iCloud owes an alert. A set, because it coalesces them.
    var pendingAlerts: Set<MemberID> = []

    var rideHistory: [Ride] { rideHistories.values.flatMap { $0 } }

    func party(in zone: CKRecordZone.ID) -> Party {
        Party(zones[zone]?.records.values.map { $0 } ?? [])
    }

    func zones(of member: MemberID) -> [CKRecordZone.ID] {
        zones.filter { $0.value.everyone.contains(member) }.map(\.key)
    }

    func createZone(ownedBy member: MemberID, named name: String) -> CKRecordZone.ID {
        let id = CKRecordZone.ID(zoneName: name, ownerName: member.rawValue)
        if zones[id] == nil { zones[id] = Zone(owner: member) }
        return id
    }

    func invitation(to id: CKRecordZone.ID, from member: MemberID) throws(CloudError) -> URL {
        if let url = try open(id, as: member).invitation { return url }
        let url = URL(string: "https://www.icloud.com/share/\(UUID().uuidString)#Tuber")!
        zones[id]?.invitation = url
        return url
    }

    func accept(_ url: URL, as member: MemberID) throws(CloudError) -> CKRecordZone.ID {
        guard let (id, zone) = zones.first(where: { $0.value.invitation == url }), zone.owner != member else { throw .badInvitation }
        zones[id]?.guests.insert(member)
        return id
    }

    func records(in id: CKRecordZone.ID, for member: MemberID) throws(CloudError) -> [CKRecord] {
        try open(id, as: member).records.values.map(copy)
    }

    func save(
        _ records: [CKRecord], policy: CKModifyRecordsOperation.RecordSavePolicy, in id: CKRecordZone.ID, by member: MemberID
    ) throws(CloudError) {
        let zone = try open(id, as: member)
        // Everything in a zone counts towards its owner's storage.
        if membersWithFullStorage.contains(zone.owner) { throw member == zone.owner ? .storageFull : .hostStorageFull }
        func tag(of record: CKRecord) -> Int? { zone.records[record.recordID.recordName]?[Self.changeTag] }
        let isOutdated = records.contains { $0[Self.changeTag] as Int? != tag(of: $0) }
        if policy == .ifServerRecordUnchanged, isOutdated { throw .conflict }
        for record in records {
            let saved = copy(record)
            saved[Self.changeTag] = (tag(of: record) ?? 0) + 1
            zones[id]?.records[record.recordID.recordName] = saved
            if let ride = saved.value(as: Ride.self) { rideHistories[id, default: []].append(ride) }
            alert(about: saved, in: id, exceptFor: member)
        }
    }

    func delete(_ names: [String], in id: CKRecordZone.ID, by member: MemberID) throws(CloudError) {
        _ = try open(id, as: member)
        for name in names {
            guard let record = zones[id]?.records.removeValue(forKey: name) else { continue }
            alert(about: record, in: id, exceptFor: member)
        }
    }

    func subscribe(_ member: MemberID, asOwner isOwner: Bool) {
        subscriptions.insert(Subscription(member: member, isOwner: isOwner))
    }

    func leave(_ id: CKRecordZone.ID, as member: MemberID) throws(CloudError) {
        if try open(id, as: member).owner == member {
            zones[id] = nil
        } else {
            zones[id]?.guests.remove(member)
        }
    }

    private func open(_ id: CKRecordZone.ID, as member: MemberID) throws(CloudError) -> Zone {
        guard let zone = zones[id], zone.everyone.contains(member) else { throw .partyGone }
        return zone
    }

    private func alert(about record: CKRecord, in id: CKRecordZone.ID, exceptFor member: MemberID) {
        guard announcedRecords.contains(where: { $0.recordType == record.recordType }), let zone = zones[id] else { return }
        let others = zone.everyone.subtracting([member])
        pendingAlerts.formUnion(others.filter { subscriptions.contains(Subscription(member: $0, isOwner: $0 == zone.owner)) })
    }

    private func copy(_ record: CKRecord) -> CKRecord {
        record.copy() as! CKRecord
    }
}

/// One phone's connection to iCloud, for better or worse.
@MainActor
final class SimulatedNetwork {
    enum Fault: Equatable {
        case refused(CloudError)
        /// The request gets through, but this phone never finds out.
        case lostReply
        case slowRequest(Duration)
        case slowReply(Duration)
        /// The reply takes until `releaseReply()` to arrive, and is out of date by then.
        case heldReply

        static let lostRequest = refused(.unavailable(retryAfter: nil))
    }

    var clock: SimulatedClock
    var nextFault: () -> Fault? = { nil }
    /// CloudKit doesn't say whether it drops what a cancelled task was asking for, so Tuber has to cope with both.
    var dropsCancelledRequests = false
    private(set) var requestCount = 0
    private var underway = 0
    private var heldReply: CheckedContinuation<Void, Never>?

    init(clock: SimulatedClock) {
        self.clock = clock
    }

    /// Whether requests are getting somewhere without time having to pass.
    var isBusy: Bool { underway > 0 }
    var isHoldingReply: Bool { heldReply != nil }

    /// Something goes wrong once, `count` requests from now.
    func failOnce(_ fault: Fault, after count: Int = 0) {
        var faults: [Fault?] = [fault] + Array(repeating: nil, count: count)
        nextFault = { faults.isEmpty ? nil : faults.removeLast() }
    }

    /// The connection is gone once the next requests have met with `faults`.
    func loseConnection(after faults: Fault?...) {
        var faults = Array(faults.reversed())
        nextFault = { faults.popLast() ?? .lostRequest }
    }

    func waitUntilHoldingReply() async {
        for _ in 0..<100_000 {
            if isHoldingReply { return }
            await Task.yield()
        }
        Issue.record("There was no such request.")
    }

    func releaseReply() {
        heldReply?.resume()
        heldReply = nil
    }

    func send<Reply>(_ request: @MainActor () throws -> Reply) async throws(CloudError) -> Reply {
        requestCount += 1
        underway += 1
        defer { underway -= 1 }
        let fault = nextFault()
        await Task.yield()
        if case .refused(let error) = fault { throw error }
        if case .slowRequest(let duration) = fault { await pause(for: duration) }
        if isDropped { throw .unavailable(retryAfter: nil) }
        let reply = Result { try request() }
        await Task.yield()
        if case .slowReply(let duration) = fault { await pause(for: duration) }
        if fault == .heldReply { await holdReply() }
        if fault == .lostReply || isDropped { throw .unavailable(retryAfter: nil) }
        return try reply.mapError(CloudError.init).get()
    }

    private var isDropped: Bool { dropsCancelledRequests && Task.isCancelled }

    private func pause(for duration: Duration) async {
        underway -= 1
        // In a task of its own, because a request doesn't get any faster when nobody waits for it any more.
        await Task { [clock] in _ = try? await clock.sleep(for: duration) }.value
        underway += 1
    }

    private func holdReply() async {
        underway -= 1
        await withCheckedContinuation { heldReply = $0 }
        underway += 1
    }
}

struct SimulatedAccount: PartyCloud {
    let member: MemberID
    let icloud: SimulatedICloud
    let network: SimulatedNetwork

    func me() async throws(CloudError) -> MemberID {
        try await network.send { member }
    }

    func zones() async throws(CloudError) -> [any PartyZone] {
        try await network.send { icloud.zones(of: member) }.map(zone)
    }

    func createZone(_ id: UUID) async throws(CloudError) -> any PartyZone {
        zone(try await network.send { icloud.createZone(ownedBy: member, named: id.uuidString) })
    }

    func join(_ invitation: URL) async throws(CloudError) -> any PartyZone {
        zone(try await network.send { try icloud.accept(invitation, as: member) })
    }

    private func zone(_ id: CKRecordZone.ID) -> SimulatedZone {
        SimulatedZone(id: id, member: member, icloud: icloud, network: network)
    }
}

struct SimulatedZone: PartyZone {
    let id: CKRecordZone.ID
    let member: MemberID
    let icloud: SimulatedICloud
    let network: SimulatedNetwork

    var isOwner: Bool { id.ownerName == member.rawValue }

    func contents() async throws(CloudError) -> (records: [CKRecord], party: Party) {
        try await network.send {
            let records = try icloud.records(in: id, for: member)
            return (records, Party(records))
        }
    }

    func save(_ records: [CKRecord], policy: CKModifyRecordsOperation.RecordSavePolicy) async throws(CloudError) {
        try await network.send { try icloud.save(records, policy: policy, in: id, by: member) }
    }

    func delete(recordsNamed names: [String]) async throws(CloudError) {
        try await network.send { try icloud.delete(names, in: id, by: member) }
    }

    func invitation() async throws(CloudError) -> URL {
        try await network.send { try icloud.invitation(to: id, from: member) }
    }

    func subscribe() async throws(CloudError) {
        try await network.send { icloud.subscribe(member, asOwner: isOwner) }
    }

    func leave() async throws(CloudError) {
        try await network.send { try icloud.leave(id, as: member) }
    }
}
