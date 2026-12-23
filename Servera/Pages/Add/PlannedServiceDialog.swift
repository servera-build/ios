import SwiftUI

/// What will be set for one service of the file, and the two things a person may decide about it.
struct PlannedServiceDialog: View {
    let work: ComposeImport
    let name: String
    /// Leads to where a private image gets its registry.
    let sources: () -> Void
    @State private var all = false
    @Environment(\.isWide) private var wide

    var body: some View {
        if let s = work.service(name) {
            DialogFrame(s.shownName) {
                DialogScroll {
                    VStack(alignment: .leading, spacing: 32) {
                        behind(s)
                        setup(s)
                        variables(s)
                        moot(s)
                    }
                }
            }
        }
    }

    // MARK: Settings

    private func setup(_ s: ComposeService) -> some View {
        let bucket = s.database == "bucket"
        let limits = [s.cpus.map { "\($0.formatted()) CPU" }, s.memoryMB.map { "\($0) MB" }].compactMap { $0 }.joined(separator: " · ")
        return Pane {
            if s.database != nil, s.build == nil {
                Row(bucket ? "Servera Bucket" : "Managed Database", note: s.managed ? (wide || bucket ? nil : s.becomes) : "Runs \(s.image) as it is, without backups", value: wide && s.managed && !bucket ? s.becomes : nil) {
                    Toggle(isOn: Binding(get: { s.managed }, set: { on in
                        // A database has no domain: what was public over HTTP starts private.
                        choose { $0.managed = on; $0.public = on && s.public == "domain" ? "" : nil }
                    })) { EmptyView() }
                    .toggleStyle(.design).accessibilityLabel(bucket ? "Servera Bucket" : "Managed Database")
                }
            } else if s.build == nil {
                Fact("Image", s.image, note: imageNote(s), warns: s.missingImage != nil)
                    .environment(\.openURL, OpenURLAction { _ in sources(); return .handled })
            }
            if let build = s.build {
                let root = build.context.isEmpty || build.context == "." ? "" : ", with \(build.context) as its root directory"
                Row("Repository", note: "Connect it after the import\(root)", tone: .warning)
            }
            // A build has no image to run yet, and a bucket is reached through the storage's own address.
            if s.build == nil, !s.isBucket {
                Row("Address", stacks: true) {
                    Segmented("Address", selection: Binding(get: { s.public }, set: { to in choose { $0.public = to } }),
                              options: (s.managed ? [] : [("domain", "Domain")]) + [("tcp", "TCP Proxy"), ("", "Private")])
                }
            }
            if !s.managed, let port = s.port { Fact("Port", String(port)) }
            if let command = s.startCommand { Fact("Start Command", Pattern.replace("^exec ", in: command, with: ""), lang: .shell) }
            if let path = s.healthcheckPath { Fact("Health Check", path) }
            if let replicas = s.replicas, replicas > 1 { Fact("Replicas", String(replicas)) }
            if !limits.isEmpty { Fact("Limits", limits) }
            if !s.managed, let restart = s.restart, !["always", "unless-stopped"].contains(restart) { Fact("Restart", restart) }
            if let user = s.user { Fact("User", user) }
            if let directory = s.workingDir { Fact("Working Directory", directory) }
            if let shared = s.shmSizeMB { Fact("Shared Memory", "\(shared) MB") }
            ForEach(s.volumes ?? [], id: \.self) { v in
                Fact("Volume", v.path, note: v.bind == true ? AttributedString("Starts empty: \(v.source ?? "its directory") stays behind") : nil, warns: true)
            }
        }
    }

    private func choose(_ change: (inout ComposeChoice) -> Void) {
        var choice = work.choices[name] ?? ComposeChoice()
        change(&choice)
        withAnimation(.surface) { work.choices[name] = choice }
    }

    /// Why an image cannot be pulled, and where a private one gets its registry; or why an S3 server
    /// could not become a bucket.
    private func imageNote(_ s: ComposeService) -> AttributedString? {
        guard let why = s.missingImage?.why else { return s.notCarried?.first { $0.what == "bucket" }.map { AttributedString($0.why.sentenceStart) } }
        guard why.hasPrefix("its registry") else { return AttributedString(why.sentenceStart) }
        var place = AttributedString("Sources")
        place.link = URL(string: "servera:sources")
        place.underlineStyle = .single
        return "Its registry does not have it. For a private image, add the registry in " + place
    }

    // MARK: Variables

    @ViewBuilder
    private func variables(_ s: ComposeService) -> some View {
        let first = 8
        let list = s.variables.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        // A few more than that are shown at once.
        let shown = all || list.count <= first + 4 ? list : Array(list.prefix(first))
        if !list.isEmpty {
            Pane("Variables") {
                ForEach(shown, id: \.key) { key, value in
                    VariableLine(name: key, value: value, was: s.rewrites?.first { $0.variable == key }?.from,
                                 open: work.variables.first { value == "${\($0.name)}" && (work.typed[$0.name] ?? "").isBlank }, services: work.services)
                }
                if shown.count < list.count { ActionRow("Show \(list.count - shown.count) More") { withAnimation(.panel) { all = true } } }
            }
        }
    }

