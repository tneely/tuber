import SwiftUI
import TuberKit

/// Who has given whom rides, and how long the pickups took.
struct HistoryView: View {
    let session: PartySession
    @State private var unpaid: Trip?

    private var party: Party { session.party }

    var body: some View {
        List {
            let trips = party.history
            if let typicalPickupTime = party.typicalPickupTime {
                Section {
                    HistorySummary(count: trips.count, time: typicalPickupTime)
                        .listRowBackground(TuberStyle.panel)
                }
                Section("People") {
                    let tallies = party.tallies
                    let most = tallies.map(\.given).max() ?? 0
                    ForEach(tallies) {
                        TallyRow(tally: $0, most: most).listRowBackground(TuberStyle.panel)
                    }
                }
                Section("History") {
                    ForEach(trips) { trip in
                        LabeledContent {
                            VStack(alignment: .trailing) {
                                Text(trip.pickupTime.inMinutes)
                                if let payment = party.payment(for: trip) {
                                    Text(party.currency.describe(payment.amount)).font(.subheadline)
                                } else if session.canPay(for: trip) {
                                    Button("Pay") { unpaid = trip }.buttonStyle(.borderless).fontWeight(.semibold)
                                }
                            }
                        } label: {
                            Text("\(party.name(of: trip.driver)) picked up \(party.name(of: trip.rider))")
                            Text(trip.pickedUpAt.formatted(date: .abbreviated, time: .shortened))
                        }
                        .listRowBackground(TuberStyle.panel)
                    }
                }
            }
        }
        .tuberList()
        .monospacedDigit()
        .overlay {
            if party.history.isEmpty {
                ContentUnavailableView {
                    VStack(spacing: 12) {
                        TuberCar().frame(width: 82).foregroundStyle(.tint)
                        Text("No rides yet").font(TuberStyle.title)
                    }
                } description: {
                    Text("Every pickup ends up here.").foregroundStyle(TuberStyle.muted)
                }
            }
        }
        .sheet(item: $unpaid) { trip in
            PayCard(session: session, trip: trip)
                .padding(24)
                .presentationDetents([.medium])
                .presentationBackground(TuberStyle.panel)
                .onChange(of: session.canPay(for: trip)) { unpaid = nil }
        }
        .navigationTitle("Rides")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct HistorySummary: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let count: Int
    let time: TimeInterval

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        layout {
            Figure(value: count.formatted(), label: count == 1 ? "ride" : "rides")
            Figure(value: time.inMinutes, label: "typical pickup")
        }
        .padding(.vertical, 8)
    }
}

private struct Figure: View {
    let value: String
    let label: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading) {
            Text(value).font(TuberStyle.title).foregroundStyle(.tint)
            Text(label).font(.subheadline).foregroundStyle(TuberStyle.muted)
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
                .fill(TuberStyle.field)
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
