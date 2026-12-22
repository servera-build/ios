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
                        setup(s)
                        variables(s)
                        behind(s)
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
                Fact("Image", s.image)
                if let why = s.missingImage?.why { fault(why) }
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
            if let command = s.startCommand { Fact("Start Command", Pattern.replace("^exec ", in: command, with: "")) }
            if let path = s.healthcheckPath { Fact("Health Check", path) }
            if let replicas = s.replicas, replicas > 1 { Fact("Replicas", String(replicas)) }
            if !limits.isEmpty { Fact("Limits", limits) }
            if !s.managed, let restart = s.restart, !["always", "unless-stopped"].contains(restart) { Fact("Restart", restart) }
            if let user = s.user { Fact("User", user) }
            if let directory = s.workingDir { Fact("Working Directory", directory) }
            if let shared = s.shmSizeMB { Fact("Shared Memory", "\(shared) MB") }
            ForEach(s.volumes ?? [], id: \.self) { v in
                Fact("Volume", v.path, note: v.bind == true ? "Starts empty: \(v.source ?? "its directory") stays behind" : nil)
            }
        }
    }

    private func choose(_ change: (inout ComposeChoice) -> Void) {
        var choice = work.choices[name] ?? ComposeChoice()
        change(&choice)
        withAnimation(.surface) { work.choices[name] = choice }
    }

    /// Why an image cannot be pulled, and where a private one gets its registry.
    @ViewBuilder
    private func fault(_ why: String) -> some View {
        if why.hasPrefix("its registry") {
            Row("Image not found", note: "Its registry does not have it, or it is private", tone: .warning) {
                Button("Add Registry…", action: sources).buttonStyle(.pill(.secondary, .small))
            }
        } else {
            Row("Image not found", note: why.sentenceStart, tone: .warning)
        }
    }

    // MARK: Variables

    @ViewBuilder
    private func variables(_ s: ComposeService) -> some View {
        let first = 6
        let list = s.variables.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        let shown = all || list.count <= first + 1 ? list : Array(list.prefix(first))
        if !list.isEmpty {
            Pane("Variables") {
                ForEach(shown, id: \.key) { key, value in
                    VariableLine(name: key, value: value, was: s.rewrites?.first { $0.variable == key }?.from,
                                 open: work.variables.first { value == "${\($0.name)}" && (work.typed[$0.name] ?? "").isBlank })
                }
                if shown.count < list.count { ActionRow("Show \(list.count - shown.count) More") { withAnimation(.panel) { all = true } } }
            }
        }
    }

    /// A variable as the service gets it. A secret is hidden until it is pressed; a changed one says what
    /// it was.
    private struct VariableLine: View {
        let name: String
        let value: String
        let was: String?
        /// The file's own variable it waits for.
        let open: ComposePlan.Variable?
        @State private var shown = false

        private func hint(_ secret: Bool) -> String { secret || was == nil ? "" : "\(was ?? "") in the file" }

        var body: some View {
            let secret: Bool = Pattern.has("(password|passwd|secret|token|_key$|^key$|apikey|api_key|private)", name, caseless: true)
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                Text(name.replacingOccurrences(of: "_", with: "_\u{200B}")).type(.caption, .medium, mono: true).foregroundStyle(.fg)
                    .accessibilityLabel(name)
                Spacer(minLength: 0)
                if let open {
                    let made = ComposeValues.madeHere(open)
                    Text(made ? "Generated" : "Needs a value").type(.caption).foregroundStyle(made ? .fgMuted : .warning)
                } else if secret, !value.isEmpty, !shown, !value.contains("${") {
                    Button("••••••••") { shown = true }.buttonStyle(.plain).type(.caption).foregroundStyle(.fgMuted)
                        .padding(8).contentShape(.rect).padding(-8)
                        .accessibilityLabel("Show \(name)")
                } else {
                    Text(value.isEmpty ? "\"\"" : value).type(.caption, mono: true).foregroundStyle(.fgMuted)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                        .help(hint(secret))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Left behind

    /// What of the file does not come along: what is missed, each with why, and in one line what is not.
    @ViewBuilder
    private func behind(_ s: ComposeService) -> some View {
        // A build, a missing image and a directory are said in their own rows.
        let left = (s.notCarried ?? []).filter { n in !["build: ", "image ", "host directory "].contains { n.what.hasPrefix($0) } }
        let lost = left.filter(\.isMissed), moot = left.filter { !$0.isMissed }
        if !left.isEmpty {
            Pane(lost.isEmpty ? nil : "Stays behind") {
                ForEach(lost, id: \.self) { Row($0.what.sentenceStart, note: $0.why.sentenceStart) }
                if !moot.isEmpty {
                    Text("Not needed here: \(moot.map(\.what).joined(separator: ", "))").type(.caption).foregroundStyle(.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.vertical, 14)
                        .help(moot.map { "\($0.what): \($0.why)" }.joined(separator: "\n"))
                }
            }
        }
    }
}

/// A setting that is only read here: as it is written, on more lines when it is long.
private struct Fact: View {
    let label: String
    let value: String
    var note: String?

    init(_ label: String, _ value: String, note: String? = nil) {
        self.label = label
        self.value = value
        self.note = note
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                Text(label).type(.body, .medium).foregroundStyle(.fg).fixedSize()
                Spacer(minLength: 0)
                Text(value).type(.caption, mono: true).foregroundStyle(.fgMuted).multilineTextAlignment(.trailing).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note { Text(note).type(.caption).foregroundStyle(.warning).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
