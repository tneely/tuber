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
    var problem: Binding<(any Error)?>?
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
        @Bindable var model = model
        let payProblem = problem ?? $model.problem
        VStack(alignment: .leading, spacing: 16) {
            Headline(title: "How many \(currency.plural) was that ride worth?") {
                Text("\(driver) picked you up \(pickup).")
            }
            ButtonRow {
                ForEach([5, 10, 20], id: \.self) { amount in
                    ActionButton(title: "\(amount)", appearance: .secondary, problem: payProblem) {
                        try await session.pay(amount, for: trip)
                    }
                    .accessibilityLabel("Pay \(currency.describe(amount))")
                }
            }
            ButtonRow {
                if let skip { Button("Not now", action: skip) }
                Button("Other amount") { isChoosing = true }
            }
            .modifier(ActionAppearance.quiet)
        }
        .alert("Pay \(driver)", isPresented: $isChoosing) {
            TextField(currency.title, text: $otherAmount).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            Button("Pay") {
                guard let amount = Int(typed: otherAmount) else { return }
                payProblem.wrappedValue = nil
                Task {
                    do {
                        try await session.pay(amount, for: trip)
                    } catch {
                        payProblem.wrappedValue = error
                    }
                }
            }
            .disabled(!Payment.range.contains(Int(typed: otherAmount) ?? 0))
        } message: {
            Text("Up to \(currency.describe(Payment.range.upperBound)). It doesn’t cost you anything.")
        }
    }
}

/// Someone wants to spend what they have earned, and is waiting for an answer.
struct FavorCard: View {
    let session: PartySession
    let favor: Favor

    var body: some View {
        let price = session.party.currency.describe(favor.price)
        VStack(alignment: .leading, spacing: 16) {
            if session.isAsked(for: favor) {
                Headline(title: "\(session.party.name(of: favor.asker)) is cashing in \(price)", note: favor.text) {}
                ButtonRow {
                    button("Not this time", .decline, appearance: .secondary)
                    button("Deal", .promise)
                }
            } else {
                Headline(title: "Asking \(session.party.name(of: favor.helper))…", note: favor.text) { Text("For \(price)") }
                button("Never mind", .withdraw, appearance: .secondary)
            }
        }
    }

    private func button(_ title: LocalizedStringKey, _ action: Favor.Action, appearance: ActionAppearance = .primary) -> some View {
        ActionButton(title: title, appearance: appearance) { try await session.take(action, on: favor) }
    }
}

extension Int {
    /// Reads whichever digits this person's keyboard has.
    init?(typed text: String) {
        guard let number = try? Int(text, format: .number) else { return nil }
        self = number
    }
}
