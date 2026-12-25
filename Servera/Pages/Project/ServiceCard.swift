import SwiftUI

/// What a service's card shows, and nothing else: a card whose face stays the same is not drawn again.
struct CardFace: Equatable {
    struct Line: Equatable {
        enum Tone { case work, done, danger, warning, change, quiet }
        let text: String
        let tone: Tone
        /// The time runs beside it, from this moment on.
        var since: Date?

        var ink: Ink {
            switch tone {
            case .work, .warning: .warning
            case .done: .fg
            case .danger: .danger
            case .change: .change
            case .quiet: .fgMuted
            }
        }
    }

    struct Mark: Equatable { let kind: String; let template, icon, source, repo, image: String? }
    struct Disk: Equatable { let id: UUID; let name: String; let path: String? }

    let id: UUID
    let name: String
    let mark: Mark
    let word: Word
    let line: Line?
    /// Nothing runs: it steps back.
    let off: Bool
    let disk: Disk?
    let phase: RingPhase?
    /// The requests it answered in each minute of the last hour.
    let pulse: [Double]?

    init(_ item: CanvasService, installation: Installation, phase: RingPhase?, pulse: [Double]?) {
        let state = item.condition, source = item.config?.source
        id = item.id
        name = item.service.name
        mark = Mark(kind: item.service.kind, template: item.service.template, icon: item.service.icon, source: source?.type, repo: source?.repo, image: source?.image)
        word = state.word
        line = phase == .live ? Self.live(item.deployment) : Self.line(of: item, installation: installation)
        off = !state.word.busy && ["none", "stopped"].contains(state.is)
        disk = item.volumes?.first.flatMap { v in
            v.id.map { Disk(id: $0, name: v.name ?? "Volume", path: v.mountPath) }
        }
        self.phase = phase
        self.pulse = state.serves ? pulse : nil
    }

    var trouble: Bool { line?.tone == .danger || line?.tone == .warning }
    var spoken: String { [name, word.label, line.flatMap { $0.text == word.label ? nil : $0.text }].compactMap { $0 }.joined(separator: ", ") }

    // MARK: The one line

    /// What the service is doing, what is wrong with it, what a person should see to, what waits for
    /// a deploy, how it is reached: the first of these there is. A healthy one without an address
    /// says nothing.
    static func line(of item: CanvasService, installation: Installation?) -> Line? {
        let state = item.condition, word = state.word
        if word.busy {
            let d = item.next ?? item.deployment
            // "Waiting for Postgres": what holds it up says more than that something does.
            if state.doing != "waiting", let said = d?.statusDetail, said.hasPrefix("Waiting for ") { return Line(text: said, tone: .work) }
            // A deploy that waits for its turn or for the checks has nothing to time yet.
            let runs = ["building", "deploying", "moving"].contains(state.doing ?? "")
            return Line(text: word.label, tone: .work, since: runs ? d.map(began) : nil)
        }
        if state.is == "down" {
            let memory = (item.replicas ?? []).contains { $0.oomKilled == true }
            return Line(text: memory ? "It ran out of memory" : reason(item.deployment) ?? word.label, tone: .danger)
        }
        // The tables are gone whatever became of the last deployment, and whether the server answers or not.
        if let lost = item.attention?.first(where: { $0.broken == true }) { return Line(text: lost.title, tone: .danger) }
        if state.lastFailed == true { return Line(text: reason(item.failed) ?? upper(Words.lastFailed.label), tone: state.lastHeld == true ? .warning : .danger) }
        // Nobody can say whether the rest is still so.
        if state.is == "unknown" { return Line(text: word.label, tone: .quiet) }
        if let need = item.attention?.first(where: { $0.idea != true }) { return Line(text: need.title, tone: .warning) }
        if item.pending > 0 { return Line(text: Format.plural(item.pending, "change"), tone: .change) }
        // One that rests answers, but says why it takes a moment.
        if !state.serves || state.is == "asleep" || state.is == "idle" { return Line(text: word.label, tone: .quiet) }
        let domains = item.domains ?? []
        guard let installation, let domain = domains.primary ?? domains.first else { return nil }
        return Line(text: domain.address(installation), tone: .quiet)
    }

