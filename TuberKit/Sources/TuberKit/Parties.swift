import Foundation
import Observation

/// What this phone remembers between launches.
@MainActor
protocol PhoneMemory: AnyObject {
    /// The party its owner looked at last.
    var selectedParty: PartyID? { get set }
}

extension UserDefaults: @MainActor PhoneMemory {
    private static let selectedParty = "selectedParty"

    var selectedParty: PartyID? {
        get { string(forKey: Self.selectedParty).map(PartyID.init) }
        set { set(newValue?.rawValue, forKey: Self.selectedParty) }
    }
}

/// Every party this person is in. All of them stay in step, but only one is on screen.
@MainActor @Observable
public final class Parties {
    /// There is always at least one.
    public private(set) var all: [PartySession]
    private var selection: PartyID?

    init?(_ sessions: [PartySession], selection: PartyID?) {
        guard !sessions.isEmpty else { return nil }
        all = sessions
        self.selection = selection
        for session in sessions {
            session.isOutranked = { [weak self, weak session] in
                guard let commitment = self?.commitment else { return false }
                return commitment !== session
            }
        }
    }

    /// The one on screen.
    public var current: PartySession {
        pinned ?? all.first { $0.id == selection } ?? all[0]
    }

    /// The one that this person can't turn away from, because they are in the middle of a ride there. That is what keeps them from
    /// getting into a second ride.
    public var pinned: PartySession? {
        commitment ?? all.first(where: \.isChangingRide)
    }

    /// Those with a question for this person that isn't on screen.
    public var asking: [PartySession] {
        pinned == nil ? all.filter { $0 !== current && !$0.phase.asks.isEmpty } : []
    }

    /// Where someone is counting on this person. If two parties are, because both said yes at once, the others have to let go.
    private var commitment: PartySession? {
        let committed = all.compactMap { session in session.phase.commitment.map { (session: session, commitment: $0) } }
        return committed.min { $0.commitment < $1.commitment }?.session
    }

    func select(_ party: PartyID) {
        selection = party
    }

    func wake() {
        all.forEach { $0.wake() }
    }

    /// Stays in step with every party until the last one is gone, or this person has signed out of iCloud. `onEnd` hears about each party
    /// that is over.
    func run(onEnd: (PartySession) -> Void) async {
        await withTaskGroup { group in
            for session in all {
                group.addTask {
                    await session.run()
                    return session
                }
            }
            for await session in group {
                guard !Task.isCancelled, session.trouble == .partyGone else { break }
                onEnd(session)
                guard all.count > 1 else { break }
                all.removeAll { $0 === session }
            }
            group.cancelAll()
        }
    }
}
