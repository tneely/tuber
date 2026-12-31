import SwiftUI
import TuberKit

/// Who has given whom rides, and how long the pickups took.
struct HistoryView: View {
    let session: PartySession

    private var party: Party { session.party }

    var body: some View {
        List {
            let trips = party.history
            if let typicalPickupTime = party.typicalPickupTime {
                Section {
                    HStack {
                        Figure(value: trips.count.formatted(), label: trips.count == 1 ? "ride" : "rides")
                        Figure(value: typicalPickupTime.inMinutes, label: "typical pickup")
                    }
                }
                Section("People") {
                    let tallies = party.tallies
                    let most = tallies.map(\.given).max() ?? 0
                    ForEach(tallies) { TallyRow(tally: $0, most: most) }
                }
                Section("History") {
                    ForEach(trips) { trip in
                        LabeledContent {
                            Text(trip.pickupTime.inMinutes)
                        } label: {
                            Text("\(party.name(of: trip.driver)) picked up \(party.name(of: trip.rider))")
                            Text(trip.pickedUpAt.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                }
            }
        }
        .monospacedDigit()
        .overlay {
            if party.history.isEmpty {
                ContentUnavailableView("No rides yet", systemImage: "car", description: Text("Every pickup ends up here."))
            }
        }
        .navigationTitle("Rides")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct Figure: View {
    let value: String
    let label: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading) {
            Text(value).font(.title.bold())
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The bar compares how much everyone drives.
private struct TallyRow: View {
    let tally: Tally
    let most: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(tally.member.name, value: "\(tally.given) given · \(tally.taken) taken")
            Capsule()
                .fill(.fill.tertiary)
                .overlay {
                    GeometryReader { track in
                        Capsule().fill(.tint).frame(width: track.size.width * Double(tally.given) / Double(max(most, 1)))
                    }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
    }
}
