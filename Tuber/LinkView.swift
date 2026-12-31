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
            Text("Link your phones").font(.largeTitle.bold())
            InvitationCode(session: session).padding(.vertical)
            Text(isOnlyParty ? "Have them scan this code,\nor scan the one on their phone." : "Have them scan this code.")
                .foregroundStyle(.secondary)
        } actions: {
            if let trouble = session.trouble { Label(trouble.localizedDescription, systemImage: "icloud.slash").font(.subheadline) }
            if isOnlyParty {
                Button {
                    isScanning = true
                } label: {
                    Label("Scan their code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.extraLarge)
                .fontWeight(.semibold)
            }
        }
        .overlay(alignment: .topLeading) {
            PartyButton(title: session.title, action: showParties).padding()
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
    let session: PartySession
    @State private var link: URL?
    @State private var hasFailed = false

    var body: some View {
        ZStack {
            if let link {
                Image(uiImage: .qrCode(for: link)).interpolation(.none).resizable().accessibilityLabel("QR code")
            } else if hasFailed {
                ActionButton(title: "Try again", action: load)
            } else {
                ProgressView()
            }
        }
        .frame(width: 240, height: 240)
        .padding(20)
        .background(.white, in: .rect(cornerRadius: 32))
        .environment(\.colorScheme, .light)
        .task { hasFailed = (try? await load()) == nil }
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
