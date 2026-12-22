import MetalKit
import os
import SwiftUI

/// What draws the entrance: it works out one frame for a moment, and says how lively it is.
@MainActor
protocol EntranceScene: AnyObject {
    /// Nil until there is something to draw.
    func picture(size: CGSize, scale: CGFloat, dark: Bool, at now: Double) -> EntrancePicture?
    /// Something is on its way: every frame counts. Otherwise the field only breathes.
    func moving(at now: Double) -> Bool
    /// Reduce Motion: a still picture, drawn again when what it says changes.
    var still: Bool { get }
    /// Called when a still picture has to be drawn again.
    var changed: (() -> Void)? { get set }
    /// The page a deployed app answers with, for the plate.
    var page: CGImage? { get }
}

/// The field of dots, behind the entrance's words. It takes no touches and tells nothing to a screen reader.
struct EntranceCanvas {
    let scene: EntranceScene
    @Environment(\.colorScheme) private var scheme

    @MainActor
    fileprivate func make(_ context: Context) -> MTKView {
        let view = EntranceView(frame: .zero, device: EntranceRenderer.shared?.device)
        view.scene = scene
        view.dark = scheme == .dark
        view.start()
        return view
    }

    @MainActor
    fileprivate func update(_ view: MTKView) {
        guard let view = view as? EntranceView else { return }
        view.scene = scene
        view.dark = scheme == .dark
        view.wake()
    }
}

#if os(macOS)
extension EntranceCanvas: NSViewRepresentable {
    func makeNSView(context: Context) -> MTKView { make(context) }
    func updateNSView(_ view: MTKView, context: Context) { update(view) }
}
#else
extension EntranceCanvas: UIViewRepresentable {
    func makeUIView(context: Context) -> MTKView { make(context) }
    func updateUIView(_ view: MTKView, context: Context) { update(view) }
}
#endif

/// The view and its clock: full speed while something moves, half of it while the field only breathes,
/// nothing while nobody can see it.
private final class EntranceView: MTKView, MTKViewDelegate {
    weak var scene: EntranceScene?
    var dark = false
    private let set = EntranceRenderer.shared.map { EntranceSet($0) }
    private var watchers: [NSObjectProtocol] = []
    private var drawn = 0.0

    func start() {
        delegate = self
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        framebufferOnly = true
        #if os(macOS)
        layer?.isOpaque = false
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        #else
        isOpaque = false
        isUserInteractionEnabled = false
        backgroundColor = .clear
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        #endif
        scene?.changed = { [weak self] in self?.wake() }
        EntranceRenderer.shared?.whenReady { [weak self] in self?.wake() }
    }

    func wake() {
        guard let scene else { return }
        let hidden = !seen
        enableSetNeedsDisplay = scene.still
        isPaused = hidden || scene.still
        if scene.still { redraw() }
    }

    private func redraw() {
        #if os(macOS)
        needsDisplay = true
        #else
        setNeedsDisplay()
        #endif
    }

    #if os(macOS)
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }

    private var seen: Bool {
        #if DEBUG
        if MacDebug.quiet { return window != nil }
        #endif
        return window?.occlusionState.contains(.visible) ?? false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watch(NSWindow.didChangeOcclusionStateNotification, window)
    }
    #else
    private var seen: Bool { window != nil && UIApplication.shared.applicationState != .background }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        watch(UIApplication.didEnterBackgroundNotification, nil)
        // While it returns the app still counts as in the background: the clock starts once it is back.
        watch(UIApplication.didBecomeActiveNotification, nil, more: true)
    }
    #endif

    private func watch(_ name: Notification.Name, _ object: Any?, more: Bool = false) {
        if !more { watchers.forEach(NotificationCenter.default.removeObserver); watchers = [] }
        guard window != nil else { isPaused = true; return }
        watchers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wake() }
        })
        wake()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { if scene?.still == true { redraw() } }

    func draw(in view: MTKView) {
        guard let scene, let set, bounds.width > 1, bounds.height > 1 else { return }
        let now = CACurrentMediaTime()
        // A busy screen gives its pictures back late. Waiting for one would hold up the whole window, so
        // this frame is left out; the next is drawn for its own time.
        guard set.free || now - drawn > 0.5 else {
            if scene.still { Task { try? await Task.sleep(for: .milliseconds(20)); redraw() } }
            return
        }
        drawn = now
        let scale = drawableSize.width / bounds.width
        guard let picture = scene.picture(size: bounds.size, scale: scale, dark: dark, at: now) else { return }
        let rate = scene.moving(at: now) ? 120 : 30
        if preferredFramesPerSecond != rate { preferredFramesPerSecond = rate }
        set.draw(picture, page: scene.page, size: bounds.size, in: self)
        // What was dissolving stands: from here it is drawn when it changes.
        if scene.still, !isPaused { wake() }
    }
}

