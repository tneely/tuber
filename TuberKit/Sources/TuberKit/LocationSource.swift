import Foundation

/// This phone's GPS.
@MainActor
public protocol LocationSource: AnyObject {
    var latest: Position? { get }
    var isDenied: Bool { get }
    /// Keeps positions coming, and Tuber running, while something else is on screen.
    var runsInBackground: Bool { get set }
    /// Asks for permission if needed. Safe to call again.
    func start()
}

/// Follows this phone in the background for as long as any of its parties needs to know where it is.
@MainActor
final class BackgroundLocation {
    private let source: any LocationSource
    private var parties: Set<PartyID> = []
    /// Whether there are parties that may need it but haven't loaded. Stopping too soon would leave them no chance to.
    private var isLoading = true

    init(source: any LocationSource) {
        self.source = source
    }

    var latest: Position? { source.latest }
    var isDenied: Bool { source.isDenied }

    func setNeeded(_ isNeeded: Bool, by party: PartyID) {
        if isNeeded { parties.insert(party) } else { parties.remove(party) }
        update()
    }

    func beginLoading() {
        isLoading = true
    }

    func finishLoading(_ loaded: [PartyID]) {
        parties.formIntersection(loaded)
        isLoading = false
        update()
    }

    private func update() {
        if !parties.isEmpty { source.runsInBackground = true } else if !isLoading { source.runsInBackground = false }
    }
}
