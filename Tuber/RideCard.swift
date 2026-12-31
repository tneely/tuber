import MapKit
import SwiftUI
import TuberKit

/// What's going on, and what to do about it.
struct RideCard: View {
    @Environment(AppModel.self) private var model
    let session: PartySession
    let hearsAlerts: Bool
    @State private var note = ""

    private var party: Party { session.party }
    private var here: Position? { model.location.latest }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(session.phase.asks) { ask($0) }
            switch session.phase {
            case .free(let asks): if asks.isEmpty { start }
            case .waiting(let ride, let asks):
                if !asks.isEmpty { Divider() }
                waiting(ride)
            case .riding(let ride, let driver): riding(ride, driver: driver)
            case .driving(let ride, let rider): driving(ride, rider: rider)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .glassEffect(in: .rect(cornerRadius: 32))
        .animation(.snappy, value: session.phase)
        .sensoryFeedback(.success, trigger: session.phase.ride?.hasArrived) { $1 == true }
        // One thing at a time, or tapping fast could promise two people a ride.
        .disabled(session.isChangingRide)
    }

    @ViewBuilder private var start: some View {
        TextField("Add a note", text: $note)
            .submitLabel(.done)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.fill.tertiary, in: .capsule)
        ButtonRow {
            startButton("Offer a ride", .offer).buttonStyle(.bordered)
            startButton("Request a ride", .request).buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder private func ask(_ ride: Ride) -> some View {
        let asker = party.name(of: ride.asker)
        let there = party.position(of: ride.asker, during: ride)
        let isRequest = ride.kind == .request
        Headline(title: party.question(ride), note: ride.note) {
            TravelTime(who: asker, from: isRequest ? here : there, to: isRequest ? there : here)
        }
        ButtonRow {
            backOutButton(isRequest ? "Can’t" : "No thanks", ride).buttonStyle(.bordered)
            button(isRequest ? "Accept" : "Yes, please", .accept, ride)
        }
    }

    @ViewBuilder private func waiting(_ ride: Ride) -> some View {
        let everyone = session.others.map(\.name).formatted(.list(type: .and))
        let undecided = session.others.filter { ride.isOpen(to: $0.id) }.map(\.name)
        let isRequest = ride.kind == .request
        if undecided.isEmpty {
            let refusal = isRequest ? "\(everyone) can’t make it" : "Nobody needs a ride"
            Headline(title: everyone.isEmpty ? "Nobody’s left to ask" : refusal) {
                if isRequest { Text("You’ll have to find another way this time.") }
            }
            backOutButton("OK", ride).buttonStyle(.borderedProminent)
        } else {
            let names = undecided.formatted(.list(type: .and))
            Headline(title: isRequest ? "Asking \(names)…" : "Offering \(names) a ride…", note: ride.note) {
                Text(hearsAlerts ? "You’ll get an alert when someone answers." : "Keep Tuber open to see who answers.")
            }
            backOutButton("Never mind", ride).buttonStyle(.bordered)
        }
    }

    @ViewBuilder private func riding(_ ride: Ride, driver: MemberID) -> some View {
        let name = party.name(of: driver)
        let car = party.position(of: driver, during: ride)
        Headline(title: ride.hasArrived ? "\(name) is here" : "\(name) is on the way", note: ride.note) {
            if ride.hasArrived { Text("Time to head out.") } else { TravelTime(who: name, from: car, to: here) }
            if let car { LastSeen(position: car) }
        }
        ButtonRow {
            backOutButton("Cancel ride", ride).buttonStyle(.bordered)
            button("I’m in the car", .pickUp, ride)
        }
    }

    @ViewBuilder private func driving(_ ride: Ride, rider: MemberID) -> some View {
        let name = party.name(of: rider)
        let pickup = party.position(of: rider, during: ride)
        Headline(title: ride.hasArrived ? "Waiting for \(name)" : "Picking up \(name)", note: ride.note) {
            if ride.hasArrived { Text("\(name) knows that you’re here.") } else { TravelTime(who: name, from: here, to: pickup) }
            if let pickup { LastSeen(position: pickup) }
        }
        ButtonRow {
            ActionButton(title: "Directions") { pickup?.openDirections(to: name) }.buttonStyle(.bordered).disabled(pickup == nil)
            if ride.hasArrived { button("Picked up", .pickUp, ride) } else { button("I’m here", .arrive, ride) }
        }
        backOutButton("I can’t make it", ride).buttonStyle(.plain).foregroundStyle(.secondary)
    }

    private func startButton(_ title: LocalizedStringKey, _ kind: Ride.Kind) -> some View {
        ActionButton(title: title) {
            try await session.ask(kind, note: note)
            note = ""
        }
    }

    private func button(_ title: LocalizedStringKey, _ action: Ride.Action, _ ride: Ride) -> some View {
        ActionButton(title: title) { try await session.take(action, on: ride) }.buttonStyle(.borderedProminent)
    }

    private func backOutButton(_ title: LocalizedStringKey, _ ride: Ride) -> some View {
        ActionButton(title: title) { try await session.backOut(of: ride) }
    }
}

private struct Headline<Detail: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.bold())
            if let note { Text("“\(note)”").padding(.vertical, 2) }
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