/// The pipelines and the mark's texture, shared by every entrance the app shows.
@MainActor
final class EntranceRenderer {
    static let shared = EntranceRenderer()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let field, body, line, drift, plate: MTLRenderPipelineState
    private(set) var mark: MTLTexture?
    private var waiting: [() -> Void] = []

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { return nil }
        func pipeline(_ vertex: String, _ fragment: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            let c = d.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            c.isBlendingEnabled = true
            (c.sourceRGBBlendFactor, c.sourceAlphaBlendFactor) = (.one, .one)
            (c.destinationRGBBlendFactor, c.destinationAlphaBlendFactor) = (.oneMinusSourceAlpha, .oneMinusSourceAlpha)
            return try device.makeRenderPipelineState(descriptor: d)
        }
        do {
            field = try pipeline("entrance_field", "entrance_dot")
            body = try pipeline("entrance_body", "entrance_body_dot")
            line = try pipeline("entrance_line", "entrance_line_dot")
            drift = try pipeline("entrance_drift", "entrance_dot")
            plate = try pipeline("entrance_plate", "entrance_plate_dot")
        } catch { return nil }
        self.device = device
        self.queue = queue
        Task.detached(priority: .userInitiated) { [weak self] in
            let texture = MarkTexture.make(device)
            await self?.arrived(texture)
        }
    }

    private func arrived(_ texture: MTLTexture?) {
        mark = texture
        waiting.forEach { $0() }
        waiting = []
    }

    func whenReady(_ done: @escaping () -> Void) { if mark == nil { waiting.append(done) } }
}

/// The dots of one view: laid out for its size, kept until it changes.
@MainActor
private final class EntranceSet {
    private let renderer: EntranceRenderer
    private var field: Dots?, fieldSize = CGSize.zero
    private var body: Dots?, bodyRadius: CGFloat = 0
    private var plate: Dots?, plateSize = CGSize.zero
    private var drift: Dots?
    private var page: MTLTexture?, pageImage: CGImage?

    /// How many pictures the screen still holds.
    private let held = OSAllocatedUnfairLock(initialState: 0)
    var free: Bool { held.withLock { $0 } < 2 }

    struct Dots { let buffer: MTLBuffer, count: Int }

    init(_ renderer: EntranceRenderer) { self.renderer = renderer }

    func draw(_ picture: EntrancePicture, page image: CGImage?, size: CGSize, in view: MTKView) {
        if size != fieldSize { (field, fieldSize) = (dots(EntranceSeats.field(size)), size) }
        if picture.showsBody, picture.bodySeats != bodyRadius { (body, bodyRadius) = (dots(EntranceSeats.body(picture.bodySeats)), picture.bodySeats) }
        if picture.showsPlate, picture.plateSeats != plateSize { (plate, plateSize) = (dots(EntranceSeats.plate(picture.plateSeats)), picture.plateSeats) }
        if picture.showsDrift, drift == nil { drift = dots(EntranceSeats.drift()) }
        if image !== pageImage {
            pageImage = image
            page = image.flatMap { try? MTKTextureLoader(device: renderer.device).newTexture(cgImage: $0, options: [.SRGB: false, .generateMipmaps: true]) }
        }
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable, let commands = renderer.queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        var picture = picture
        let length = MemoryLayout<EntrancePicture>.stride
        encoder.setVertexBytes(&picture, length: length, index: 1)
        encoder.setFragmentBytes(&picture, length: length, index: 1)
        func points(_ dots: Dots?, _ pipeline: MTLRenderPipelineState) {
            guard let dots else { return }
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(dots.buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: dots.count)
        }
        points(field, renderer.field)
        if picture.showsDrift { points(drift, renderer.drift) }
        if picture.showsBody, let mark = renderer.mark {
            encoder.setVertexTexture(mark, index: 0)
            encoder.setFragmentTexture(mark, index: 0)
            points(body, renderer.body)
            if picture.showsLine {
                encoder.setRenderPipelineState(renderer.line)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
        }
        if picture.showsPlate, let page = page ?? renderer.mark {
            encoder.setVertexTexture(page, index: 0)
            points(plate, renderer.plate)
        }
        encoder.endEncoding()
        held.withLock { $0 += 1 }
        #if targetEnvironment(simulator)
        commands.addCompletedHandler { [held] _ in held.withLock { $0 = max(0, $0 - 1) } }
        #else
        drawable.addPresentedHandler { [held] _ in held.withLock { $0 = max(0, $0 - 1) } }
        #endif
        commands.present(drawable)
        commands.commit()
    }

    private func dots(_ seats: [Float]) -> Dots? {
        guard !seats.isEmpty, let buffer = renderer.device.makeBuffer(bytes: seats, length: seats.count * 4, options: .storageModeShared) else { return nil }
        return Dots(buffer: buffer, count: seats.count / 5)
    }
}

/// Where every dot sits: five numbers each, the last one its own chance.
enum EntranceSeats {
    /// An even order that never makes a pattern the eye finds (Bayer's four by four).
    private static func order(_ x: Int, _ y: Int) -> Float {
        let m: [Float] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
        return (m[(y & 3) * 4 + (x & 3)] + 0.5) / 16
    }

