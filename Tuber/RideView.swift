import SwiftUI
import TuberKit

struct RideView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let session: PartySession
    @State private var alerts = AlertPermission()
    @State private var isShowingParty = false

    var body: some View {
        RideMap(session: session)
            .overlay(alignment: .topTrailing) {
                Button("Party", systemImage: "person.2.fill") { isShowingParty = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .padding()
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 12) {
                    warnings
                    RideCard(session: session, hearsAlerts: !alerts.isDenied)
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .sheet(isPresented: $isShowingParty) {
                // Passed on explicitly, because the sheet outlives this view when the party ends.
                PartyView(session: session).environment(model)
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                // One question at a time.
                await alerts.request()
                model.location.start()
            }
    }

    @ViewBuilder private var warnings: some View {
        if let trouble = session.trouble {
            Warning { Label(trouble.localizedDescription, systemImage: "icloud.slash").font(.subheadline) }
        }
        if alerts.isDenied {
            Warning { SettingsPrompt(title: "You won’t hear when someone needs a ride or is on the way", symbol: "bell.slash") }
        }
        if model.location.isDenied {
            Warning { SettingsPrompt(title: "Nobody can see where to find you", symbol: "location.slash") }
        }
    }
}

private struct Warning<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .glassEffect(in: .rect(cornerRadius: 24))
    }
}
