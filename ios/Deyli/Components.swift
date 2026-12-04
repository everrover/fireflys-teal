import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI

struct Heading: View {
    @Environment(\.palette) private var palette
    let title: String
    var description: String? = nil
    /// Optional button shown to the right of the title, like the web's heading actions.
    var action: AnyView? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Text(title).font(Fonts.text(30, bold: true)).tracking(-1.2).foregroundStyle(palette.emphasis)
                Spacer(minLength: 0)
                if let action { action }
            }
            if let description { Text(description).font(Fonts.text(13)).foregroundStyle(palette.muted).fixedSize(horizontal: false, vertical: true) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum TagTone { case normal, accent, dark, danger, ok }
struct Tag: View {
    @Environment(\.palette) private var palette
    let text: String
    var tone: TagTone = .normal
    var body: some View {
        let ok = palette.isDark ? Color(red: 0.24, green: 0.86, blue: 0.52) : Color(red: 0.10, green: 0.48, blue: 0.26)
        let ink: Color = switch tone { case .danger: palette.danger; case .dark: palette.muted; case .ok: ok; default: palette.emphasis }
        let fill: Color = switch tone { case .accent: palette.highlight; case .dark: palette.surface; case .danger: palette.dangerBg; default: .clear }
        let line: Color = switch tone { case .accent: palette.highlightLine; case .danger: palette.dangerLine; case .ok: ok.opacity(0.5); default: palette.line }
        Text(text.uppercased()).font(Fonts.mono(9, bold: true)).tracking(0.6).foregroundStyle(ink)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(fill, in: RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(line, lineWidth: 1))
    }
}

struct EmptyState: View {
    @Environment(\.palette) private var palette
    let symbol: String, title: String, text: String
    var body: some View {
        VStack(spacing: 10) {
            Text(symbol).font(Fonts.text(44, bold: true)).foregroundStyle(palette.emphasis)
            Text(title).font(Fonts.text(18, bold: true)).foregroundStyle(palette.emphasis)
            Text(text).font(Fonts.text(13)).foregroundStyle(palette.muted).multilineTextAlignment(.center).frame(maxWidth: 360)
        }
        .padding(.vertical, 35).padding(.horizontal, 20).frame(maxWidth: .infinity)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(palette.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

struct SectionTitle: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View {
        HStack(spacing: 10) { Text(text.uppercased()).font(Fonts.mono(10, bold: true)).tracking(1.2).foregroundStyle(palette.muted); Rectangle().fill(palette.line).frame(height: 1) }
            .padding(.top, 10)
    }
}

struct FieldLabel: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View { Text(text.uppercased()).font(Fonts.mono(10, bold: true)).tracking(1).foregroundStyle(palette.muted) }
}

struct Hint: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View { Text(text).font(Fonts.text(12)).foregroundStyle(palette.muted).fixedSize(horizontal: false, vertical: true) }
}

struct Notice: View {
    @Environment(\.palette) private var palette
    let text: String
    var danger = false
    var action: (String, () -> Void)? = nil
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(text).font(Fonts.text(13)).foregroundStyle(danger ? palette.danger : palette.ink).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action { Button(action.0, action: action.1).themedButton(small: true) }
        }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(danger ? palette.dangerBg : palette.highlight, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(danger ? palette.dangerLine : palette.highlightLine, lineWidth: 1))
    }
}

struct ProgressBar: View {
    @Environment(\.palette) private var palette
    let value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.surface)
                Capsule().fill(palette.primaryFill).frame(width: max(0, min(1, value)) * geo.size.width)
            }
        }.frame(height: 8).accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(Int(value * 100)) percent")
    }
}

let stateLabels = ["connecting": "Connecting", "awaiting-receiver": "Waiting for receiver", "sending": "Sending", "interrupted": "Interrupted", "completed": "Completed", "partial": "Partly sent", "failed": "Failed", "rejected": "Declined", "cancelled": "Cancelled", "verifying": "Verifying", "awaiting-user": "Needs your answer", "accepted": "Receiving", "expired": "Expired"]
func stateTone(_ state: String) -> TagTone { state == "completed" ? .ok : ["failed", "rejected", "cancelled", "expired", "partial", "interrupted"].contains(state) ? .danger : .accent }

// MARK: - QR code (display and scan)


/// The QR code for a share, drawn on device with Core Image. Always dark on white so any camera reads it.
struct QRCodeImage: View {
    let text: String
    var size: CGFloat = 168
    var body: some View {
        Group {
            if let image = Self.render(text) { Image(uiImage: image).interpolation(.none).resizable().scaledToFit() } else { Color.white }
        }
        .frame(width: size, height: size).padding(6).background(Color.white, in: RoundedRectangle(cornerRadius: 7))
        .accessibilityLabel("QR code for the receiver to scan")
    }
    static func render(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8); filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// Camera view that reports the first QR code it sees. Works on iPhone, iPad and the Mac app (with a camera).
struct QRScannerView: UIViewControllerRepresentable {
    let onResult: (String) -> Void
    let onError: (String) -> Void
    func makeUIViewController(context: Context) -> ScannerController { ScannerController(onResult: onResult, onError: onError) }
    func updateUIViewController(_ controller: ScannerController, context: Context) {}

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        private let session = AVCaptureSession()
        private let onResult: (String) -> Void, onError: (String) -> Void
        private var done = false
        init(onResult: @escaping (String) -> Void, onError: @escaping (String) -> Void) { self.onResult = onResult; self.onError = onError; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidLoad() {
            super.viewDidLoad(); view.backgroundColor = .black
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { granted ? self.configure() : self.onError("Camera access is off. Allow it for fileER in Settings › Privacy & Security › Camera, or type the code instead.") }
            }
        }
        private func configure() {
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) ?? AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { onError("No camera is available. Type the code instead."); return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { onError("This camera cannot read QR codes. Type the code instead."); return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = output.availableMetadataObjectTypes.contains(.qr) ? [.qr] : []
            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill; preview.frame = view.bounds
            view.layer.addSublayer(preview)
            DispatchQueue.global(qos: .userInitiated).async { self.session.startRunning() }
        }
        override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); view.layer.sublayers?.forEach { $0.frame = view.bounds } }
        override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); let session = session; DispatchQueue.global().async { session.stopRunning() } }
        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !done, let value = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            done = true; UINotificationFeedbackGenerator().notificationOccurred(.success)
            let session = session; DispatchQueue.global().async { session.stopRunning() }
            onResult(value)
        }
    }
}

@MainActor func copyToClipboard(_ text: String, _ model: AppModel) { UIPasteboard.general.string = text; model.notify("Copied.") }
