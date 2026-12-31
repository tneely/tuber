import SwiftUI
import TuberKit

/// Everything about the party that isn't a ride, and the way to other parties.
struct PartyView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppAppearance.self) private var appearance
    @Environment(\.dismiss) private var dismiss
    let parties: Parties
    /// Stays the one this opened with, so that a name meant for one party can't end up on another.
    @State private var session: PartySession
    @State private var partyName: String
    @State private var name = ""
    @State private var isLeaving = false
    @State private var hasLeft = false

    init(parties: Parties) {
        self.parties = parties
        session = parties.current
        partyName = parties.current.party.name ?? ""
    }

    /// Whether this person is in the middle of something that has to end first.
    private var isBusy: Bool { parties.pinned != nil || session.phase.ride != nil }

    var body: some View {
        NavigationStack {
            TuberList {
                Section {
                    HStack(alignment: .firstTextBaseline) {
                        TextField("Name this party", text: $partyName, axis: .vertical)
                            .font(TuberStyle.title)
                            .lineLimit(1...3)
                        Image(systemName: "pencil").foregroundStyle(.tint).accessibilityHidden(true)
                    }
                }
                Section {
                    LabeledContent {
                        TextField("Your first name", text: $name)
                            .textContentType(.givenName)
                            .submitLabel(.done)
                    } label: {
                        Label("You", systemImage: "person.crop.circle.fill")
                    }
                    ForEach(session.others) {
                        Label($0.name, systemImage: "person.crop.circle")
                    }
                    if session.isOwner {
                        NavigationLink {
                            Page {
                                InvitationCode(session: session)
                            } actions: {}
                            .navigationTitle("Add someone")
                            .navigationBarTitleDisplayMode(.inline)
                        } label: {
                            Label("Add someone", systemImage: "qrcode")
                        }
                    }
                } header: {
                    Text("People")
                } footer: {
                    if !session.isOwner { Text("Whoever started this party can add people to it.") }
                }
                Section {
                    NavigationLink {
                        WalletView(session: session)
                    } label: {
                        Label(session.party.currency.title, systemImage: session.party.currency.symbol).badge(session.balance)
                    }
                    NavigationLink {
                        HistoryView(session: session)
                    } label: {
                        Label("Rides", systemImage: "car").badge(session.party.trips.count)
                    }
                }
                OtherParties(parties: parties, session: session)
                Section {
                    NavigationLink {
                        AppearanceView()
                    } label: {
                        LabeledContent {
                            Text(appearance.theme.title)
                        } label: {
                            Label("Appearance", systemImage: "paintpalette")
                        }
                    }
                    Link(destination: URL(string: "https://github.com/tneely/tuber/blob/main/PRIVACY.md")!) {
                        Label("Privacy policy", systemImage: "hand.raised")
                    }
                }
                Section {
                    Button(leaveTitle, role: .destructive) { isLeaving = true }
                        .disabled(isBusy)
                        .confirmationDialog(leaveTitle, isPresented: $isLeaving) {
                            Button(leaveTitle, role: .destructive) {
                                hasLeft = true
                                Task { await model.leave(session) }
                            }
                        } message: {
                            Text(leaveConsequence)
                        }
                } footer: {
                    if isBusy { Text("Finish your ride first.") }
                }
            }
            .navigationTitle("Party")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { name = model.name ?? "" }
        // iCloud may only now have saved the name from last time.
        .onChange(of: model.name) { old, new in if name == old { name = new ?? "" } }
        // Someone else may name the party while this is open. Only a name that was typed here may replace theirs.
        .onChange(of: session.party.name) { old, new in if partyName == old ?? "" { partyName = new ?? "" } }
        .onDisappear(perform: rename)
    }

    private func rename() {
        let (newName, newPartyName) = (name.trimmed(), partyName.trimmed())
        Task {
            await model.attempt {
                if let newName, newName != model.name { try await model.rename(to: newName) }
                if !hasLeft, newPartyName != session.party.name { try await session.rename(to: newPartyName ?? "") }
            }
        }
    }

    private var leaveTitle: LocalizedStringKey { session.isOwner ? "End party" : "Leave party" }

    private var leaveConsequence: LocalizedStringKey {
        guard session.isOwner else { return "You can scan the code again to come back." }
        return session.hasRideUnderway
            ? "Someone is in the middle of a ride, which ends along with the party."
            : "You started this party, so it ends for everyone."
    }
}

/// Turns to another party, or gets into a new one.
private struct OtherParties: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let parties: Parties
    let session: PartySession
    @State private var newName = ""
    @State private var isNaming = false
    @State private var isScanning = false

    var body: some View {
        Section("Parties") {
            if parties.all.count > 1 {
                ForEach(parties.all) { party in
                    Button {
                        model.show(party.id)
                        dismiss()
                    } label: {
                        row(for: party)
                    }
                }
            }
            // Each presents its own, because whatever a section presents comes up once for every row.
            Button("Start a party", systemImage: "plus") { isNaming = true }
                .alert("Start a party", isPresented: $isNaming) {
                    TextField("Name", text: $newName)
                    Button("Cancel", role: .cancel) {}
                    Button("Start") {
                        dismiss()
                        Task { await model.startParty(named: newName) }
                    }
                    .disabled(newName.trimmed() == nil)
                }
            Button("Join a party", systemImage: "qrcode.viewfinder") { isScanning = true }
                .sheet(isPresented: $isScanning) {
                    ScannerView { url in
                        dismiss()
                        Task { await model.open(url) }
                    }
                }
        }
        .disabled(parties.pinned != nil)
    }

    private func row(for party: PartySession) -> some View {
        LabeledContent {
            if party === session {
                Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
            } else if let ask = party.phase.asks.first {
                Text(party.party.question(ask))
            }
        } label: {
            Text(party.title).foregroundStyle(Color.primary)
        }
        .accessibilityAddTraits(party === session ? .isSelected : [])
    }
}
