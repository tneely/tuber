import CloudKit
import Testing
@testable import TuberKit

/// The parts of the CloudKit adapter that run without an iCloud account.
struct CloudKitTests {
    let zone = CKRecordZone.ID(zoneName: "Party", ownerName: "_owner")
    let alex = MemberID(rawValue: "_alex")

    @Test func everythingSurvivesTheTripThroughARecord() throws {
        let member = Member(id: alex, name: "Alex 🥔")
        let taylor = MemberID(rawValue: "_taylor")
        let ride = try Ride(.request, by: alex, note: "Back door 🚪", at: Date()).applying(.accept, by: taylor, at: Date())
        let trip = try #require(Trip(ride.applying(.arrive, by: taylor, at: Date()).applying(.pickUp, by: alex, at: Date())))
        let position = Position(latitude: 47.606209, longitude: -122.332071, date: Date())
        let shared = SharedPosition(member: alex, ride: ride.id, position: position)

        let records: [any PartyRecord] = [member, ride, shared, trip, PartyName(text: "Family")]
        let party = Party(records.map { $0.record(in: zone) })

        #expect(party.name == "Family")
        #expect(party.members == [alex: member])
        #expect(party.rides == [alex: ride])
        #expect(party.positions == [alex: shared])
        #expect(party.trips == [trip.id: trip])
    }

    /// Otherwise, what a phone remembers of the party would include changes that iCloud never got.
    @Test func replacingARecordLeavesTheOriginalAlone() {
        let original = Member(id: alex, name: "Alexx").record(in: zone)
        let replacement = Member(id: alex, name: "Alex").record(in: zone, replacing: [original])
        #expect(replacement.recordID == original.recordID)
        #expect(original.value(as: Member.self)?.name == "Alexx")
        #expect(replacement.value(as: Member.self)?.name == "Alex")
    }

    @Test func recordsFromANewerVersionAreIgnored() {
        let record = Ride.emptyRecord(for: alex.rawValue, in: zone)
        record.encryptedValues["payload"] = Data(#"{"status":{"teleported":{}}}"#.utf8)
        let share = CKShare(recordZoneID: zone)
        #expect(Party([record, share]) == Party())
    }

    /// CloudKit refuses names that aren't ASCII, start with an underscore, or run past 255 characters.
    @Test func recordNamesAreValid() {
        let key = alex.rawValue
        let names = [
            Member.recordName(for: key), Ride.recordName(for: key), SharedPosition.recordName(for: key),
            Trip.recordName(for: UUID().uuidString), PartyName.recordName(for: PartyName.key),
        ]
        for name in names {
            #expect(name.allSatisfy(\.isASCII) && !name.hasPrefix("_") && name.count < 255)
        }
    }

    @Test(arguments: [
        (CKError.Code.notAuthenticated, CloudError.signedOut),
        (.accountTemporarilyUnavailable, .signedOut),
        (.zoneNotFound, .partyGone),
        (.userDeletedZone, .partyGone),
        (.serverRecordChanged, .conflict),
        (.quotaExceeded, .storageFull),
        (.networkUnavailable, .unavailable(retryAfter: nil)),
    ])
    func errorsMeanWhatTheySay(code: CKError.Code, expected: CloudError) {
        #expect(CloudError(CKError(code)) == expected)

        let batch = [
            CKRecord.ID(recordName: "a", zoneID: zone): CKError(.batchRequestFailed),
            CKRecord.ID(recordName: "b", zoneID: zone): CKError(code),
        ]
        #expect(CloudError(CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: batch])) == expected)
    }

    @Test func throttlingSaysHowLongToWait() {
        let error = CKError(.requestRateLimited, userInfo: [CKErrorRetryAfterKey: 42.0])
        #expect(CloudError(error) == .unavailable(retryAfter: 42))
    }
}
