#if canImport(AVFoundation)
import AVFoundation
#endif
import SwiftUI
#if canImport(VisionKit)
import VisionKit
#endif

#if os(iOS)
/// The first screen, until an installation is connected: scan the code the dashboard shows.
struct WelcomeView: View {
    let onLink: (PairingLink) -> Void
    let onDemo: () -> Void
    @State private var scanning = false
    @State private var pasteFailed = false
    @State private var cameraOff = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            DottedGround()
                .ignoresSafeArea()
                .mask(RadialGradient(colors: [.black, .clear], center: .center, startRadius: 40, endRadius: 360))
            VStack(spacing: 0) {
                Spacer()
                Mark(motion: .open)
                    .frame(width: 72, height: 72)
                    .foregroundStyle(Theme.fg)
                    .padding(.bottom, 32)
                Text("Connect to Servera")
                    .font(.ui.title.weight(.bold))
                    .foregroundStyle(Theme.fg)
                Text("Account → Phones on your dashboard shows the code.")
                    .font(.ui.body)
                    .foregroundStyle(Theme.fgMuted)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
                Spacer()
                VStack(spacing: 12) {
                    Button {
                        Task { await scan() }
                    } label: {
                        Label("Scan Code", systemImage: "qrcode.viewfinder")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!DataScannerViewController.isSupported)

                    Button("Paste Link") {
                        // A copied link can arrive as a URL rather than as text, depending on where it was copied.
                        let pasted = UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString
                        if let text = pasted, let link = PairingLink(text: text) {
                            onLink(link)
                        } else {
                            pasteFailed = true
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())

                    Button("Try the Demo", action: onDemo)
                        .font(.ui.subheadline.weight(.medium))
                        .foregroundStyle(Theme.fgMuted)
                        .padding(.top, 4)
                        .accessibilityIdentifier("try-demo")
                }
                .padding(.bottom, 24)
                LegalLinks()
                    .padding(.bottom, 16)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 420)
        }
        .fullScreenCover(isPresented: $scanning) {
            CodeScanner { link in
                scanning = false
                onLink(link)
            } onCancel: {
                scanning = false
            }
            .ignoresSafeArea()
        }
        .alert("Camera access is off", isPresented: $cameraOff) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Turn on the camera for Servera in Settings, or paste the link instead.")
        }
        .alert("No link to paste", isPresented: $pasteFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Copy the link under the QR code in your dashboard, then paste it here.")
        }
    }

    /// Asks for the camera the first time; once it is refused, says where to turn it back on.
    private func scan() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            scanning = true
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .video) { scanning = true } else { cameraOff = true }
        default:
            cameraOff = true
        }
    }
}

#endif

/// The privacy policy and the support page, which the App Store asks to be reachable in the app.
struct LegalLinks: View {
    var body: some View {
        HStack(spacing: 6) {
            Link("Privacy", destination: AppLinks.privacy)
            Text("·").accessibilityHidden(true)
            Link("Support", destination: AppLinks.support)
        }
        .font(.ui.footnote)
        .foregroundStyle(Theme.fgSubtle)
    }
}

enum AppLinks {
    static let privacy = URL(string: "https://servera.build/privacy")!
    static let support = URL(string: "https://servera.build/support")!
}

#if os(iOS)
/// The camera, reading QR codes until one is a pairing link.
struct CodeScanner: UIViewControllerRepresentable {
    let onLink: (PairingLink) -> Void
    let onCancel: () -> Void

    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeUIViewController(context: Context) -> UINavigationController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .balanced, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        scanner.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { _ in onCancel() })
        try? scanner.startScanning()
        return UINavigationController(rootViewController: scanner)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onLink: onLink) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onLink: (PairingLink) -> Void
        private var done = false
        init(onLink: @escaping (PairingLink) -> Void) { self.onLink = onLink }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case let .barcode(code) in items {
                guard !done, let text = code.payloadStringValue, let link = PairingLink(text: text) else { continue }
                done = true
                scanner.stopScanning()
                onLink(link)
            }
        }
    }
}
#endif
