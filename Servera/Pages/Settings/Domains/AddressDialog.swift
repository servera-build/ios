import SwiftUI

/// Changing the installation's addresses, walked through: the names, the DNS records to make for
/// them, and the move, which a person confirms once both names answer here. It can be closed on the
/// way: the rows say how far it is, and open it where it stands.
struct AddressDialog: View {
    let domains: InstallationDomains
    /// The services' address was pressed, not the dashboard's.
    let base: Bool
    let changed: (InstallationDomains?) async -> Void
    /// The last check is seen before the next step takes its place.
    @State private var seen: Bool

    init(domains: InstallationDomains, base: Bool, changed: @escaping (InstallationDomains?) async -> Void) {
        self.domains = domains
        self.base = base
        self.changed = changed
        _seen = State(initialValue: Self.ready(domains))
    }

    /// One that moves by itself needs a person only when it could not.
    private static func ready(_ d: InstallationDomains) -> Bool { d.movesByItself ? d.move?.error != nil : d.move?.proven == true }

    var body: some View {
        Group {
            if domains.move == nil {
                NamesStep(domains: domains, base: base, changed: changed)
            } else if Self.ready(domains), seen {
                MoveStep(domains: domains, changed: changed)
            } else {
                RecordsStep(domains: domains, changed: changed)
            }
        }
        .transition(.opacity)
        .animation(.surface, value: seen)
        .animation(.surface, value: domains.move == nil)
        .task(id: Self.ready(domains)) {
            guard Self.ready(domains), !seen else { return }
            try? await Task.sleep(for: .seconds(1.4))
            seen = true
        }
    }
}

/// The names: one domain for both, or each of its own.
private struct NamesStep: View {
    let domains: InstallationDomains
    let base: Bool
    let changed: (InstallationDomains?) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWide) private var wide
    @State private var domain = ""
    @State private var each: Bool
    @State private var ownPanel: String
    @State private var ownBase: String
    @State private var check: DomainNamesCheck?
    @State private var failure: String?

    init(domains: InstallationDomains, base: Bool, changed: @escaping (InstallationDomains?) async -> Void) {
        self.domains = domains
        self.base = base
        self.changed = changed
        _each = State(initialValue: !domains.free)
        _ownPanel = State(initialValue: domains.panel)
        _ownBase = State(initialValue: "*.\(domains.base)")
    }

    private var target: DomainNames { each ? DomainNames(panel: ownPanel, base: ownBase) : DomainNames(under: domain) }
    private var changes: Bool {
        !target.panel.isEmpty && !target.base.isEmpty && (target.panel != domains.panel || target.base != domains.base)
    }
    private func problem(_ field: String) -> String? { check?.problems?.first { $0.field == field }?.message.asSentence }

    var body: some View {
        DialogFrame(domains.free ? "Use Your Own Domain" : "Change Addresses", text: "Nothing changes until the new names answer here.") {
            VStack(alignment: .leading, spacing: 20) {
                if each {
                    FormField("Dashboard", error: problem("panel"), wants: problem("panel") ?? (target.panel.isEmpty ? "Enter a name" : nil)) {
                        Field("Dashboard", text: $ownPanel, prompt: "servera.example.com", wrong: problem("panel") != nil, focusesFirst: !base).addressWords()
                    }
                    FormField("New services", error: problem("base"), wants: problem("base") ?? (target.base.isEmpty ? "Enter a name" : nil)) {
                        Field("New services", text: $ownBase, prompt: "*.apps.example.com", wrong: problem("base") != nil, focusesFirst: base).addressWords()
                    }
                    .overlay(alignment: .topTrailing) { takes }
                } else {
                    let wrong = problem("panel") ?? problem("base")
                    FormField("Domain", error: wrong, wants: wrong ?? (domain.trimmingCharacters(in: .whitespaces).isEmpty ? "Enter a domain" : nil)) {
                        Field("Domain", text: $domain, prompt: "example.com", wrong: wrong != nil, focusesFirst: true).addressWords()
                    }
                    preview
                }
                if let check, check.valid, check.certificateWarning {
                    Text("Certificates for so many names can take days, because Let’s Encrypt issues a limited number a week. The old names answer meanwhile.")
                        .type(.body).foregroundStyle(.warning).fixedSize(horizontal: false, vertical: true).transition(.opacity)
                }
                RedLine(failure)
            }
        } footer: {
            if wide, !each { Button("Choose Each Name", action: chooseEach).buttonStyle(.pill(.ghost)).modifier(AsideButton()) }
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Continue", .primary) { await stage() }.keyboardShortcut(.defaultAction)
        }
        // Asked a moment after typing stops: a name half typed is not worth asking about.
        .task(id: target) {
            check = nil
            failure = nil
            guard changes else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            do {
                let answer: DomainNamesCheck = try await session.client.post("/settings/domains/check", body: target)
                if !Task.isCancelled { withAnimation(.surface) { check = answer } }
            } catch { if !Task.isCancelled { failure = error.said } }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                line("Dashboard", target.panel.isEmpty ? "servera.example.com" : target.panel)
                line("New services", "*.\(target.base.isEmpty ? "apps.example.com" : target.base)", services: true)
            }
            .type(.body)
            // On a phone the foot has no room beside its two buttons.
            if !wide { Button("Choose Each Name", action: chooseEach).buttonStyle(.pill(.ghost, .small)).padding(.leading, -14) }
        }
    }

    private func chooseEach() {
        (ownPanel, ownBase) = target.panel.isEmpty ? ("", "") : (target.panel, "*.\(target.base)")
        withAnimation(.surface) { each = true }
    }

    private func line(_ label: String, _ name: String, services: Bool = false) -> some View {
        GridRow {
            Text(label).foregroundStyle(.fgMuted)
            Text(name).foregroundStyle(target.panel.isEmpty ? .fgSubtle : .fg).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if wide, services { takes }
        }
    }

    /// What the new services' name takes with it.
    @ViewBuilder private var takes: some View {
        if let check, check.valid, let n = check.renames?.count, n > 0 {
            Text("\(Format.plural(n, "service address changes", "service addresses change")) too").type(.caption).foregroundStyle(.fgMuted).transition(.opacity)
        }
    }

    private func stage() async {
        guard changes else { return dismiss() }
        failure = nil
        do { await changed(try await session.client.post("/settings/domains/move", body: target)) } catch { failure = error.said }
    }
}

