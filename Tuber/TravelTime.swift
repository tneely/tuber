import MapKit
import SwiftUI
import TuberKit

/// How long the driver needs to reach the rider, kept up to date as they move.
struct TravelTime: View {
    @Environment(AppModel.self) private var model
    /// The one of the two who isn't holding this phone.
    let who: String
    let from: Position?
    let to: Position?
    @State private var estimate: TimeInterval?

    var body: some View {
        let route = Route(from: from, to: to)
        Group {
            if let route {
                Text("\(estimate?.inMinutes ?? route.distance) away")
            } else {
                Text("Finding \(model.location.latest == nil ? "you" : who)…")
            }
        }
        .task(id: route?.checkpoint) {
            let latest = await route?.drivingTime()
            guard !Task.isCancelled else { return }
            estimate = latest
        }
    }
}

extension TimeInterval {
    /// Rounded, because nobody counts seconds, but never down to nothing.
    var inMinutes: String {
        Duration.seconds(Swift.max(60, self)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

private struct Route {
    let from: Position
    let to: Position

    init?(from: Position?, to: Position?) {
        guard let from, let to else { return nil }
        self.from = from
        self.to = to
    }

    /// Changes a few times a minute while either of them moves, which is as often as a new estimate is worth asking for.
    var checkpoint: [Int] {
        [from, to].map { Int($0.date.timeIntervalSinceReferenceDate / 20) }
    }

    var distance: String {
        let meters = MKMapPoint(from.coordinate).distance(to: MKMapPoint(to.coordinate))
        return Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
    }

    func drivingTime() async -> TimeInterval? {
        let request = MKDirections.Request()
        request.source = from.mapItem
        request.destination = to.mapItem
        request.transportType = .automobile
        return try? await MKDirections(request: request).calculateETA().expectedTravelTime
    }
}

/// Owns up when a position is old although its phone is on the move, which usually means that it has no signal.
struct LastSeen: View {
    let position: Position

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            if !position.isStationary, context.date.timeIntervalSince(position.date) > 60 {
                Text("Last seen \(position.date.formatted(.relative(presentation: .numeric)))")
            }
        }
    }
}

extension Position {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var mapItem: MKMapItem {
        MKMapItem(location: CLLocation(latitude: latitude, longitude: longitude), address: nil)
    }
}
