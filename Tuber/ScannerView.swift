import AVFoundation
import SwiftUI

/// The camera, looking for someone's invitation.
struct ScannerView: View {
    let onScan: (URL) -> Void
    @State private var isAllowed: Bool?

    var body: some View {
        ZStack {
            switch isAllowed {
            case true?: CameraView(onScan: onScan)
            case false?: SettingsPrompt(title: "Tuber can’t use the camera", symbol: "camera")
            case nil: ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .presentationDragIndicator(.visible)
        .task { isAllowed = await AVCaptureDevice.requestAccess(for: .video) }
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
        session.addInput(input)
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        queue.async { [self] in session.startRunning() }
    }

    func stop() {
        queue.async { [self] in session.stopRunning() }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection
    ) {
        let links = objects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }.compactMap(URL.init(string:))
        // Every invitation is a link to iCloud. Any other code in view means nothing to Tuber.
        guard let invitation = links.first(where: { $0.host()?.contains("icloud.com") == true }) else { return }
        MainActor.assumeIsolated {
            // The camera reports the same code many times a second.
            onScan?(invitation)
            onScan = nil
        }
    }
}