    /// The same chance every time: the entrance looks the same on every Mac.
    private struct Chance {
        var seed: Int
        mutating func next() -> Float {
            seed = seed * 16807 % 2147483647
            return Float(Double(seed) / 2147483647)
        }
        mutating func bell() -> Float { (next() + next() + next() - 1.5) / 1.5 }
    }

    private struct Seat { var u, v, order, key: Float, rank: Float = 0 }

    /// Seats in the order they are taken.
    private static func ranked(_ seats: [Seat], _ chance: inout Chance) -> [Float] {
        var seats = seats
        for (rank, i) in seats.indices.sorted(by: { seats[$0].key < seats[$1].key }).enumerated() { seats[i].rank = Float(rank) / Float(seats.count) }
        return seats.flatMap { [$0.u, $0.v, $0.rank, $0.order, chance.next()] }
    }

    /// Dots over the whole view, on a lattice through its middle.
    static func field(_ size: CGSize) -> [Float] {
        let pitch = EntrancePicture.fieldPitch
        let ox = (size.width / 2).truncatingRemainder(dividingBy: pitch), oy = (size.height / 2).truncatingRemainder(dividingBy: pitch)
        let columns = Int(((size.width + pitch) / pitch).rounded(.up)), rows = Int(((size.height + pitch) / pitch).rounded(.up))
        var chance = Chance(seed: 7), out: [Float] = []
        out.reserveCapacity(columns * rows * 5)
        for y in 0..<rows {
            for x in 0..<columns {
                out.append(Float(CGFloat(x) * pitch + ox))
                out.append(Float(CGFloat(y) * pitch + oy))
                out.append(order(x + 4, y + 4))
                out.append(chance.next())
                out.append(0)
            }
        }
        return out
    }

    /// A disc of dots, taken from its middle outward.
    static func body(_ radius: CGFloat) -> [Float] {
        let r = Float(radius), pitch = Float(EntrancePicture.bodyPitch), n = Int((r / pitch).rounded(.up)) + 1
        var chance = Chance(seed: 11), seats: [Seat] = []
        for y in -n...n {
            for x in -n...n {
                let d = hypot(Float(x), Float(y)) * pitch
                guard d < r + pitch * 0.7 else { continue }
                let b = order(x + 128, y + 128), q = d / r
                seats.append(Seat(u: Float(x) * pitch / r, v: Float(y) * pitch / r, order: b, key: q * q + 0.15 * (b - 0.5) + 0.06 * chance.next()))
            }
        }
        return ranked(seats, &chance)
    }

    /// A plate of dots, without those outside its round corners.
    static func plate(_ size: CGSize) -> [Float] {
        let w = Float(size.width), h = Float(size.height), pitch = Float(EntrancePicture.platePitch), corner = Float(EntrancePicture.plateCorner)
        let columns = Int((w / pitch).rounded()), rows = Int((h / pitch).rounded())
        guard columns > 0, rows > 0 else { return [] }
        var chance = Chance(seed: 13), seats: [Seat] = []
        for y in 0..<rows {
            for x in 0..<columns {
                let u = (Float(x) + 0.5) / Float(columns) * 2 - 1, v = (Float(y) + 0.5) / Float(rows) * 2 - 1, b = order(x, y)
                guard hypot(max(0, abs(u) * w / 2 - w / 2 + corner), max(0, abs(v) * h / 2 - h / 2 + corner)) <= corner + 4.2 else { continue }
                seats.append(Seat(u: u, v: v, order: b, key: hypot(u * 1.25, v) + 0.22 * (b - 0.5) + 0.1 * chance.next()))
            }
        }
        return ranked(seats, &chance)
    }

    /// What drifts in: when, how far beside its stream, which of the two, how large.
    static func drift() -> [Float] {
        var chance = Chance(seed: 17), out: [Float] = []
        for i in 0..<3400 {
            out.append(chance.next())
            out.append(chance.bell())
            out.append(Float(i & 1))
            out.append(chance.next())
            out.append(chance.next())
        }
        return out
    }
}