/// The records to make, each with how it stands: looked for again and again while this is open.
private struct RecordsStep: View {
    let domains: InstallationDomains
    let changed: (InstallationDomains?) async -> Void
    @Environment(\.isWide) private var wide
    @Environment(\.dismiss) private var dismiss
    /// Where the column of names begins.
    @State private var nameEdge: CGFloat = 0

    private var names: [InstallationDomains.NewName] { domains.newNames }
    private var recorded: Bool { names.contains { !$0.records.isEmpty } }
    private var one: Bool { names.reduce(0) { $0 + $1.records.count } == 1 }

    var body: some View {
        DialogFrame(domains.tunnel ? "Setting Up the New Names" : one ? "Make This DNS Record" : "Make These DNS Records", text: text) {
            if wide { table } else { list }
        } footer: {
            CancelMove(changed: changed)
            Button("Close") { dismiss() }.dialogButton(leaves: true)
        }
        .animation(.surface, value: names)
    }

    private var text: String {
        if domains.tunnel { return "Servera makes their DNS records through the Cloudflare Tunnel." }
        let zone = DomainNames.shared(names.map(\.name)).map { "Where \($0) is managed. " } ?? ""
        return "\(zone)Servera looks for \(one ? "it" : "them") and \(domains.movesByItself ? "moves there" : "goes on") by itself."
    }

    /// The words of the form they go into, over their columns.
    private var table: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
            if recorded {
                GridRow {
                    Text("Type")
                    Text("Name").onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("records")).minX } action: { nameEdge = $0 }
                    Text("Value")
                    Text("")
                }
                .type(.caption).foregroundStyle(.fgSubtle).padding(.bottom, 8)
            }
            ForEach(names) { name in
                if recorded || name.id != names.first?.id { Hairline().gridCellUnsizedAxes(.horizontal).padding(.bottom, 6) }
                ForEach(Array(name.records.enumerated()), id: \.offset) { i, record in
                    GridRow {
                        Text(record.type).type(.body).foregroundStyle(.fgMuted)
                        CopiedValue(name.name).frame(maxWidth: .infinity, alignment: .leading)
                        CopiedValue(record.value)
                        if i == 0 { StandingWord(standing: name.standing).fixedSize() } else { Text("") }
                    }
                }
                if name.records.isEmpty {
                    HStack(spacing: 16) {
                        Text(name.name).type(.body, .medium).foregroundStyle(.fg).frame(maxWidth: .infinity, alignment: .leading)
                        StandingWord(standing: name.standing).fixedSize()
                    }
                    .frame(minHeight: 32)
                }
                if let fix = name.standing.fix {
                    // Under the name it is about.
                    Text(fix).type(.caption).foregroundStyle(.warning).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, name.records.isEmpty ? 0 : nameEdge).padding(.top, 2).gridCellUnsizedAxes(.horizontal)
                }
                Color.clear.frame(height: 10).gridCellUnsizedAxes(.horizontal)
            }
        }
        .coordinateSpace(.named("records"))
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(names) { name in
                if name.id != names.first?.id { Hairline() }
                VStack(alignment: .leading, spacing: 4) {
                    if name.records.isEmpty { Text(name.name).type(.body, .medium).foregroundStyle(.fg) }
                    ForEach(Array(name.records.enumerated()), id: \.offset) { _, record in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(record.type).type(.body).foregroundStyle(.fgMuted).frame(minWidth: 44, alignment: .leading)
                            VStack(alignment: .leading, spacing: 0) {
                                CopiedValue(name.name)
                                CopiedValue(record.value)
                            }
                        }
                    }
                    StandingWord(standing: name.standing).padding(.leading, name.records.isEmpty ? 0 : 56)
                    if let fix = name.standing.fix {
                        Text(fix).type(.caption).foregroundStyle(.warning).fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, name.records.isEmpty ? 0 : 56)
                    }
                }
                .padding(.vertical, 14)
            }
        }
    }
}