    /// "Live · 1 min 12 s": said for a moment after a deploy went well.
    private static func live(_ deployment: Deployment?) -> Line {
        let took = deployment.flatMap { d in d.liveAt.map { $0.timeIntervalSince(began(d)) } } ?? 0
        return Line(text: took > 0 ? "Live · \(Format.duration(took))" : "Live", tone: .done)
    }

    /// When the work on a deployment began: with its build, or, where nothing is built, when it was
    /// asked for.
    private static func began(_ d: Deployment) -> Date { d.buildStartedAt ?? d.createdAt }

    /// What a failed deployment ends with, as the server puts it, in the words of its page.
    private static let meanings: [(server: String, says: String)] = [
        ("^.*\\bout of memory$", "It ran out of memory"),
        ("^the disk of the build server (\\S+) is full.*", "The disk of $1 is full"),
        ("^(.+?) adds no build server: .*", "$1 adds no build server"),
        ("^(.+) did not add a build server within .*", "$1 did not add a build server"),
        ("^the build server of (.+) did not connect within .*", "The build server of $1 did not connect"),
        ("^there is no build server:.*", "There is no build server"),
        ("^no build server is online:.*", "No build server is online"),
        ("^no build server has the processor of (\\S+).*", "No build server fits $1"),
        ("^\\S+ needs an update before it can build.*", "The build server needs an update first"),
        ("^(\\S+ does not reach \\S+): .*", "$1"),
        ("^copy the image from (\\S+): .*", "The image could not be copied from $1"),
        ("^(\\S+): (?:the server is offline|the agent restarted|agent disconnected)$", "$1 does not answer"),
        ("^build failed\\b.*", "The build failed"),
        ("^railpack could not determine .*", "Servera cannot tell how to build this app"),
        ("^railpack\\b.*", "The build could not be planned"),
        ("^root directory \"(.+)\" does not exist.*", "There is no folder $1 in the repository"),
        ("^the directory to serve, \"(.+)\", does not exist.*", "There is no folder $1 to serve"),
        ("^dockerfile \"(.+)\" not found.*", "There is no $1 in the repository"),
        ("^cannot access .*", "The repository cannot be read"),
        ("^cannot build .*", "The repository cannot be built"),
        ("^branch, tag or commit \"(.+)\" not found.*", "There is no branch, tag or commit $1"),
        ("^(.+) is now at \\S+, not the commit .*", "$1 has moved on"),
        ("^pull image: the registry refused the saved credentials for ([^\\s/,:]+\\.[^\\s/,]+)[/,].*", "$1 refused the saved password"),
        ("^pull image: the registry refused the saved credentials\\b.*", "The registry refused the saved password"),
        ("^pull image: \\S+ has no build for .*", "The image does not run on this server's processor"),
        ("^pull image: there is no image (?:\\S*/)?([^\\s/]+?):?(?:\\s.*)?$", "There is no $1"),
        ("^pull image: (.+?) limits how often .*", "$1 lets no more be pulled for now"),
        ("^pull image: .*", "The image cannot be pulled"),
        ("^pre-deploy command .*", "The pre-deploy command failed"),
        ("^resolve variables: .*", "A variable cannot be resolved"),
        ("^the service has no source\\b.*", "There is nothing to deploy yet"),
        ("^the function has no files yet\\b.*", "The function has no code yet"),
        ("^preparing the function failed\\b.*", "The function could not be prepared"),
        ("^this server's agent is older than .*", "Its server needs an update first"),
        ("^the previous deployment did not stop\\b.*", "The previous deployment did not stop"),
        ("^server offline: the (?:server|node) holding this service's volume .*", "The server its volume is on does not answer"),
        ("^server offline: .*", "No server could take it"),
        ("^container exited with code 0$", "It finished at once"),
        ("^container exited .*", "It stopped while starting"),
        ("^the container could not start\\b.*", "The container could not start"),
        ("^the container crashed .*", "It keeps stopping while it starts"),
        ("^(?:not healthy before timeout: )?port (\\d+) .*", "Nothing answers on port $1"),
        ("^not healthy before timeout: health check .*:(\\d+): connect: connection refused.*", "Nothing answers on port $1"),
        ("^not healthy before timeout: health check (\\S+): .*", "Nothing answered at $1"),
        ("^not healthy before timeout: health .*", "It never passed its health check"),
        ("^(not healthy before timeout|deployment did not become healthy)\\b.*", "It was not ready in time"),
        ("^exited with code .*", "It stopped by itself"),
        ("^not responding\\b.*", "It stopped answering its health check"),
    ]

