#if os(iOS)
import SwiftUI
import VisionKit

/// The camera, seen through the hollow of the field: it reads QR codes until one is a pairing link.
struct CameraPage: View {
    /// The link it read, or nothing when it is closed.
    let done: (PairingLink?) -> Void
    @State private var scene = LensStage()
    @State private var size = CGSize.zero
    @State private var stranger = false
    @State private var found: PairingLink?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let lens = LensStage.lens(size)
        ZStack {
            CodeReader { text in read(text) }
            // The field is one sheet with the lens cut out of it.
            LensCut(centre: CGPoint(x: lens.midX, y: lens.midY), radius: lens.width / 2).fill(.bg, style: FillStyle(eoFill: true))
            EntranceCanvas(scene: scene)
            Text(stranger ? "This is not a Servera code." : "Point at the code\non your dashboard")
                .type(.title, .semibold)
                .foregroundStyle(stranger ? .danger : .fg)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
                .animation(.surface, value: stranger)
                .frame(maxWidth: 320)
                .position(x: size.width / 2, y: min(lens.maxY + 76, size.height - 60))
        }
        .accessibilityElement(children: .contain)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) { IconButton(.x, "Close", size: 24) { done(nil) }.padding(8) }
        .onChange(of: reduced, initial: true) { scene.reduced = reduced }
        .onAppear { scene.begin() }
        .sensoryFeedback(.success, trigger: found?.code)
        .sensoryFeedback(.warning, trigger: stranger) { $1 }
        .task(id: stranger) {
            guard stranger else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { stranger = false }
        }
        .statusBarHidden(false)
    }

    private func read(_ text: String) {
        guard found == nil else { return }
        guard let link = PairingLink(text: text) else {
            stranger = true
            return
        }
        found = link
        scene.answer()
        Task {
            try? await Task.sleep(for: .seconds(0.45))
            done(link)
        }
    }
}

private struct LensCut: Shape {
    var centre: CGPoint, radius: CGFloat
    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        return path
    }
}

/// The field around the lens: a ring goes out when the code is read.
@MainActor
private final class LensStage: EntranceScene {
    var changed: (() -> Void)?
    var page: CGImage? { nil }
    var reduced = false
    private var born = 0.0, answered = 0.0

    static func lens(_ size: CGSize) -> CGRect {
        let r = min(size.width * 0.43, size.height * 0.34, 300), y = (size.height * 0.44).rounded()
        return CGRect(x: size.width / 2 - r, y: y - r, width: r * 2, height: r * 2)
    }

    func begin() { born = CACurrentMediaTime(); changed?() }
    func answer() { answered = CACurrentMediaTime(); changed?() }

    var still: Bool { reduced }
    func moving(at now: Double) -> Bool { now < answered + 1 || now < born + 1 }

    func picture(size: CGSize, scale: CGFloat, dark: Bool, at now: Double) -> EntrancePicture? {
        guard born > 0 else { return nil }
        let lens = Self.lens(size), centre = CGPoint(x: lens.midX, y: lens.midY), t = now - born
        var p = EntrancePicture()
        p.set(size: size, scale: scale, time: reduced ? 6 : t + 30, dark: dark, shown: 1)
        var f = EntrancePicture.Field()
        // The clock stands on quiet ground.
        f.top = size.height > size.width ? 1 : 0
        f.sun = -2.2 + (reduced ? 0 : 0.2 * sin(t * 0.31))
        p.set(hole: centre, radius: lens.width / 2 + 3, field: f)
        let s = now - answered
        if !reduced, s < 1.2 {
            p.set(rings: [.init(centre: centre, radius: lens.width / 2 - 20 + 760 * s, strength: 1.1 * Ease.smooth(1 - s / 1.2) * min(1, s * 12))])
        }
        p.set(calm: .init(rect: CGRect(x: size.width / 2 - 120, y: lens.maxY + 44, width: 240, height: 64), amount: 0.95, far: 90))
        return p
    }
}

private struct CodeReader: UIViewControllerRepresentable {
    let read: (String) -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        guard DataScannerViewController.isSupported else {
            let empty = UIViewController()
            empty.view.backgroundColor = .darkGray
            return empty
        }
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                                isGuidanceEnabled: false, isHighlightingEnabled: false)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: UIViewController, coordinator: Coordinator) {
        (controller as? DataScannerViewController)?.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(read: read) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let read: (String) -> Void
        init(read: @escaping (String) -> Void) { self.read = read }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case let .barcode(code) in items { if let text = code.payloadStringValue { read(text) } }
        }
    }
}
#endif
