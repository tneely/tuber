import SwiftUI
import TuberKit

/// What everyone has earned, and the way to spend it.
struct WalletView: View {
    let session: PartySession
    @State private var isCashingIn = false

    private var party: Party { session.party }
    private var currency: Currency { party.currency }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading) {
                        Text(session.balance.formatted())
                            .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                            .foregroundStyle(.tint)
                        Text("\(session.balance == 1 ? currency.singular : currency.plural) to spend").foregroundStyle(TuberStyle.muted)
                    }
                    .accessibilityElement(children: .combine)
                    Button {
                        isCashingIn = true
                    } label: {
                        Text("Cash in").frame(maxWidth: .infinity)
                    }
                    .modifier(ActionAppearance.primary)
                    .disabled(session.balance < 1 || session.others.isEmpty)
                }
                .padding(.vertical, 8)
                .listRowBackground(TuberStyle.panel)
            } footer: {
                if session.balance < 1 { Text("Give someone a ride, and they can pay you in \(currency.plural).") }
            }
            if !session.openFavors.isEmpty {
                Section("Waiting for an answer") {
                    ForEach(session.openFavors) { favor in
                        Group {
                            if session.isAsked(for: favor) {
                                FavorCard(session: session, favor: favor)
                            } else {
                                OwnFavorRow(session: session, favor: favor)
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(TuberStyle.panel)
                    }
                }
            }
            Section("People") {
                ForEach(party.balances) {
                    LabeledContent($0.member.name, value: $0.amount.formatted()).listRowBackground(TuberStyle.panel)
                }
            }
            if !party.entries.isEmpty {
                Section("History") {
                    ForEach(party.entries) { EntryRow(session: session, entry: $0).listRowBackground(TuberStyle.panel) }
                }
            }
            Section {
                NavigationLink("Rename \(currency.plural)") { CurrencyForm(session: session) }.listRowBackground(TuberStyle.panel)
            }
        }
        .tuberList()
        .monospacedDigit()
        .navigationTitle(currency.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isCashingIn) { FavorForm(session: session) }
    }
}

private struct OwnFavorRow: View {
    let session: PartySession
    let favor: Favor

    var body: some View {
        LabeledContent {
            ActionButton(title: "Never mind", appearance: .quiet) { try await session.take(.withdraw, on: favor) }.fixedSize()
        } label: {
            Text("“\(favor.text)”")
            Text("\(session.party.name(of: favor.helper)), for \(session.party.currency.describe(favor.price))")
        }
    }
}

private struct EntryRow: View {
    let session: PartySession
    let entry: Entry

    private var party: Party { session.party }

    var body: some View {
        LabeledContent {
            switch entry {
            case .payment(let payment): Text("+\(payment.amount)").foregroundStyle(.tint)
            case .favor(let favor): if favor.isPromised { Text("−\(favor.price)") }
            }
        } label: {
            switch entry {
            case .payment(let payment): Text("\(party.name(of: payment.rider)) paid \(party.name(of: payment.driver))")
            case .favor(let favor):
                let (asker, helper) = (party.name(of: favor.asker), party.name(of: favor.helper))
                let what = session.isPrivy(to: favor) ? "“\(favor.text)”" : "a favor"
                Text(favor.isPromised ? "\(helper) promised \(asker) \(what)" : "\(helper) turned down \(what)")
            }
            Text(entry.date.formatted(date: .abbreviated, time: .shortened))
        }
    }
}

/// What this member wants, from whom, and what it is worth to them.
private struct FavorForm: View {
    @Environment(\.dismiss) private var dismiss
    let session: PartySession
    @State private var text = ""
    @State private var helper: MemberID?
    @State private var amount: String

    init(session: PartySession) {
        self.session = session
        helper = session.others.first?.id
        amount = min(10, session.balance).formatted()
    }

    private var currency: Currency { session.party.currency }
    private var price: Int { Int(typed: amount) ?? 0 }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("A back rub, a home-cooked dinner…", text: $text, axis: .vertical).listRowBackground(TuberStyle.panel)
                    if session.others.count > 1 {
                        Picker("From", selection: $helper) {
                            ForEach(session.others) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .listRowBackground(TuberStyle.panel)
                    }
                    LabeledContent(currency.title) {
                        TextField(currency.title, text: $amount).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    .listRowBackground(TuberStyle.panel)
                } footer: {
                    Text(price > session.balance
                        ? "You only have \(currency.describe(session.balance))."
                        : "You have \(currency.describe(session.balance)). If the answer is no, you keep them.")
                }
            }
            .tuberList()
            .safeAreaInset(edge: .bottom) {
                if let helper {
                    ActionButton(title: "Ask \(session.party.name(of: helper))") {
                        try await session.cashIn(price, for: text, from: helper)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || price < 1 || price > session.balance)
                    .padding()
                }
            }
            .navigationTitle("Cash in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct CurrencyForm: View {
    @Environment(\.dismiss) private var dismiss
    let session: PartySession
    @State private var plural: String
    /// Empty while Tuber's own guess will do.
    @State private var singular: String

    init(session: PartySession) {
        self.session = session
        let currency = session.party.currency
        plural = currency.plural
        singular = currency.singular == Currency(plural: currency.plural)?.singular ? "" : currency.singular
    }

    /// What this comes down to. Without a name, the party goes back to the usual one.
    private var currency: Currency { Currency(plural: plural, singular: singular) ?? .standard }

    var body: some View {
        List {
            Section {
                LabeledContent("Name") { field($plural, prompt: Currency.standard.plural) }.listRowBackground(TuberStyle.panel)
                LabeledContent("Just one") { field($singular, prompt: currency.singular) }.listRowBackground(TuberStyle.panel)
            } footer: {
                Text("\(currency.describe(1)), \(currency.describe(2)). It changes for everyone in this party.")
            }
        }
        .tuberList()
        .safeAreaInset(edge: .bottom) {
            ActionButton(title: "Save") {
                try await session.rename(currency: currency == .standard ? nil : currency)
                dismiss()
            }
            .disabled(currency == session.party.currency)
            .padding()
        }
        .navigationTitle("Rename \(session.party.currency.plural)")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func field(_ text: Binding<String>, prompt: String) -> some View {
        TextField(prompt, text: text)
            .textInputAutocapitalization(.never)
            .submitLabel(.done)
            .multilineTextAlignment(.trailing)
    }
}

extension Currency {
    /// A coin with the first letter on it, if there is one like that.
    var symbol: String {
        let coin = "\(plural.prefix(1).lowercased()).circle"
        return UIImage(systemName: coin) == nil ? "star.circle" : coin
    }
}
