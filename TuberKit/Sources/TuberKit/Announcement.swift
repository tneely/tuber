import Foundation

/// What a member's phone says when a ride changes.
public struct Announcement: Sendable {
    public let title: String
    public let body: String
    /// Whether this member has something to do about it, as opposed to it being good to know.
    public let isUrgent: Bool
}

extension Party {
    /// What `me` most needs to hear. iCloud only says that something changed, and a single alert can stand for several changes.
    func news(for me: MemberID, at now: Date) -> Announcement? {
        let rides = rides.values.sorted { $0.changedAt > $1.changedAt }
        let recent = rides.prefix { $0.changedAt > rides[0].changedAt - 60 }
        // A request that is still open is urgent, so it beats news that asks nothing of anyone.
        let candidates = recent + phase(for: me, at: now).requests
        let news = candidates.map { announcement(of: $0, to: me, at: now) }
        return news.first(where: \.isUrgent) ?? news.first
    }

    private func announcement(of ride: Ride, to me: MemberID, at now: Date) -> Announcement {
        let nothingToDo = "There’s nothing you need to do."
        let rider = name(of: ride.rider)
        switch ride.status {
        case .requested(let declinedBy) where me == ride.rider && !declinedBy.isEmpty:
            let names = declinedBy.map(name(of:)).sorted().formatted(.list(type: .and))
            let isAnyoneLeft = members.keys.contains { ride.isOpen(to: $0) }
            let body = isAnyoneLeft ? "Open Tuber to see who’s left." : "You’ll have to find another way this time."
            return Announcement(title: "\(names) can’t make it", body: body, isUrgent: true)
        case .requested(let declinedBy):
            let title = declinedBy.isEmpty ? "\(rider) needs a ride" : "\(rider) still needs a ride"
            let phase = phase(for: me, at: now)
            if phase.requests.contains(ride) { return Announcement(title: title, body: "Open Tuber to answer.", isUrgent: true) }
            guard let own = phase.ride, ride.isOpen(to: me) else {
                return Announcement(title: title, body: nothingToDo, isUrgent: false)
            }
            // After half an hour, they have most likely forgotten to finish their own ride, and would never hear about this one.
            let isForgotten = now > own.changedAt + 30 * 60
            return Announcement(title: title, body: "Finish your ride first, then you can answer.", isUrgent: isForgotten)
        case .accepted(let driver) where me == ride.rider:
            let body = "Open Tuber to follow along on the map."
            return Announcement(title: "\(name(of: driver)) is on the way", body: body, isUrgent: true)
        case .accepted(driver: me):
            return Announcement(title: "You’re picking up \(rider)", body: "Open Tuber to see where.", isUrgent: false)
        case .accepted(let driver):
            return Announcement(title: "\(name(of: driver)) is picking up \(rider)", body: "You’re off the hook.", isUrgent: false)
        case .pickedUp(let driver):
            return Announcement(title: "\(name(of: driver)) picked up \(rider)", body: "The ride is over.", isUrgent: false)
        case .cancelled(driver: me):
            // Someone else may have been waiting for this ride to be over.
            let next = phase(for: me, at: now).requests.first.map { "\(name(of: $0.rider)) needs a ride. Open Tuber to answer." }
            return Announcement(title: "\(rider) cancelled", body: next ?? "You don’t need to pick them up.", isUrgent: true)
        case .cancelled:
            return Announcement(title: "\(rider) no longer needs a ride", body: nothingToDo, isUrgent: false)
        }
    }
}
