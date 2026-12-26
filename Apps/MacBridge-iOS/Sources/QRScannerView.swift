@preconcurrency import AVFoundation
import SwiftUI
import UIKit

/// Full-screen camera that reports the first QR code it reads (QR only).
/// Errors are for the log: the scan screen shows its own "Camera isn't available".
struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerViewController {
        let controller = ScannerViewController()
        controller.onCode = onCode
        controller.onError = onError
        return controller
    }

    func updateUIViewController(_ controller: ScannerViewController, context: Context) {}
}

final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "macbridge.scanner")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var reported = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    Log.ui.info("Camera access \(granted ? "granted" : "denied", privacy: .public)")
                    granted ? self?.configure() : self?.onError?("Camera access was denied.")
                }
            }
        default:
            Log.ui.error("Camera access is off (\(String(describing: AVCaptureDevice.authorizationStatus(for: .video).rawValue), privacy: .public))")
            onError?("Camera access is off. Allow it in Settings > Privacy & Security > Camera.")
        }
    }

    private func configure() {
        guard let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input)
        else {
            Log.ui.error("Scanner: no camera available")
            onError?("No camera available."); return
        }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            Log.ui.error("Scanner: can't add the QR metadata output")
            onError?("Can't read QR codes on this device."); return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.layer.bounds
        view.layer.addSublayer(preview)
        previewLayer = preview

        let session = self.session
        sessionQueue.async { session.startRunning() }
        Log.ui.info("Scanner started")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.layer.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = self.session
        sessionQueue.async { session.stopRunning() }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        let value = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue
        // The delegate queue is .main (set above).
        MainActor.assumeIsolated {
            guard !reported, let value else { return }
            Log.ui.info("QR code read (\(value.count, privacy: .public) characters)")
            reported = true
            onCode?(value)                        // the scan screen plays a light haptic
        }
    }
}
