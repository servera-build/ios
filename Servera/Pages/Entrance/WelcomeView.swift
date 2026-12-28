#if os(iOS)
import AVFoundation
import SwiftUI
import VisionKit

/// The first screen of a phone, until an installation is connected (docs/design.md, "The entrance"):
/// the mark is cast out of the field of dots, and the code the dashboard shows is one tap away.
struct WelcomeView: View {
    let onLink: (PairingLink) -> Void
    let onDemo: () -> Void
    @State private var stage = PhoneStage()
    @State private var size = CGSize.zero
    @State private var words: CGFloat = 0
    @State private var scanning = false
    @State private var asking: Question?
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type

    private enum Question: String, Identifiable { case camera, link; var id: String { rawValue } }

    /// A window wider than it is tall has the words beside the mark.
    private var beside: Bool { size.width > size.height * 1.15 }

    var body: some View {
        let layout = beside ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        ZStack {
            Rectangle().fill(.bg)
            EntranceCanvas(scene: stage).accessibilityHidden(true)
            if size.width > 0 {
                layout {
                    // The mark's room: what the words leave.
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("entrance")) } action: { stage.room = $0 }
                        .frame(minHeight: beside ? 0 : 120)
                    ViewThatFits(in: .vertical) {
                        content
                        ScrollView { content }.scrollBounceBehavior(.basedOnSize)
                    }
                    .frame(maxWidth: beside ? size.width * 0.5 : .infinity, maxHeight: beside ? .infinity : nil)
                    .layoutPriority(1)
                }
                .safeAreaPadding(insets)
            }
        }
        .coordinateSpace(.named("entrance"))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .ignoresSafeArea()
        .background { InsetReader(insets: $insets) }
        .onChange(of: reduced, initial: true) { stage.reduced = reduced }
        .onAppear { stage.begin() }
        .onDisappear { stage.end() }
        .onChange(of: scanning) { stage.covered = scanning }
        .fullScreenCover(isPresented: $scanning) {
            CameraPage { link in
                scanning = false
                if let link { onLink(link) }
            }
        }
        .dialog(item: $asking, size: .small) { question in
            switch question {
            case .camera:
                DialogFrame("The camera is off", text: "Turn it on for Servera in Settings, or paste the link instead.") {
                    EmptyView()
                } footer: {
                    Button("Cancel") { asking = nil }.dialogButton(leaves: true)
                    Button("Open Settings") {
                        asking = nil
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.pill(.primary, .tall, fill: true))
                }
            case .link:
                DialogFrame("No link to paste", text: "Copy the link under the code on your dashboard, then paste it here.") {
                    EmptyView()
                } footer: {
                    Button("OK") { asking = nil }.buttonStyle(.pill(.primary, .tall, fill: true))
                }
            }
        }
        #if DEBUG
        .task {
            // -show camera|camera-off|no-link: what a tap would open.
            switch UserDefaults.standard.string(forKey: "show") {
            case "camera": scanning = true
            case "camera-off": asking = .camera
            case "no-link": asking = .link
            default: break
            }
        }
        #endif
    }

    @State private var insets = EdgeInsets()

    private var content: some View {
        VStack(spacing: 0) {
            Text("Connect to Servera").type(.display, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
                .minimumScaleFactor(0.7).lineLimit(type.isAccessibilitySize ? 2 : 1)
                .rise(0, after: 1.3)
            Text("In your dashboard’s Settings,\nchoose Connect a Phone or Mac.").type(.subtitle).foregroundStyle(.fgMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .rise(1, after: 1.3)
            VStack(spacing: 10) {
                if DataScannerViewController.isSupported || Self.pictures {
                    Button { Task { await scan() } } label: { Label("Scan Code", .camera, size: 20) }
                        .buttonStyle(.pill(.primary, .tall, fill: true))
                        .accessibilityIdentifier("scan-code")
                        .rise(2, after: 1.3)
                    Button("Paste Link", action: paste).buttonStyle(.pill(.secondary, .tall, fill: true)).rise(3, after: 1.3)
                } else {
                    Button("Paste Link", action: paste).buttonStyle(.pill(.primary, .tall, fill: true)).rise(2, after: 1.3)
                }
            }
            .padding(.top, 32)
            if !model.installations.contains(where: \.isDemo) {
                Button("Try the Demo", action: onDemo)
                    .buttonStyle(QuietWord())
                    .accessibilityIdentifier("try-demo")
                    .padding(.top, 10)
                    .rise(4, after: 1.3)
            }
            LegalLinks().padding(.top, 10).rise(5, after: 1.3)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 360)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("entrance")) } action: { stage.words = $0 }
    }

    /// A simulator has no camera: its pictures show the page as a phone would.
    private static var pictures: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    private func paste() {
        // A copied link can arrive as a URL rather than as text, depending on where it was copied.
        let pasted = UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString
        if let text = pasted, let link = PairingLink(text: text) { onLink(link) } else { asking = .link }
    }

    /// Asks for the camera the first time; once it is refused, says where to turn it back on.
    private func scan() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: scanning = true
        case .notDetermined: if await AVCaptureDevice.requestAccess(for: .video) { scanning = true } else { asking = .camera }
        default: asking = .camera
        }
    }
}

/// The safe area of the window, for a page that is drawn up to its edges.
private struct InsetReader: View {
    @Binding var insets: EdgeInsets
    var body: some View { Color.clear.onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 } }
}
#endif
