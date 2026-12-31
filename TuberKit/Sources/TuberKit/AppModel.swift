import Foundation
import Observation

/// Gets this phone into its parties, and keeps it there.
@MainActor @Observable
public final class AppModel {
    public enum Screen {
        case loading
        case unavailable(CloudError)
        /// Not in a party yet, for want of a name.
        case welcome
        /// On the way into someone else's party.
        case linking
        case party(Parties)
    }

    /// Where this person wants to go, until this phone has taken them there or knows that the way leads nowhere.
    private enum Errand: Equatable {
        case join(URL)
        /// `zone` makes sure that trying again doesn't start another one.
        case startParty(zone: UUID, name: String)
    }

    struct PartyOver: LocalizedError {
        let title: String
        var errorDescription: String? { "“\(title)” is over" }
        var recoverySuggestion: String? { CloudError.partyGone.recoverySuggestion }
    }

    public private(set) var screen = Screen.loading
    /// What this person goes by, once they have said.
    public private(set) var name: String?
    /// The last thing that went wrong, until someone has read about it.
    public var problem: (any Error)?
    public let location: any LocationSource

    private let cloud: any PartyCloud
    private let memory: any PhoneMemory
    private let time: Time
    private let background: BackgroundLocation
    private var errand: Errand?
    private var lastMove: Task<Void, Never>?
    private var upkeep: Task<Void, Never>?

    public convenience init(cloud: any PartyCloud, location: any LocationSource) {
        self.init(cloud: cloud, location: location, memory: UserDefaults.standard, time: Time())
    }

    init(cloud: any PartyCloud, location: any LocationSource, memory: any PhoneMemory, time: Time) {
        self.cloud = cloud
        self.location = location
        self.memory = memory
        self.time = time
        background = BackgroundLocation(source: location)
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
        case .party(let parties): parties.wake()
        }
    }

    public func enter(as name: String) async {
        self.name = name.trimmed()
        await start()
    }

    /// Joins the party behind a scanned code, as soon as there is a name to join with.
    public func open(_ invitation: URL) async {
        errand = .join(invitation)
        await start()
    }

    public func startParty(named name: String) async {
        errand = .startParty(zone: UUID(), name: name)
        await start()
    }

    /// Turns to another party, now or as soon as it has loaded.
    public func show(_ party: PartyID) {
        memory.selectedParty = party
        if case .party(let parties) = screen { parties.select(party) }
    }

    public func leave(_ session: PartySession) async {
        await move { [self] in
            guard case .party(let parties) = screen, parties.all.contains(where: { $0 === session }) else { return }
            screen = .loading
            try await session.leave()
        }
    }

    public func rename(to name: String) async throws(CloudError) {
        // Or else a party this person is just getting into would only learn the old name.
        await lastMove?.value
        guard case .party(let parties) = screen else { return }
        for session in parties.all { try await session.introduce(name) }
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
            // The attempt before this one has got through. Starting over would replace its sessions, even in mid-ride.
            if isRetry, errand == nil, case .party = screen { return }
            upkeep?.cancel()
            await attempt(step)
            await arrive()
        }
        lastMove = move
        await move.value
    }

    private func arrive() async {
        background.beginLoading()
        do throws(CloudError) {
            let sessions = try await findParties()
            background.finishLoading(sessions.map(\.id))
            guard let parties = Parties(sessions, selection: memory.selectedParty) else { return screen = .welcome }
            show(.party(parties)) { [self] in
                await parties.run { problem = PartyOver(title: $0.title) }
                if !Task.isCancelled { screen = .loading }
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

    /// The parties this person is in, including the one they are on their way to, or else a new one of their own. Empty if that takes a
    /// name first.
    private func findParties() async throws(CloudError) -> [PartySession] {
        let me = try await cloud.me()
        let loaded = try await cloud.parties { [self] zone async throws(CloudError) in
            let session = await session(in: zone, for: me)
            try await session.refresh()
            return session
        }
        var sessions = loaded.values.sorted { $0.title < $1.title }
        name = sessions.lazy.compactMap(\.ownName).first ?? name
        guard let name else { return [] }
        try await runErrand(from: &sessions, for: me)
        if sessions.isEmpty { sessions = [session(in: try await cloud.createZone(UUID()), for: me)] }
        for session in sessions where session.ownName == nil {
            do throws(CloudError) {
                try await session.introduce(name)
                try await session.refresh()
            } catch where error.isAboutStorage && sessions.count > 1 {
                // There is no getting into this one, which is no reason to keep anyone from their other parties.
                if session.isExpendable { try await session.leave() }
                sessions.removeAll { $0 === session }
                problem = error
            }
        }
        return sessions
    }

    private func runErrand(from sessions: inout [PartySession], for me: MemberID) async throws(CloudError) {
        guard let errand else { return }
        let zone: any PartyZone
        switch errand {
        case .join(let invitation):
            screen = .linking
            // Before joining, so that a code this phone showed earlier can't lead anyone into a party with nobody in it.
            for session in sessions where session.isExpendable { try await session.leave() }
            sessions.removeAll(where: \.isExpendable)
            do throws(CloudError) {
                zone = try await cloud.join(invitation)
            } catch where error == .badInvitation || error == .partyGone {
                finish(errand)
                return problem = error
            }
        case .startParty(let id, let title):
            screen = .loading
            zone = try await cloud.createZone(id)
            let party = session(in: zone, for: me)
            do throws(CloudError) {
                try await party.rename(to: title)
            } catch where error.isAboutStorage && !sessions.isEmpty {
                finish(errand)
                try await party.leave()
                return problem = error
            }
        }
        finish(errand)
        memory.selectedParty = PartyID(zone.id)
        if !sessions.contains(where: { $0.id == PartyID(zone.id) }) { sessions.append(session(in: zone, for: me)) }
    }

    private func finish(_ completed: Errand) {
        // A new invitation can arrive while iCloud is finishing the first one.
        if errand == completed { errand = nil }
    }

    private func session(in zone: any PartyZone, for me: MemberID) -> PartySession {
        PartySession(me: me, zone: zone, location: background, time: time)
    }
}
