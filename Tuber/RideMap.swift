import MapKit
import SwiftUI
import TuberKit

/// Where the people in a ride are.
struct RideMap: View {
    private struct Pin: Identifiable {
        let id: MemberID
        let symbol: String
        let position: Position
    }

    @Environment(AppModel.self) private var model
    let session: PartySession
    /// Not the user's location: MapKit would keep following it, and take the card's next change of height for someone moving the map.
    @State private var camera = MapCameraPosition.automatic

    var body: some View {
        Map(position: $camera) {
            UserAnnotation()
            ForEach(pins) { pin in
                Annotation(session.party.name(of: pin.id), coordinate: pin.position.coordinate) {
                    Image(systemName: pin.symbol)
                        .font(.system(size: 20))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.tint, in: .circle)
                        .overlay { Circle().stroke(.white, lineWidth: 3) }
                        .shadow(radius: 4)
                }
            }
        }
        .mapControlVisibility(.hidden)
        .overlay(alignment: .topTrailing) {
            if camera.positionedByUser {
                Button("Show everyone", systemImage: "scope", action: showEveryone)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .padding()
            }
        }
        .onChange(of: pins.map(\.id), initial: true) { showEveryone() }
        .onChange(of: positions) {
            if !camera.positionedByUser { showEveryone() }
        }
    }

    private var pins: [Pin] {
        let people: [(MemberID, String, Ride)] = switch session.phase {
        case .free(let asks), .waiting(_, let asks): asks.map { ($0.asker, $0.kind == .request ? "figure.wave" : "car.fill", $0) }
        case .riding(let ride, let driver): [(driver, "car.fill", ride)]
        case .driving(let ride, let rider): [(rider, "figure.wave", ride)]
        }
        return people.compactMap { member, symbol, ride in
            session.party.position(of: member, during: ride).map { Pin(id: member, symbol: symbol, position: $0) }
        }
    }

    private var positions: [Position] {
        pins.map(\.position) + [model.location.latest].compactMap { $0 }
    }

    private func showEveryone() {
        guard !pins.isEmpty else { return camera = .userLocation(fallback: .automatic) }
        let points = positions.map { MKMapRect(origin: MKMapPoint($0.coordinate), size: MKMapSize()) }
        let bounds = points.reduce(MKMapRect.null) { $0.union($1) }
        let block = 200 * MKMapPointsPerMeterAtLatitude(positions[0].latitude)
        let margin = max(bounds.width, bounds.height) / 4 + block
        withAnimation { camera = .rect(bounds.insetBy(dx: -margin, dy: -margin)) }
    }
}
