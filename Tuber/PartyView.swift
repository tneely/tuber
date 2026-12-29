import SwiftUI
import TuberKit

struct PartyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: PartySession
    @State private var name = ""
    @State private var isLeaving = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent {
                        TextField("Your first name", text: $name)
                            .textContentType(.givenName)
                            .submitLabel(.done)
                            .onSubmit { dismiss() }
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
                    Button(leaveTitle, role: .destructive) { isLeaving = true }
                        .disabled(session.phase.ride != nil || session.isChangingRide)
                } footer: {
                    if session.phase.ride != nil { Text("Finish your ride first.") }
                }
            }
            .navigationTitle("Your party")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .onAppear { name = model.name ?? "" }
        // iCloud may only now have saved the name from last time.
        .onChange(of: model.name) { old, new in if name == old { name = new ?? "" } }
        .onDisappear(perform: rename)
        .confirmationDialog(leaveTitle, isPresented: $isLeaving) {
            Button(leaveTitle, role: .destructive) {
                Task { await model.leave() }
            }
        } message: {
            Text(session.isOwner ? "You started this party, so it ends for everyone." : "You can scan the code again to come back.")
        }
    }

    private func rename() {
        let newName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != model.name else { return }
        Task { await model.attempt { try await model.rename(to: newName) } }
    }

    private var leaveTitle: LocalizedStringKey { session.isOwner ? "End party" : "Leave party" }
}