    /// Why a deployment failed, short enough for a card: the app's own last words, else what happened
    /// (web/src/features/project/cardLine.ts).
    static func reason(_ deployment: Deployment?) -> String? { reason(of: deployment?.statusDetail) }

    static func reason(of statusDetail: String?) -> String? {
        if let held = Words.held(statusDetail) { return "Held back: \(held.replacing(" on the new version", with: "", maxReplacements: 1))" }
        /// Every command is given to a shell, and an image may have none.
        func noShell(_ text: String) -> Bool {
            text.range(of: #"exec:? "?(?:/bin/)?sh"?(?: failed)?: .*(?:no such file|not found)"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
        var detail = (statusDetail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if detail.hasPrefix("deployment failed: ") { detail.removeFirst("deployment failed: ".count) }
        if let printed = detail.range(of: "; it last printed: ") {
            let what = String(detail[..<printed.lowerBound])
            if noShell(String(detail[printed.upperBound...])) { return "This image has no shell, so it cannot run a \(what.hasPrefix("pre-deploy") ? "pre-deploy" : "start") command" }
            // One that kept running and was never ready did not say why: its last line may be "Listening on :80".
            let words = what.hasPrefix("not healthy") || what.hasSuffix(" code 0") ? "" : firstSentence(detail[printed.upperBound...])
            if !words.isEmpty { return words }
            detail = what
        }
        if noShell(detail) { return "This image has no shell, so it cannot run a start command" }
        let said = firstSentence(detail)
        for (server, says) in meanings where said.range(of: server, options: .regularExpression) != nil {
            return said.replacingOccurrences(of: server, with: says, options: .regularExpression)
        }
        return said.isEmpty ? nil : upper(said)
    }

    private static func upper(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// Up to the first full stop, as the server cuts it.
    private static func firstSentence(_ text: some StringProtocol) -> String {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines).prefix { $0 != "\n" }
        var said = (line.range(of: ". ").map { String(line[..<$0.lowerBound]) } ?? String(line)).trimmingCharacters(in: .whitespaces)
        if said.hasSuffix(".") { said.removeLast() }
        return said
    }
}

/// The sizes of a card at a scale. Its text never gets smaller than can be read: from afar it grows
/// on the card instead, and in the end it is all there is.
struct CardSizes: Equatable {
    /// How large the card is laid out.
    let scale: CGFloat
    private var z: CGFloat { min(1, scale) }

    var distance: MapDistance { MapDistance(scale) }
    var width: CGFloat { MapLayout.cardWidth * scale }
    var height: CGFloat { MapLayout.cardHeight * scale }
    var corner: CGFloat { Corner.card * scale }
    var name: CGFloat { distance <= .names ? 11 : 16 * scale * max(1, 0.8125 / z) }
    var line: CGFloat { 13 * scale * max(1, 0.923 / z) }
    /// Small letters stand apart by themselves. The dashboard makes large ones small, and more of them fit.
    var lineTracking: CGFloat { -0.1 * (max(1, 0.923 / z) - 1) * line }
    var logo: CGFloat { scale * min(2.1, max(1, 0.6 / z)) }
    var state: CGFloat { scale * min(2.4, max(1, 0.8 / z)) }
    /// Rims and rings, which would vanish if they shrank with the rest.
    var rim: CGFloat { scale * max(1, 0.8 / z) }
}

/// A service on the map (docs/design.md, "The map"): what it is, the one thing to know about it now,
/// and a dot. The rest is inside, one press closer. The disk it keeps hangs under its card.
///
/// It is only looked at: the map knows where its cards are, and takes every press itself.
struct ServiceCard: View, Equatable {
    let face: CardFace
    let scale: CGFloat
    var hovered = false
    var pressed = false
    var held = false
    /// The keys are on it.
    var ringed = false
    /// Its page lies over it, or is on its way.
    var away = false
    var diskAway = false
    var many = false
    /// Nothing lies over the map.
    var watched = true
    /// What VoiceOver does instead of a press: opens the service, or its disk.
    var open: (_ disk: Bool) -> Void = { _ in }
    @Environment(\.isAway) private var unanswered

    nonisolated static func == (a: ServiceCard, b: ServiceCard) -> Bool {
        a.face == b.face && a.scale == b.scale && a.hovered == b.hovered && a.pressed == b.pressed && a.held == b.held && a.ringed == b.ringed
            && a.away == b.away && a.diskAway == b.diskAway && a.many == b.many && a.watched == b.watched
    }

    var body: some View {
        let sizes = CardSizes(scale: scale)
        ZStack(alignment: .top) {
            if let disk = face.disk { DiskStrip(disk: disk, sizes: sizes, open: { open(true) }).opacity(diskAway ? 0 : 1) }
            CardWords(face: face, sizes: sizes)
                .frame(width: sizes.width, height: sizes.height)
                .background { ground(sizes) }
                .overlay {
                    if let phase = face.phase, watched { Ring(phase: phase, scale: scale, many: many) }
                }
                .overlay {
                    if ringed {
                        RoundedRectangle(cornerRadius: sizes.corner + 4 * sizes.rim, style: .continuous)
                            .stroke(.fg, lineWidth: 2 * sizes.rim).padding(-4 * sizes.rim)
                    }
                }
                .scaleEffect(pressed && !held ? 0.985 : 1)
                .animation(.press, value: pressed)
                .opacity(away ? 0 : 1)
                .contentShape(.rect(cornerRadius: sizes.corner, style: .continuous))
                #if os(macOS)
                .help(unsaid(sizes.distance))
                #endif
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(face.spoken)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { open(false) }
                .accessibilityIdentifier("service-\(face.name)")
        }
        .frame(width: sizes.width, height: (face.disk == nil ? MapLayout.cardHeight : MapLayout.withVolume) * scale, alignment: .top)
        .scaleEffect(held ? 1.02 : 1)
        .animation(.surface, value: held)
    }

    /// What it leaves out, or cuts, from afar.
    private func unsaid(_ distance: MapDistance) -> String {
        [distance == .away || distance < .middle && face.name.count > 13 ? face.name : nil, distance < .middle ? face.line?.text : nil].compactMap { $0 }.joined(separator: " · ")
    }

    private func ground(_ sizes: CardSizes) -> some View {
        let loud = sizes.distance <= .far && face.trouble && !unanswered
        return MapGround(sizes: sizes, lift: held ? 2 : hovered ? 1 : 0,
                         rim: loud ? (face.line?.tone == .danger ? .failed : .work) : held || hovered ? .borderStrong : .border)
            .animation(.surface, value: hovered)
    }

    /// The ring asks for motion: without it the words say the same.
    private struct Ring: View {
        let phase: RingPhase
        let scale: CGFloat
        let many: Bool
        @Environment(\.accessibilityReduceMotion) private var still
        @Environment(\.isAway) private var away

        var body: some View {
            if !still, !away { DeployRing(phase: phase, scale: scale, many: many).allowsHitTesting(false).accessibilityHidden(true) }
        }
    }
}

/// The ground of a card, its hairline and its shadow, at the scale it is drawn at.
struct MapGround: View {
    let sizes: CardSizes
    /// How far it is picked up: it lies there, the pointer is on it, or a hand has it.
    let lift: Int
    let rim: Ink
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let s = sizes.scale, dark = scheme == .dark
        let (blur, y, spread): (CGFloat, CGFloat, CGFloat) = lift == 2 ? (48, 24, 16) : lift == 1 ? (36, 16, 14) : (24, 8, 12)
        ZStack {
            // What casts the shadow lies under the card, in its colour, so it never shows.
            RoundedRectangle(cornerRadius: max(0, sizes.corner - spread * s), style: .continuous)
                .fill(.surface)
                .padding(spread * s)
                .shadow(color: .black.opacity(dark ? 0.8 : 0.2), radius: blur / 2 * s, y: y * s)
            RoundedRectangle(cornerRadius: sizes.corner + sizes.rim, style: .continuous).fill(rim).padding(-sizes.rim)
                .shadow(color: .black.opacity(0.04), radius: s, y: s)
            RoundedRectangle(cornerRadius: sizes.corner, style: .continuous).fill(.surface)
        }
        .accessibilityHidden(true)
    }
}

/// What a card says: on the card, and on the page that grows out of it for its first steps.
struct CardWords: View {
    let face: CardFace
    let sizes: CardSizes

    var body: some View {
        let s = sizes.scale, distance = sizes.distance
        HStack(spacing: 14 * s) {
            if distance != .names {
                MapMark(mark: face.mark, size: 28 * sizes.logo).frame(width: 32 * sizes.logo, height: 32 * sizes.logo).opacity(face.off ? 0.45 : 1)
            }
            if distance != .away {
                VStack(alignment: distance == .names ? .center : .leading, spacing: 0) {
                    Text(face.name).font(.system(size: sizes.name, weight: .semibold)).tracking(-0.01 * sizes.name)
                        // From afar, where the line is gone, the name says that something waits.
                        .foregroundStyle(distance < .middle && face.line?.tone == .change ? .change : face.off ? .fgMuted : .fg)
                        .lineLimit(nameLines)
                        .minimumScaleFactor(distance == .far ? 0.85 : 1)
                    if let line = face.line, distance >= .middle {
                        words(line)
                            .font(.system(size: sizes.line)).tracking(sizes.lineTracking).foregroundStyle(line.ink)
                            .lineLimit(distance == .near && face.trouble ? 2 : 1)
                            .padding(.top, 0.25 * sizes.line)
                            .transition(.opacity)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: distance == .names ? .center : .leading)
                // Only two lines of words need to keep that far from the dot: a single one has room for an address.
                .padding(.trailing, distance >= .far && !face.trouble ? -10 * s : 0)
                .animation(.surface, value: face.line == nil || distance < .middle)
            }
            if distance >= .middle || (distance == .far && (face.phase != nil || face.word.tone != .success)) {
                StateMark(face: face, size: sizes.state)
            }
        }
        .padding(.leading, (distance == .away ? 0 : distance == .names ? 12 : 18) * s)
        .padding(.trailing, (distance == .away ? 0 : distance == .names ? 12 : 16) * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(alignment: .bottom) {
            if let pulse = face.pulse, distance >= .middle { PulseShape(values: pulse).fill(.fg.opacity(0.07)).frame(height: 16 * s) }
        }
        .clipShape(.rect(cornerRadius: sizes.corner, style: .continuous))
    }

    /// A long name takes a second line wherever nothing else needs its room.
    private var nameLines: Int {
        switch sizes.distance {
        case .near: face.trouble ? 1 : 2
        case .middle: face.line == nil ? 2 : 1
        // One word is not cut in two for want of a few letters: it gets a little smaller.
        case .far: sizes.scale >= 0.42 && face.name.contains(where: { " -_.".contains($0) }) ? 2 : 1
        case .names, .away: 1
        }
    }

    private func words(_ line: CardFace.Line) -> some View {
        HStack(spacing: 0) {
            Text(line.text).id(line.text).transition(.opacity)
            if let since = line.since { Text(verbatim: " · ").layoutPriority(1); Elapsed(since: since).layoutPriority(1) }
        }
        .animation(.surface, value: line.text)
    }
}

/// The mark of what a service is.
private struct MapMark: View {
    let mark: CardFace.Mark
    let size: CGFloat

    var body: some View {
        ServiceIcon(kind: mark.kind, template: mark.template, icon: mark.icon, sourceType: mark.source, repo: mark.repo, image: mark.image, size: size)
            .accessibilityHidden(true)
    }
}

/// How it is, as a dot. A deploy that went well leaves a check there for a moment.
private struct StateMark: View {
    let face: CardFace
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isAway) private var away

    var body: some View {
        let checks = !still && !away && (face.phase == .live || face.phase == .gone && face.word.tone == .success)
        ZStack {
            Circle().fill(away ? Tone.neutral.dot : face.word.busy ? .work : face.phase == .live && !still ? .live : face.word.tone.dot)
                .frame(width: 8 * size, height: 8 * size)
                // Only its size takes time: its colour is what is so now.
                .animation(face.phase == .live ? .easeIn(duration: 0.12).delay(0.56) : .surface) { $0.scaleEffect(face.phase == .live && !still ? 0 : 1) }
            if checks {
                MapCheck(size: 16 * size)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.16), value: checks)
        .frame(width: 16 * size, height: 16 * size)
        .help(face.word.label)
    }
}

/// The check, drawn as the ring closes.
private struct MapCheck: View {
    let size: CGFloat
    @State private var there = false
    @State private var drawn = false

    var body: some View {
        Path { p in
            let s = size / 16
            p.move(to: CGPoint(x: 3.5 * s, y: 8.5 * s))
            p.addLine(to: CGPoint(x: 6.5 * s, y: 11.5 * s))
            p.addLine(to: CGPoint(x: 12.5 * s, y: 4.5 * s))
        }
        .trim(from: 0, to: drawn ? 1 : 0)
        .stroke(.live, style: StrokeStyle(lineWidth: size / 8, lineCap: .round, lineJoin: .round))
        .frame(width: size, height: size)
        .scaleEffect(there ? 1 : 0.6)
        .opacity(there ? 1 : 0)
        .onAppear {
            withAnimation(.settle.delay(0.62)) { there = true }
            withAnimation(Motion.easeOutSoft.over(0.32).delay(0.64)) { drawn = true }
        }
        .accessibilityHidden(true)
    }
}

/// The disk a service keeps, under its card.
private struct DiskStrip: View {
    let disk: CardFace.Disk
    let sizes: CardSizes
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        let s = sizes.scale
        Rectangle().fill(.clear)
            .overlay { DiskWords(disk: disk, sizes: sizes, lit: hovered).padding(.top, 20 * s) }
            .frame(width: sizes.width, height: 53 * s)
            .background(.surface2, in: .rect(bottomLeadingRadius: sizes.corner, bottomTrailingRadius: sizes.corner, style: .continuous))
            .contentShape(.rect)
            .padding(.top, 60 * s)
            .onHover { hovered = $0 }
            .animation(.press, value: hovered)
            .help(disk.path ?? "")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Volume \(disk.name)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, open)
    }
}

struct DiskWords: View {
    let disk: CardFace.Disk
    let sizes: CardSizes
    var lit = false

