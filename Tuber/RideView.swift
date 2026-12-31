import SwiftUI
import TuberKit

struct RideView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let session: PartySession
    let parties: Parties
    let showParties: () -> Void
    @State private var alerts = AlertPermission()
    @State private var controlsHeight: CGFloat?

    var body: some View {
        GeometryReader { available in
            RideMap(session: session)
                .overlay(alignment: .topLeading) {
                    // Reserves the other side for the map's recenter button.
                    PartyButton(title: session.title, action: showParties)
                        .buttonStyle(.glass)
                        .tint(.primary)
                        .padding()
                        .padding(.trailing, 56)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    ridePanel(maxHeight: available.size.height * 0.72)
                }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            // One question at a time.
            await alerts.request()
            model.location.start()
        }
    }

    private func ridePanel(maxHeight: CGFloat) -> some View {
        ScrollView {
            controls
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .frame(height: min(controlsHeight ?? maxHeight, maxHeight))
        .frame(maxWidth: TuberStyle.contentWidth)
        .background(TuberStyle.panel)
        .clipShape(.rect(cornerRadius: 24))
        .shadow(color: .black.opacity(0.16), radius: 14, y: 5)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var controls: some View {
        let otherAsks = parties.asking
        let hasWarnings = session.trouble != nil || alerts.isDenied || model.location.isDenied
        return VStack(alignment: .leading, spacing: 16) {
            if hasWarnings || !otherAsks.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    warnings
                    ForEach(otherAsks) { OtherPartyNotice(session: $0) }
                }
                Divider()
            }
            WalletCard(session: session)
            RideCard(session: session, hearsAlerts: !alerts.isDenied)
        }
        .padding(18)
    }

    @ViewBuilder private var warnings: some View {
        if let trouble = session.trouble {
            Label(trouble.localizedDescription, systemImage: "icloud.slash")
                .font(.subheadline)
                .foregroundStyle(TuberStyle.muted)
        }
        if alerts.isDenied {
            SettingsPrompt(title: "You won’t hear when someone needs a ride or is on the way", symbol: "bell.slash")
        }
        if model.location.isDenied {
            SettingsPrompt(title: "Nobody can see where to find you", symbol: "location.slash")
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
                Image(systemName: "chevron.down").font(.caption.bold()).accessibilityHidden(true)
            }
            .frame(minHeight: 32)
        }
        .controlSize(.large)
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
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if let ask = session.phase.asks.first { Text(session.party.question(ask)).fontWeight(.semibold) }
                    Text(session.title).foregroundStyle(TuberStyle.muted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").foregroundStyle(.tint).accessibilityHidden(true)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
