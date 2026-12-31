import MapKit
import SwiftUI
import TuberKit

/// Where the people in a ride are. Keeps them clear of `header`, which floats at the top.
struct RideMap<Header: View>: View {
    private struct Pin: Identifiable {
        let id: MemberID
        let isDriver: Bool
        let position: Position
    }

    @Environment(AppModel.self) private var model
    @Environment(AppAppearance.self) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let session: PartySession
    @ViewBuilder let header: Header
    /// Not the user's location: MapKit would keep following it, and take the card's next change of height for someone moving the map.
    @State private var camera = MapCameraPosition.automatic

    var body: some View {
        Map(position: $camera) {
            UserAnnotation()
            let primary = appearance.theme.primary
            ForEach(pins) { pin in
                Annotation(session.party.name(of: pin.id), coordinate: pin.position.coordinate) {
                    Group {
                        if pin.isDriver {
                            TuberCar().frame(width: 27).foregroundStyle(TuberStyle.onPrimary)
                        } else {
                            // The circle doesn't grow with the text size, so neither can this.
                            Image(systemName: "figure.wave").font(.system(size: 17, weight: .semibold)).foregroundStyle(primary)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .background(pin.isDriver ? primary : TuberStyle.onPrimary, in: .circle)
                    .overlay { Circle().strokeBorder(TuberStyle.onPrimary, lineWidth: 2) }
                    .shadow(color: .black.opacity(0.24), radius: 4, y: 2)
                }
            }
        }
        .mapStyle(.standard(emphasis: .muted))
        .mapControlVisibility(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 8) {
                header
                Spacer(minLength: 0)
                if camera.positionedByUser {
                    Button("Show everyone", systemImage: "scope", action: showEveryone)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .controlSize(.large)
                }
            }
            .padding()
        }
        .onChange(of: pins.map(\.id), initial: true) { showEveryone() }
        // Not the positions themselves, which are as good as new every few seconds even if nobody moves.
        .onChange(of: positions.map { [$0.latitude, $0.longitude] }) {
            if !camera.positionedByUser { showEveryone() }
        }
    }

    private var pins: [Pin] {
        let people: [(MemberID, Bool, Ride)] = switch session.phase {
        case .free(let asks), .waiting(_, let asks): asks.map { ($0.asker, $0.kind == .offer, $0) }
        case .riding(let ride, let driver): [(driver, true, ride)]
        case .driving(let ride, let rider): [(rider, false, ride)]
        }
        return people.compactMap { member, isDriver, ride in
            session.party.position(of: member, during: ride).map { Pin(id: member, isDriver: isDriver, position: $0) }
        }
    }

    private var positions: [Position] {
        pins.map(\.position) + [model.location.latest].compactMap { $0 }
    }

    private func showEveryone() {
        guard let anyone = positions.first else { return camera = .automatic }
        let points = positions.map { MKMapRect(origin: MKMapPoint($0.coordinate), size: MKMapSize()) }
        let bounds = points.reduce(MKMapRect.null) { $0.union($1) }
        let block = 200 * MKMapPointsPerMeterAtLatitude(anyone.latitude)
        // Someone on their own gets to see the neighborhood.
        let margin = pins.isEmpty ? 6 * block : max(bounds.width, bounds.height) / 2 + block
        withAnimation(reduceMotion ? nil : .default) { camera = .rect(bounds.insetBy(dx: -margin, dy: -margin)) }
    }
}
