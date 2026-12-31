import SwiftUI
import TuberKit

/// The question about money that can be settled right on the map, once there is no ride to deal with.
struct WalletCard: View {
    let session: PartySession
    @AppStorage("skippedTrip") private var skippedTrip = ""

    var body: some View {
        if case .free(let asks) = session.phase, asks.isEmpty {
            if let trip = session.unpaidTrip, trip.id.uuidString != skippedTrip {
                PayCard(session: session, trip: trip) { skippedTrip = trip.id.uuidString }
                Divider()
            } else if let favor = session.openFavors.first(where: session.isAsked) {
                FavorCard(session: session, favor: favor)
                Divider()
            }
        }
    }
}

struct PayCard: View {
    @Environment(AppModel.self) private var model
    let session: PartySession
    let trip: Trip
    /// Offers a way around the question, if there is one.
    var skip: (() -> Void)?
    @State private var isChoosing = false
    @State private var otherAmount = ""

    private var currency: Currency { session.party.currency }
    private var driver: String { session.party.name(of: trip.driver) }

    private var pickup: String {
        let date = trip.pickedUpAt
        guard Calendar.current.isDateInToday(date) else { return "on \(date.formatted(date: .abbreviated, time: .omitted))" }
        return "at \(date.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Headline(title: "How many \(currency.plural) was that ride worth?") {
                Text("\(driver) picked you up \(pickup).")
            }
            ButtonRow {
                ForEach([5, 10, 20], id: \.self) { amount in
                    ActionButton(title: "\(amount)", appearance: .secondary) { try await session.pay(amount, for: trip) }
                        .accessibilityLabel("Pay \(currency.describe(amount))")
                }
            }
            ButtonRow {
                if let skip { quietButton("Not now", action: skip) }
                quietButton("Other amount") { isChoosing = true }
            }
        }
        .alert("Pay \(driver)", isPresented: $isChoosing) {
            TextField(currency.title, text: $otherAmount).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            Button("Pay") {
                guard let amount = Int(typed: otherAmount) else { return }
                Task { await model.attempt { try await session.pay(amount, for: trip) } }
            }
            .disabled(!Payment.range.contains(Int(typed: otherAmount) ?? 0))
        } message: {
            Text("Up to \(currency.describe(Payment.range.upperBound)). It doesn’t cost you anything.")
        }
    }

    private func quietButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
        }
        .modifier(ActionAppearance.quiet)
    }
}

/// Someone wants to spend what they have earned.
struct FavorCard: View {
    let session: PartySession
    let favor: Favor

    var body: some View {
        let asker = session.party.name(of: favor.asker)
        VStack(alignment: .leading, spacing: 16) {
            Headline(title: "\(asker) is cashing in \(session.party.currency.describe(favor.price))", note: favor.text) {}
            ButtonRow {
                ActionButton(title: "Not this time", appearance: .secondary) { try await session.take(.decline, on: favor) }
                ActionButton(title: "Deal") { try await session.take(.promise, on: favor) }
            }
        }
    }
}

extension Int {
    /// Reads whichever digits this person's keyboard has.
    init?(typed text: String) {
        guard let number = try? Int(text, format: .number) else { return nil }
        self = number
    }
}
