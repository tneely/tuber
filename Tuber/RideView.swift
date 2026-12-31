import SwiftUI
import TuberKit

struct RideView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let session: PartySession
    let parties: Parties
    let showParties: () -> Void
    @State private var alerts = AlertPermission()

    var body: some View {
        RideMap(session: session)
            .overlay(alignment: .topLeading) {
                // Leaves room for the map's own button.
                PartyButton(title: session.title, action: showParties).padding().padding(.trailing, 56)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 12) {
                    warnings
                    ForEach(parties.asking) { OtherPartyNotice(session: $0) }
                    RideCard(session: session, hearsAlerts: !alerts.isDenied)
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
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
            Notice { Label(trouble.localizedDescription, systemImage: "icloud.slash").font(.subheadline) }
        }
        if alerts.isDenied {
            Notice { SettingsPrompt(title: "You won’t hear when someone needs a ride or is on the way", symbol: "bell.slash") }
        }
        if model.location.isDenied {
            Notice { SettingsPrompt(title: "Nobody can see where to find you", symbol: "location.slash") }
        }
    }
}

/// Which party is on screen, and the way to everything else.
struct PartyButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).fontWeight(.semibold).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .tint(.primary)
        .accessibilityHint("Shows your parties")
    }
}

/// Someone asking in a party that isn't on screen.
private struct OtherPartyNotice: View {
    @Environment(AppModel.self) private var model
    let session: PartySession

    var body: some View {
        Button {
            model.show(session.id)
        } label: {
            Notice {
                HStack {
                    VStack(alignment: .leading) {
                        if let ask = session.phase.asks.first { Text(session.party.question(ask)).fontWeight(.medium) }
                        Text(session.title).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tint)
                }
                .font(.subheadline)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct Notice<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .glassEffect(in: .rect(cornerRadius: 24))
    }
}