    /// A variable as the service gets it, told as in its Variables. A secret is hidden until it is
    /// pressed; a changed one says what it was.
    private struct VariableLine: View {
        let name: String
        let value: String
        let was: String?
        /// The file's own variable it waits for.
        let open: ComposePlan.Variable?
        /// All that come, for the references between them.
        let services: [ComposeService]
        @State private var seen = false
        @Environment(\.isWide) private var wide

        private var secret: Bool {
            open == nil && !value.isEmpty && !value.contains("${") && Pattern.has("(password|passwd|secret|token|_key$|^key$|apikey|api_key|private)", name, caseless: true)
        }

        var body: some View {
            if secret {
                Button { seen.toggle() } label: { line }.buttonStyle(RowPressStyle()).accessibilityLabel("\(seen ? "Hide" : "Show") \(name)")
            } else {
                line.help(was.map { "\($0) in the file" } ?? "")
            }
        }

        private var line: some View {
            let layout = wide ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 20)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            return layout {
                Text(name.replacingOccurrences(of: "_", with: "_\u{200B}")).type(.caption, .medium, mono: true).foregroundStyle(.fg)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: wide ? 200 : nil, alignment: .leading)
                    .accessibilityLabel(name)
                said.frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 20)
            .padding(.vertical, wide ? 14 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }

        @ViewBuilder
        private var said: some View {
            if let open {
                let made = ComposeValues.madeHere(open)
                Text(made ? "Generated" : "Needs a value").type(.caption).foregroundStyle(made ? .fgSubtle : .warning)
            } else if value.isEmpty {
                Text("Empty").type(.caption).foregroundStyle(.fgSubtle)
            } else if secret, !seen {
                MaskedValue()
            } else {
                Wrap(gap: 6, line: 4) {
                    ForEach(Array(Reference.split(value).enumerated()), id: \.offset) { _, part in
                        if let r = part.reference { path(r) } else { plain(part.text) }
                    }
                }
            }
        }

        private func plain(_ text: String) -> some View {
            CodeText(text, .value).type(.caption, mono: true).foregroundStyle(.fgMuted).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }

        private func path(_ r: Reference) -> some View {
            let service = services.first { Reference.same($0.slug, r.scope) || Reference.same($0.shownName, r.scope) }
            let scope = Text(r.scope.isEmpty ? "" : "\(r.scope).\u{200B}").foregroundStyle(.fgMuted)
            let key = Text(r.key.replacingOccurrences(of: "_", with: "_\u{200B}")).foregroundStyle(.fg)
            return HStack(spacing: 6) {
                if let service { service.icon(size: 16).frame(width: 16, height: 16).accessibilityHidden(true) }
                Text("\(scope)\(key)").type(.caption, mono: true).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Left behind

    /// What of the file is missed, each with why. What has a row of its own is said there.
    @ViewBuilder
    private func behind(_ s: ComposeService) -> some View {
        let lost = (s.notCarried ?? []).filter { $0.isMissed && !$0.isVolume }
        if !lost.isEmpty {
            Pane("Stays behind") { ForEach(lost, id: \.self) { Row($0.what.sentenceStart, note: $0.why.sentenceStart) } }
        }
    }

    /// And what is not, in one line.
    @ViewBuilder
    private func moot(_ s: ComposeService) -> some View {
        let moot = (s.notCarried ?? []).filter { n in !n.isMissed && !n.isVolume && n.what != "bucket" && !["build: ", "image "].contains { n.what.hasPrefix($0) } }
        if !moot.isEmpty {
            Text("Not needed here: \(moot.map(\.what).joined(separator: ", "))").type(.caption).foregroundStyle(.fgMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4).padding(.top, -12)
                .help(moot.map { "\($0.what): \($0.why)" }.joined(separator: "\n"))
        }
    }
}

/// A setting that is only read here, as it is written: a long one takes lines of its own.
private struct Fact: View {
    let label: String
    let value: String
    var note: AttributedString?
    var warns = false
    var lang: Syntax.Lang?

    init(_ label: String, _ value: String, note: AttributedString? = nil, warns: Bool = false, lang: Syntax.Lang? = nil) {
        self.label = label
        self.value = value
        self.note = note
        self.warns = warns
        self.lang = lang
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 24) {
                    name
                    Spacer(minLength: 0)
                    said.fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) { name; said.fixedSize(horizontal: false, vertical: true) }
            }
            if let note { Text(note).type(.caption).foregroundStyle(warns ? .warning : .fgMuted).tint(Ink.warning.color()).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
        .accessibilityElement(children: note?.runs.contains { $0.link != nil } == true ? .contain : .combine)
    }

    private var name: some View { Text(label).type(.body, .medium).foregroundStyle(.fg).fixedSize() }
    private var said: some View { CodeText(value, lang ?? .text).type(.caption, mono: true).foregroundStyle(.fgMuted).textSelection(.enabled) }
}
