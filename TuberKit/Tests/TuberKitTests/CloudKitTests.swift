import CloudKit
import Testing
@testable import TuberKit

/// The parts of the CloudKit adapter that run without an iCloud account.
struct CloudKitTests {
    let zone = CKRecordZone.ID(zoneName: "Party", ownerName: "_owner")
    let alex = MemberID(rawValue: "_alex")

    @Test func everythingSurvivesTheTripThroughARecord() throws {
        let member = Member(id: alex, name: "Alex 🥔")
        let ride = try Ride(rider: alex, at: Date()).applying(.accept, by: MemberID(rawValue: "_taylor"), at: Date())
        let position = Position(latitude: 47.606209, longitude: -122.332071, date: Date())
        let shared = SharedPosition(member: alex, ride: ride.id, position: position)

        let party = Party([member.record(in: zone), ride.record(in: zone), shared.record(in: zone)])

        #expect(party.members == [alex: member])
        #expect(party.rides == [alex: ride])
        #expect(party.positions == [alex: shared])
    }

    @Test func recordsFromANewerVersionAreIgnored() {
        let record = Ride.emptyRecord(for: alex, in: zone)
        record.encryptedValues["payload"] = Data(#"{"status":{"teleported":{}}}"#.utf8)
        let share = CKShare(recordZoneID: zone)
        #expect(Party([record, share]) == Party())
    }

    /// CloudKit refuses names that aren't ASCII, start with an underscore, or run past 255 characters.
    @Test func recordNamesAreValid() {
        for name in [Member.recordName(for: alex), Ride.recordName(for: alex), SharedPosition.recordName(for: alex)] {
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
