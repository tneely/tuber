import AVFoundation
import SwiftUI

/// The camera, looking for someone's invitation.
struct ScannerView: View {
    @Environment(\.dismiss) private var dismiss
    let onScan: (URL) -> Void
    @State private var isAllowed: Bool?

    var body: some View {
        NavigationStack {
            Group {
                switch isAllowed {
                case true?: camera
                case false?:
                    SettingsPrompt(title: "Tuber can’t use the camera", symbol: "camera")
                        .padding(24)
                case nil: ProgressView("Opening camera…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TuberStyle.canvas.ignoresSafeArea())
            .navigationTitle("Scan an invitation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDragIndicator(.visible)
        .task { isAllowed = await AVCaptureDevice.requestAccess(for: .video) }
    }

    private var camera: some View {
        CameraView(onScan: onScan)
            .overlay {
                RoundedRectangle(cornerRadius: 24)
                    .strokeBorder(.white, lineWidth: 2)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 232)
                    .padding(24)
                    .shadow(radius: 2, y: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Text("Point the camera at their Tuber code.")
                    .multilineTextAlignment(.center)
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .background(TuberStyle.canvas)
            }
    }
}

private struct CameraView: UIViewRepresentable {
    let onScan: (URL) -> Void

    final class Preview: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    func makeCoordinator() -> Scanner {
        Scanner(onScan: onScan)
    }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        let layer = view.layer as! AVCaptureVideoPreviewLayer
        layer.videoGravity = .resizeAspectFill
        layer.session = context.coordinator.session
        context.coordinator.start()
        return view
    }

    func updateUIView(_ view: Preview, context: Context) {}

    static func dismantleUIView(_ view: Preview, coordinator: Scanner) {
        coordinator.stop()
    }
}

private final class Scanner: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    /// Unsafe only as far as the compiler knows: AVFoundation expects to be started and stopped from another thread.
    nonisolated(unsafe) let session = AVCaptureSession()
    /// Starting and stopping the camera blocks, so it can't happen on the main one.
    private let queue = DispatchQueue(label: "camera")
    private var onScan: ((URL) -> Void)?

    init(onScan: @escaping (URL) -> Void) {
        self.onScan = onScan
    }

    func start() {
        guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera) else { return }
        let output = AVCaptureMetadataOutput()
        guard session.canAddInput(input), session.canAddOutput(output) else { return }
        session.addInput(input)
        session.addOutput(output)
        guard output.availableMetadataObjectTypes.contains(.qr) else { return }
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        queue.async { [self] in session.startRunning() }
    }

    func stop() {
        onScan = nil
        queue.async { [self] in session.stopRunning() }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection
    ) {
        let codes = objects.lazy.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        let links = codes.compactMap(URL.init(string:))
        let invitation = links.first { url in
            guard url.scheme?.lowercased() == "https", let host = url.host()?.lowercased() else { return false }
            return host == "icloud.com" || host.hasSuffix(".icloud.com")
        }
        guard let invitation else { return }
        MainActor.assumeIsolated {
            // The camera reports the same code many times a second.
            let callback = onScan
            onScan = nil
            callback?(invitation)
        }
    }
}