    var body: some View {
        HStack(spacing: 8 * sizes.scale) {
            if sizes.distance >= .middle {
                DSIconShape(icon: .hardDrive).stroke(style: StrokeStyle(lineWidth: 1.75 * 14 * sizes.scale / 24, lineCap: .round, lineJoin: .round))
                    .frame(width: 14 * sizes.scale, height: 14 * sizes.scale)
                Text(disk.name).font(.system(size: sizes.line)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(lit ? .fg : .fgMuted)
        .padding(.horizontal, 20 * sizes.scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Minutes and seconds since a moment, counting: "1:42".
struct Elapsed: View {
    let since: Date

    var body: some View {
        Ticking(from: since, every: 1) { now in
            let s = max(0, Int(now.timeIntervalSince(since)))
            Text(s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)).monospacedDigit()
        }
    }
}

/// The last hour of a service that answers requests: a pale shape along the foot of its card, to
/// feel rather than to read.
struct PulseShape: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        guard values.count > 1 else { return Path() }
        // Three minutes to a point.
        let smooth = values.indices.map { i in (values[max(0, i - 1)] + values[i] + values[min(values.count - 1, i + 1)]) / 3 }
        guard let peak = smooth.max(), peak > 0 else { return Path() }
        let unit = rect.height / 16
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for (i, y) in smooth.enumerated() {
            path.addLine(to: CGPoint(x: rect.minX + rect.width * CGFloat(i) / CGFloat(smooth.count - 1), y: rect.maxY - (1 + CGFloat(y / peak) * 13) * unit))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
