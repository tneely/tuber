import Foundation
import Observation

/// Gets this phone into a party, and keeps it there.
@MainActor @Observable
public final class AppModel {
    public enum Screen {
        case loading
        case unavailable(CloudError)
        /// Not in a party yet, for want of a name.
        case welcome
        /// On the way into someone else's party.
        case linking
        case party(PartySession)
    }

    struct AlreadyLinked: LocalizedError {
        var errorDescription: String? { "You’re already in a party" }
        var recoverySuggestion: String? { "To add someone to it, have them scan its code instead. To join theirs, leave yours first." }
    }

    public private(set) var screen = Screen.loading
    /// What this person goes by, once they have said.
    public private(set) var name: String?
    /// The last thing that went wrong, until someone has read about it.
    public var problem: (any Error)?
    public let location: any LocationSource

    private let cloud: any PartyCloud
    private let time: Time
    /// The way into someone else's party, until this phone has taken it or knows that it leads nowhere.
    private var invitation: URL?
    private var lastMove: Task<Void, Never>?
    private var upkeep: Task<Void, Never>?

    public convenience init(cloud: any PartyCloud, location: any LocationSource) {
        self.init(cloud: cloud, location: location, time: Time())
    }

    init(cloud: any PartyCloud, location: any LocationSource, time: Time) {
        self.cloud = cloud
        self.location = location
        self.time = time
    }

    /// Shows the party this person belongs in, which is up to iCloud.
    public func start() async {
        await move {}
    }

    /// Catches up after being in the background, or on hearing that something changed.
    public func wake() {
        switch screen {
        case .loading, .welcome, .linking: break
        case .unavailable: Task { await start() }
        case .party(let session): session.wake()
        }
    }

    public func enter(as name: String) async {
        self.name = name
        await start()
    }

    /// Joins the party behind a scanned code, as soon as there is a name to join with.
    public func open(_ invitation: URL) async {
        self.invitation = invitation
        await start()
    }

    public func leave() async {
        await move { [self] in
            guard case .party(let session) = screen else { return }
            screen = .loading
            try await session.leave()
        }
    }

    public func rename(to name: String) async throws(CloudError) {
        guard case .party(let session) = screen else { return }
        try await session.introduce(name)
        self.name = name
    }

    /// Runs something the user asked for, and tells them if it didn't work.
    public func attempt(_ work: () async throws -> Void) async {
        do {
            try await work()
        } catch {
            problem = error
        }
    }

    /// Takes a step, then shows the party this person belongs in now. One move at a time, because two could end in different parties.
    private func move(_ step: @escaping () async throws -> Void) async {
        let isRetry = if case .unavailable = screen { true } else { false }
        let move = Task { [lastMove] in
            await lastMove?.value
            // The attempt before this one has got through. Starting over would replace its session, even in mid-ride.
            if isRetry, invitation == nil, case .party = screen { return }
            upkeep?.cancel()
            await attempt(step)
            await arrive()
        }
        lastMove = move
        await move.value
    }

    private func arrive() async {
        do throws(CloudError) {
            guard let session = try await findParty() else {
                location.runsInBackground = false
                return screen = .welcome
            }
            show(.party(session)) { [self] in
                await session.run()
                guard !Task.isCancelled else { return }
                screen = .loading
                if session.trouble == .partyGone { problem = CloudError.partyGone }
            }
        } catch {
            // Tries again by itself, because iOS can relaunch Tuber in the background during a ride, with nobody looking.
            show(.unavailable(error)) { [clock = time.clock] in try? await clock.sleep(for: .seconds(15)) }
        }
    }

    /// Shows a screen for as long as the work behind it takes, then starts over.
    private func show(_ screen: Screen, while work: @escaping () async -> Void) {
        self.screen = screen
        upkeep = Task {
            await work()
            if !Task.isCancelled { await start() }
        }
    }

    /// The party this person is in, the one they are invited to, or else one of their own. `nil` if that takes a name first.
    private func findParty() async throws(CloudError) -> PartySession? {
        let current = try await currentSession()
        if let current, let member = current.party.members[current.me] {
            name = member.name
            guard invitation != nil else { return current }
            guard current.others.isEmpty else {
                invitation = nil
                problem = AlreadyLinked()
                return current
            }
        }
        guard let name else { return nil }
        let session = try await sessionToEnter(from: current)
        try await session.introduce(name)
        try await session.refresh()
        return session
    }

    private func currentSession() async throws(CloudError) -> PartySession? {
        guard let zone = try await cloud.currentZone() else { return nil }
        let session = try await session(in: zone)
        do throws(CloudError) {
            try await session.refresh()
        } catch .partyGone {
            return nil
        }
        return session
    }

    /// Decides for someone who has nothing to lose: `current` is an empty party, or one they are only halfway into or out of.
    private func sessionToEnter(from current: PartySession?) async throws(CloudError) -> PartySession {
        if let invitation {
            screen = .linking
            // Before joining, so that a code this phone showed earlier can't lead anyone into a party with nobody in it.
            try await current?.leave()
            do throws(CloudError) {
                let zone = try await cloud.join(invitation)
                self.invitation = nil
                return try await session(in: zone)
            } catch where error == .badInvitation || error == .partyGone {
                self.invitation = nil
                problem = error
            }
        } else if let current {
            return current
        }
        return try await session(in: cloud.createZone())
    }

    private func session(in zone: any PartyZone) async throws(CloudError) -> PartySession {
        PartySession(me: try await cloud.me(), zone: zone, location: location, time: time)
    }
}
