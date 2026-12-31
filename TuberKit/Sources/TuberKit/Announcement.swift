import Foundation

/// What a member's phone says when something changes.
public struct Announcement: Sendable {
    public enum Urgency: Comparable, Sendable {
        /// Good to know.
        case low
        /// A question that can wait until this member next looks at their phone.
        case medium
        /// Someone is waiting for this member, or the other way around.
        case high
    }

    public let title: String
    public let body: String
    public let urgency: Urgency
    /// The key for `party` among whatever else a notification carries.
    public static let partyKey = "party"
    public let party: PartyID
    /// Which party this is about, for someone who is in several.
    public let partyTitle: String?
}

/// Everything there is to tell `me`. iCloud only says that something changed, but not what or in which party, and a single alert can
/// stand for several changes.
struct News {
    let me: MemberID
    let now: Date
    let parties: [PartyID: Party]

    private enum Event {
        case ride(Ride)
        case payment(Payment)
        case favor(Favor)

        var date: Date {
            switch self {
            case .ride(let ride): ride.changedAt
            case .payment(let payment): payment.paidAt
            case .favor(let favor): favor.changedAt
            }
        }
    }

    private typealias Message = (title: String, body: String, urgency: Announcement.Urgency)
    private typealias Item = (id: PartyID, party: Party, event: Event)
    private typealias Ask = (id: PartyID, party: Party, ride: Ride)

    private let nothingToDo = "There’s nothing you need to do."

    /// What this member most needs to hear.
    var headline: Announcement? {
        let items: [Item] = parties.flatMap { id, party in
            let rides = party.rides.values.map(Event.ride)
            let deals = party.payments.values.map(Event.payment) + party.favors.values.map(Event.favor)
            return (rides + deals).map { (id, party, $0) }
        }
        let latest = items.sorted { $0.event.date > $1.event.date }
        let recent = latest.prefix { $0.event.date > latest[0].event.date - 60 }
        // A request that is still open is urgent, so it beats news that asks nothing of anyone.
        let requests: [Item] = openAsks.filter { $0.ride.kind == .request }.map { ($0.id, $0.party, .ride($0.ride)) }
        return (recent + requests).map(announcement).max { $0.urgency < $1.urgency }
    }

    /// The ride that keeps this member from answering anyone, whichever party it is in.
    private var commitment: Ride? {
        parties.values.map { $0.phase(for: me, at: now) }.first { $0.commitment != nil }?.ride
    }

    /// What this member could answer right now, oldest first.
    private var openAsks: [Ask] {
        guard commitment == nil else { return [] }
        let asks: [Ask] = parties.flatMap { id, party in party.phase(for: me, at: now).asks.map { (id, party, $0) } }
        return asks.sorted { $0.ride.requestedAt < $1.ride.requestedAt }
    }

    private func announcement(of item: Item) -> Announcement {
        let (title, body, urgency) = switch item.event {
        case .ride(let ride): message(about: ride, in: item.party)
        case .payment(let payment): message(about: payment, in: item.party)
        case .favor(let favor): message(about: favor, in: item.party)
        }
        let partyTitle = parties.count > 1 ? item.party.title(for: me) : nil
        return Announcement(title: title, body: body, urgency: urgency, party: item.id, partyTitle: partyTitle)
    }

    private func message(about payment: Payment, in party: Party) -> Message {
        let amount = party.currency.describe(payment.amount)
        let rider = party.name(of: payment.rider)
        guard me == payment.driver else { return ("\(rider) paid \(party.name(of: payment.driver)) \(amount)", nothingToDo, .low) }
        return ("\(rider) paid you \(amount)", "You have \(party.currency.describe(party.balance(of: me))) now.", .medium)
    }

    /// What the favor is stays between the two people it is about.
    private func message(about favor: Favor, in party: Party) -> Message {
        let (asker, helper) = (party.name(of: favor.asker), party.name(of: favor.helper))
        let price = party.currency.describe(favor.price)
        switch (favor.status, me) {
        case (.asked, favor.helper): return ("\(asker) is cashing in \(price)", "“\(favor.text)”", .medium)
        case (.promised, favor.asker): return ("It’s a deal", "\(helper) promised you “\(favor.text)”.", .medium)
        case (.declined, favor.asker): return ("\(helper) can’t do “\(favor.text)”", "You have your \(price) back.", .medium)
        case (.withdrawn, favor.helper): return ("\(asker) no longer needs “\(favor.text)”", nothingToDo, .low)
        default: return ("\(asker) asked \(helper) for a favor", nothingToDo, .low)
        }
    }

    private func message(about ride: Ride, in party: Party) -> Message {
        let isRequest = ride.kind == .request
        let asker = party.name(of: ride.asker)
        switch ride.status {
        case .open(let declinedBy) where me == ride.asker && !declinedBy.isEmpty:
            let names = declinedBy.map(party.name(of:)).sorted().formatted(.list(type: .and))
            let isAnyoneLeft = ride.isActive(at: now) && party.members.keys.contains { ride.isOpen(to: $0) }
            let ending = isRequest ? "You’ll have to find another way this time." : "Nobody needs a ride this time."
            let body = isAnyoneLeft ? "Open Tuber to see who’s left." : ending
            return (isRequest ? "\(names) can’t make it" : "No thanks from \(names)", body, .high)
        case .open(let declinedBy):
            let title = isRequest && !declinedBy.isEmpty ? "\(asker) still needs a ride" : party.question(ride)
            guard ride.isOpen(to: me), ride.isActive(at: now) else { return (title, nothingToDo, .low) }
            guard let commitment else {
                // One “no thanks” is no reason to ask everyone else again.
                let offerUrgency: Announcement.Urgency = declinedBy.isEmpty ? .medium : .low
                return (title, ride.note.map { "“\($0)”" } ?? "Open Tuber to answer.", isRequest ? .high : offerUrgency)
            }
            // After half an hour, they have most likely forgotten to finish their own ride, and would never hear about this one.
            let isForgotten = now > commitment.changedAt + 30 * 60
            return (title, "Finish your ride first, then you can answer.", isForgotten && isRequest ? .high : .low)
        case .accepted(let match):
            let (driver, rider) = (party.name(of: match.driver), party.name(of: match.rider))
            switch me {
            case match.rider where match.arrivedAt != nil: return ("\(driver) is here", "Your ride is waiting for you.", .high)
            case match.rider: return ("\(driver) is on the way", "Open Tuber to follow along on the map.", .high)
            case match.driver where isRequest: return ("You’re picking up \(rider)", "Open Tuber to see where.", .low)
            case match.driver: return ("\(rider) wants a ride", "Open Tuber to see where.", .high)
            default: return ("\(driver) is picking up \(rider)", isRequest ? "You’re off the hook." : nothingToDo, .low)
            }
        case .pickedUp(let match):
            return ("\(party.name(of: match.driver)) picked up \(party.name(of: match.rider))", "The ride is over.", .low)
        case .cancelled(let match?) where me == match.driver && isRequest:
            // Someone else may have been waiting for this ride to be over.
            let next = openAsks.first.map { "\($0.party.question($0.ride)). Open Tuber to answer." }
            return ("\(asker) cancelled", next ?? "You don’t need to pick them up.", .high)
        case .cancelled(let match?) where me == match.rider && !isRequest:
            return ("\(asker) can’t make it", "You’ll have to find another way this time.", .high)
        case .cancelled:
            return (isRequest ? "\(asker) no longer needs a ride" : "\(asker) is no longer offering a ride", nothingToDo, .low)
        }
    }
}
