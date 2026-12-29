import MapKit
import SwiftUI
import TuberKit

/// What's going on, and what to do about it.
struct RideCard: View {
    @Environment(AppModel.self) private var model
    let session: PartySession
    let hearsAlerts: Bool

    private var party: Party { session.party }
    private var here: Position? { model.location.latest }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(session.phase.requests) { request($0) }
            switch session.phase {
            case .free(let requests):
                if requests.isEmpty {
                    ActionButton(title: "Request a ride") { try await session.requestRide() }.buttonStyle(.borderedProminent)
                }
            case .waiting(let ride, let requests):
                if !requests.isEmpty { Divider() }
                waiting(ride)
            case .riding(let ride, let driver): riding(ride, driver: driver)
            case .driving(let ride): driving(ride)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .glassEffect(in: .rect(cornerRadius: 32))
        .animation(.snappy, value: session.phase)
        // One thing at a time, or tapping fast could promise two people a ride.
        .disabled(session.isChangingRide)
    }

    @ViewBuilder private func request(_ ride: Ride) -> some View {
        let rider = party.name(of: ride.rider)
        Headline(title: "\(rider) needs a ride") {
            TravelTime(who: rider, from: here, to: party.position(of: ride.rider, during: ride))
        }
        ButtonRow {
            button("Can’t", .decline, ride).buttonStyle(.bordered)
            button("Accept", .accept, ride).buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder private func waiting(_ ride: Ride) -> some View {
        let undecided = session.others.filter { ride.isOpen(to: $0.id) }
        if undecided.isEmpty {
            let names = session.others.map(\.name).formatted(.list(type: .and))
            Headline(title: names.isEmpty ? "Nobody’s left to ask" : "\(names) can’t make it") {
                Text("You’ll have to find another way this time.")
            }
            button("OK", .cancel, ride).buttonStyle(.borderedProminent)
        } else {
            let names = undecided.map(\.name).formatted(.list(type: .and))
            Headline(title: "Asking \(names)…") {
                Text(hearsAlerts ? "You’ll get an alert when someone answers." : "Keep Tuber open to see who answers.")
            }
            button("Never mind", .cancel, ride).buttonStyle(.bordered)
        }
    }

    @ViewBuilder private func riding(_ ride: Ride, driver: MemberID) -> some View {
        let name = party.name(of: driver)
        let car = party.position(of: driver, during: ride)
        Headline(title: "\(name) is on the way") {
            TravelTime(who: name, from: car, to: here)
            if let car { LastSeen(position: car) }
        }
        ButtonRow {
            button("Cancel ride", .cancel, ride).buttonStyle(.bordered)
            button("I’m in the car", .pickUp, ride).buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder private func driving(_ ride: Ride) -> some View {
        let rider = party.name(of: ride.rider)
        let pickup = party.position(of: ride.rider, during: ride)
        Headline(title: "Picking up \(rider)") {
            TravelTime(who: rider, from: here, to: pickup)
            if let pickup { LastSeen(position: pickup) }
        }
        ButtonRow {
            ActionButton(title: "Directions") { pickup?.openDirections(to: rider) }.buttonStyle(.bordered).disabled(pickup == nil)
            button("Picked up", .pickUp, ride).buttonStyle(.borderedProminent)
        }
        button("I can’t make it", .decline, ride).buttonStyle(.plain).foregroundStyle(.secondary)
    }

    private func button(_ title: LocalizedStringKey, _ action: Ride.Action, _ ride: Ride) -> some View {
        ActionButton(title: title) { try await session.take(action, on: ride) }
    }
}

private struct Headline<Detail: View>: View {
    let title: String
    @ViewBuilder let detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.bold())
            detail.foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Position {
    fileprivate func openDirections(to name: String) {
        let item = mapItem
        item.name = name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }
}
