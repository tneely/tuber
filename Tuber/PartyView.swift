import SwiftUI
import TuberKit

/// Everything about the party that isn't a ride, and the way to other parties.
struct PartyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let parties: Parties
    /// Stays the one this opened with, so that a name meant for one party can't end up on another.
    @State private var session: PartySession
    @State private var partyName: String
    @State private var name = ""
    @State private var isLeaving = false

    init(parties: Parties) {
        self.parties = parties
        session = parties.current
        partyName = parties.current.party.name ?? ""
    }

    /// Whether this person is in the middle of something that has to end first.
    private var isBusy: Bool { parties.pinned != nil || session.phase.ride != nil }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Name this party", text: $partyName).font(.title2.bold()).submitLabel(.done)
                        Image(systemName: "pencil").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    LabeledContent {
                        TextField("Your first name", text: $name)
                            .textContentType(.givenName)
                            .submitLabel(.done)
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Label("You", systemImage: "person.crop.circle.fill")
                    }
                    ForEach(session.others) { Label($0.name, systemImage: "person.crop.circle") }
                    if session.isOwner {
                        NavigationLink {
                            InvitationCode(session: session).navigationTitle("Add someone")
                        } label: {
                            Label("Add someone", systemImage: "qrcode")
                        }
                    }
                } footer: {
                    if !session.isOwner { Text("Whoever started this party can add people to it.") }
                }
                Section {
                    NavigationLink {
                        HistoryView(session: session)
                    } label: {
                        Label("Rides", systemImage: "car").badge(session.party.history.count)
                    }
                }
                OtherParties(parties: parties, session: session)
                Section {
                    Button(leaveTitle, role: .destructive) { isLeaving = true }.disabled(isBusy)
                } footer: {
                    if isBusy { Text("Finish your ride first.") }
                }
            }
            .navigationTitle("Party")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .onAppear { name = model.name ?? "" }
        // iCloud may only now have saved the name from last time.
        .onChange(of: model.name) { old, new in if name == old { name = new ?? "" } }
        .onDisappear(perform: rename)
        .confirmationDialog(leaveTitle, isPresented: $isLeaving) {
            Button(leaveTitle, role: .destructive) {
                Task { await model.leave(session) }
            }
        } message: {
            Text(session.isOwner ? "You started this party, so it ends for everyone." : "You can scan the code again to come back.")
        }
    }

    private func rename() {
        let newName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let newPartyName = partyName.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            await model.attempt {
                if !newName.isEmpty, newName != model.name { try await model.rename(to: newName) }
                if newPartyName != session.party.name ?? "" { try await session.rename(to: newPartyName) }
            }
        }
    }

    private var leaveTitle: LocalizedStringKey { session.isOwner ? "End party" : "Leave party" }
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
            Button("Start a party", systemImage: "plus") { isNaming = true }
            Button("Join a party", systemImage: "qrcode.viewfinder") { isScanning = true }
        }
        .disabled(parties.pinned != nil)
        .alert("Start a party", isPresented: $isNaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Start") {
                dismiss()
                Task { await model.startParty(named: newName) }
            }
            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .sheet(isPresented: $isScanning) {
            ScannerView { url in
                dismiss()
                Task { await model.open(url) }
            }
        }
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