/// One field of a record, to take to the form it goes into.
struct CopiedValue: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(spacing: 2) {
            Text(text.breaking).type(.body).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true)
            CopyButton(text, label: "Copy \(text)")
        }
    }
}

private struct StandingWord: View {
    let standing: NameStanding

    var body: some View {
        HStack(spacing: 8) {
            if standing.is == .ready { DrawnCheck().foregroundStyle(.success) } else { Dot(.warning, busy: standing.is == .waiting).frame(width: 16) }
            Text(standing.says).type(.body).foregroundStyle(.fgMuted)
        }
        .id(standing.says)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
    }
}

private struct CancelMove: View {
    let changed: (InstallationDomains?) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        WorkButton("Cancel Move", .ghost) {
            try await session.client.delete("/settings/domains/move")
            dismiss()
            await changed(nil)
        }
        .modifier(AsideButton())
    }
}

/// The move itself: what happens, and who lets it.
private struct MoveStep: View {
    let domains: InstallationDomains
    let changed: (InstallationDomains?) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var proof: Proof?
    @State private var identity = Identity()
    @State private var told = false
    @State private var servers = 1
    @State private var failure: String?

    var body: some View {
        if let m = domains.move {
            let panelMoves = m.panel != domains.panel
            let url = "\(domains.panelUrl.hasPrefix("http://") ? "http" : "https")://\(m.panel)"
            let tellFirst = panelMoves && domains.signInProviders > 0
            DialogFrame("Move to \(panelMoves ? m.panel : "*.\(m.base)")?") {
                VStack(alignment: .leading, spacing: 24) {
                    RedLine(m.error?.asSentence)
                    NumberedSteps(steps(m, panelMoves: panelMoves))
                    if tellFirst {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Your sign-in \(domains.signInProviders == 1 ? "provider has" : "providers have") to know the new address first. For SAML, the entity ID and the addresses are under \(url)/api/v1/auth/saml/.")
                                .type(.body).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true)
                            CopyField("\(url)/api/v1/auth/sso/callback")
                            WantsLine("I added it", told ? nil : "Add it there first") { PickList { TickLine("I added it", on: told) { told.toggle() } } }
                        }
                    }
                    OwnerFields(identity: $identity, failure: failure, first: !tellFirst)
                }
            } footer: {
                CancelMove(changed: changed)
                Button("Not Now") { dismiss() }.dialogButton(leaves: true)
                WorkButton("Move", .primary) { await commit() }.keyboardShortcut(.defaultAction)
            }
            .modifier(Asking(proof: $proof))
            .task { if panelMoves, let nodes: [Empty] = try? await session.client.get("/nodes") { servers = nodes.count } }
        }
    }

    private func steps(_ m: InstallationDomains.Move, panelMoves: Bool) -> [String] {
        var out: [String] = []
        if panelMoves {
            let passkeys = (domains.passkeys ?? 0) > 0
            out.append("The dashboard moves there, and this app with it. In a browser you sign in once at the new address\(passkeys ? ", with your password" : "").\(servers > 1 ? " Your other servers follow by themselves." : "")")
            if passkeys { out.append("Passkeys made at \(domains.panel) do not work there.") }
        }
        if m.base != domains.base {
            out.append(m.renames > 0
                ? "\(Format.plural(m.renames, "service address changes", "service addresses change")) to \(m.renames == 1 ? "a name" : "names") under \\*.\(m.base)."
                : "New services get their addresses under \\*.\(m.base).")
        }
        out.append("The old addresses keep answering until you retire them, and you can move back.")
        return out
    }

    private struct Commit: Encodable, Sendable { let password: String; let code: String; let signInReady: Bool }

    private func commit() async {
        guard let proof else { return }
        failure = nil
        let who = identity.trimmed
        do {
            let d: InstallationDomains = try await proof.run {
                try await session.client.post("/settings/domains/move/commit", body: Commit(password: who.password, code: who.code, signInReady: told))
            }
            dismiss()
            await changed(d)
        } catch is CancellationError {} catch { failure = error.said }
    }
}
