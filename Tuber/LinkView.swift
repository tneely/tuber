import CoreImage.CIFilterBuiltins
import SwiftUI
import TuberKit

/// What someone sees until there is another person in their party.
struct LinkView: View {
    @Environment(AppModel.self) private var model
    let session: PartySession
    /// Someone who is in other parties too came here to fill this one, not to join yet another.
    let isOnlyParty: Bool
    let showParties: () -> Void
    @State private var isScanning = false

    var body: some View {
        Page {
            Text("Link your phones")
                .font(TuberStyle.title)
                .accessibilityAddTraits(.isHeader)
            InvitationCode(
                session: session,
                instruction: isOnlyParty ? "Have them scan this code, or scan the one on their phone." : "Have them scan this code."
            )
        } actions: {
            if let trouble = session.trouble {
                Label(trouble.localizedDescription, systemImage: "icloud.slash")
                    .font(.subheadline)
                    .foregroundStyle(TuberStyle.muted)
            }
            if isOnlyParty {
                Button {
                    isScanning = true
                } label: {
                    Label("Scan their code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
                }
                .modifier(ActionAppearance.primary)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            PartyButton(title: session.title, action: showParties)
                .buttonStyle(.bordered)
                .frame(maxWidth: TuberStyle.contentWidth, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(TuberStyle.canvas)
        }
        .sheet(isPresented: $isScanning) {
            ScannerView { url in
                isScanning = false
                Task { await model.open(url) }
            }
        }
        // The first request can come in as soon as the phones are linked, even if this one is back in a pocket by then.
        .task { await AlertPermission().request() }
    }
}

/// A QR code that lets people into the party.
struct InvitationCode: View {
    @Environment(AppAppearance.self) private var appearance
    let session: PartySession
    var instruction: LocalizedStringKey = "Have them scan this code."
    @State private var link: URL?
    @State private var hasFailed = false

    var body: some View {
        VStack(spacing: 20) {
            Text(instruction)
                .foregroundStyle(TuberStyle.muted)
                .multilineTextAlignment(.center)
            code
        }
        .task { hasFailed = (try? await load()) == nil }
    }

    private var code: some View {
        Color.white
            .aspectRatio(1, contentMode: .fit)
            .overlay { codeContent }
            .frame(maxWidth: 228)
            .padding(20)
            .background(.white, in: .rect(cornerRadius: 24))
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(appearance.theme.primary, lineWidth: 3) }
            .environment(\.colorScheme, .light)
    }

    @ViewBuilder private var codeContent: some View {
        if let link {
            Image(uiImage: .qrCode(for: link))
                .interpolation(.none)
                .resizable()
                .accessibilityLabel("Invitation QR code")
        } else if hasFailed {
            ActionButton(title: "Try again", action: load)
        } else {
            ProgressView("Loading code…")
        }
    }

    private func load() async throws {
        link = try await session.invitation()
    }
}

extension UIImage {
    fileprivate static func qrCode(for link: URL) -> UIImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.absoluteString.utf8)
        guard let image = filter.outputImage, let code = CIContext().createCGImage(image, from: image.extent) else { return UIImage() }
        return UIImage(cgImage: code)
    }
}
