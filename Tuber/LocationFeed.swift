import CoreLocation
import Observation
import TuberKit

/// Follows this phone's location while Tuber is open, and in the background during a ride.
@Observable
final class LocationFeed: LocationSource {
    private static let wasFollowingRide = "wasFollowingRide"

    private(set) var latest: Position?
    private(set) var isDenied = false
    private var permission: CLServiceSession?
    private var background: CLBackgroundActivitySession?

    init() {
        // If iOS stopped Tuber during a ride, the session only resumes when recreated right at launch.
        guard UserDefaults.standard.bool(forKey: Self.wasFollowingRide) else { return }
        runsInBackground = true
        start()
    }

    var runsInBackground: Bool {
        get { background != nil }
        set {
            guard newValue != runsInBackground else { return }
            UserDefaults.standard.set(newValue, forKey: Self.wasFollowingRide)
            background?.invalidate()
            background = newValue ? CLBackgroundActivitySession() : nil
        }
    }

    func start() {
        guard permission == nil else { return }
        permission = CLServiceSession(authorization: .whenInUse)
        Task {
            while true {
                try? await followUpdates()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func followUpdates() async throws {
        for try await update in CLLocationUpdate.liveUpdates() {
            isDenied = update.isDenied
            if isDenied {
                latest = nil
            } else if let location = update.location {
                let coordinate = location.coordinate
                latest = Position(latitude: coordinate.latitude, longitude: coordinate.longitude, date: location.timestamp)
            }
            latest?.isStationary = update.stationary
        }
    }
}

extension CLLocationUpdate {
    /// An approximate location counts as none, because it can be miles off.
    fileprivate var isDenied: Bool {
        authorizationDenied || authorizationDeniedGlobally || authorizationRestricted || accuracyLimited
    }
}
