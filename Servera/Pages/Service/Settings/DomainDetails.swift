import SwiftUI

/// What a domain needs, or how it is: the records to make, what is there now, and another look. While
/// it is open it looks by itself until the domain is live.
struct DomainDetails: View {
    let id: UUID
    @Environment(ServiceSettings.self) private var settings
    @Environment(ServiceAddresses.self) private var addresses
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?
    @State private var plan: CloudflarePlan?
    /// Whether the installation is connected to Cloudflare, asked only where it would help.
    @State private var connected: Bool?

    var body: some View {
        if let plan, !plan.done {
            ApplyPlan(domain: id, plan: plan, again: readPlan) { withAnimation(.panel) { self.plan = nil } }
        } else if let domain = addresses.domain(id) {
            details(domain)
                .task { await watch() }
                .task(id: domain.state) { await askCloudflare(domain) }
        }
    }

    private func details(_ domain: ServiceDomain) -> some View {
        let state = domain.condition
        let make = domain.toMake || domain.state == "unchecked" && domain.kind == "custom"
        let byServera = make && domain.cloudflare != nil
        let byCloudflare = make && domain.cloudflare == nil && !(domain.cloudflareZone ?? "").isEmpty && settings.isAdmin
        return DialogFrame(domain.shown.breaking) {
            VStack(alignment: .leading, spacing: 20) {
                let word = HStack(spacing: 10) {
                    Dot(state.tone, busy: state.busy)
                    Text(state.label).type(.body, .medium).foregroundStyle(.fg)
                }
                let checked = domain.dns?.checkedAt.map { Text("Checked \(Format.ago($0))").type(.caption).foregroundStyle(.fgSubtle) }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        word
                        Spacer(minLength: 0)
                        checked
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        word
                        checked
                    }
                }
                let words = words(domain, make: make, byServera: byServera)
                if !words.characters.isEmpty {
                    Text(words).type(.body).lineSpacing(3).foregroundStyle(.fgMuted).tint(Ink.fg.color(on: .over)).fixedSize(horizontal: false, vertical: true)
                        .environment(\.openURL, OpenURLAction { url in
                            guard url.scheme == "servera" else { return .systemAction }
                            dismiss()
                            route.open(settings: .domains)
                            return .handled
                        })
                }
                if !byServera, domain.state != "ready", let records = domain.records, !records.isEmpty { DNSRecords(records: records) }
                if make, let found = domain.found {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Now:").foregroundStyle(.fgMuted)
                        HostName(found).foregroundStyle(.fg).textSelection(.enabled)
                    }
                    .type(.caption)
                }
                if let failure { Text(failure).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true) }
            }
        } footer: {
            WorkButton("Check Again", done: "Checked") { await check() }
            if byCloudflare {
                WorkButton("Set Up with Cloudflare", .primary) { await readPlan() }
            } else {
                Button("Done") { dismiss() }.modifier(MainDialogButton(leaves: true))
            }
        }
    }

    private func words(_ domain: ServiceDomain, make: Bool, byServera: Bool) -> AttributedString {
        let unknown = make && !byServera && domain.isAddressUnknown
        var words = [byServera ? "Its record is in Cloudflare. Public DNS shows it within a few minutes, and Servera looks for it by itself."
            : unknown ? "Servera does not know this server’s public address." : domain.advice]
        if domain.state == "live", let until = domain.dns?.certExpiresAt { words.append("It renews by itself before \(Format.date(until)).") }
        if !make, let cloudflare = domain.cloudflare {
            words.append("Its record was set up through Cloudflare \(Format.ago(cloudflare.appliedAt))\(cloudflare.isProxied ? ", proxied" : "").")
        }
        if let cloudflare = domain.cloudflare, cloudflare.proxy == true {
            words.append(domain.isSettled || cloudflare.proxyHeld == true ? "Cloudflare’s proxy is not back on yet. \(cloudflare.proxyTrouble ?? "")" : CloudflarePlan.proxyWord)
        }
        words.removeAll(where: \.isEmpty)
        var text = AttributedString(words.joined(separator: " ").replacing(domain.shown, with: domain.shown.breaking))
        if unknown, settings.session.isAdmin {
            var link = AttributedString("Tell It")
            link.link = URL(string: "https://github.com/servera-build/servera/blob/main/docs/guides/domains.md#the-record-to-create")
            link.underlineStyle = .single
            text += AttributedString(" ") + link
        }
        if connected == false {
            var link = AttributedString("Connect Cloudflare")
            link.link = URL(string: "servera:cloudflare")
            link.underlineStyle = .single
            text += AttributedString(words.isEmpty ? "" : " ") + link + AttributedString(" and Servera does this for you.")
        }
        return text
    }

    private func check() async {
        do { try await addresses.change(id, "POST", "/check"); failure = nil } catch is CancellationError {
        } catch { failure = error.said }
    }

    private func watch() async {
        while !Task.isCancelled, let domain = addresses.domain(id), !["live", "local"].contains(domain.state) {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { try? await addresses.change(id, "POST", "/check") }
        }
    }

    /// Its DNS is there, and nobody has connected it: that is an installation admin's to do.
    private func askCloudflare(_ domain: ServiceDomain) async {
        guard settings.session.isAdmin, domain.toMake, domain.dns?.dnsHost == "Cloudflare", (domain.cloudflareZone ?? "").isEmpty else { return connected = nil }
        struct Status: Decodable, Sendable { let connected: Bool }
        let status: Status? = try? await settings.client.get("/settings/cloudflare")
        connected = status?.connected
    }

    private func readPlan() async {
        do {
            let plan: CloudflarePlan = try await settings.client.get("/domains/\(id.uuidString)/cloudflare")
            failure = plan.done ? "The records in Cloudflare already lead here." : nil
            withAnimation(.panel) { self.plan = plan }
        } catch { failure = error.said }
    }
}

/// The records to make for a domain, each field ready to be taken to the form it goes into.
private struct DNSRecords: View {
    let records: [ServiceDomain.Record]
    @Environment(\.isWide) private var wide

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if wide {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                    GridRow {
                        Text("Type")
                        Text("Name")
                        Text("Value")
                    }
                    .type(.caption)
                    .foregroundStyle(.fgSubtle)
                    ForEach(records, id: \.self) { record in
                        Hairline()
                        GridRow {
                            Text(record.type).type(.body).foregroundStyle(.fgMuted)
                            field(record.name)
                            field(record.value).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else {
                ForEach(records, id: \.self) { record in
                    if record != records.first { Hairline().padding(.vertical, 8) }
                    ForEach([("Type", record.type), ("Name", record.name), ("Value", record.value)], id: \.0) { label, text in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(label).type(.caption).foregroundStyle(.fgSubtle).frame(width: 56, alignment: .leading)
                            if label == "Type" { Text(text).type(.body).foregroundStyle(.fg).frame(minHeight: 32) } else { field(text) }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    private func field(_ text: String) -> some View {
        HStack(spacing: 2) {
            HostName(text).type(.body).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true)
            // "this server's public IP" is not a value to paste.
            if !text.contains(" ") { CopyButton(text, label: "Copy \(text)") }
        }
    }
}

// MARK: - Through Cloudflare

/// What Servera would change in Cloudflare to set a domain up (ADR 0023).
struct CloudflarePlan: Decodable, Sendable {
    struct Change: Decodable, Sendable {
        let action: String
        let before: ServiceDomain.ProxiedRecord?
        let after: ServiceDomain.ProxiedRecord?
    }
    let changes: [Change]?
    let done: Bool
    let hash: String
    let zone: String
    /// The proxy is on now, and goes back on by itself.
    let proxy: Bool?

    static let proxyWord = "Cloudflare’s proxy goes back on once the domain is live."
}

/// The change, record by record, made only when it is confirmed.
private struct ApplyPlan: View {
    let domain: UUID
    let plan: CloudflarePlan
    /// The records can have changed since they were shown: then the ones there are now are.
    let again: () async -> Void
    let back: () -> Void
    @Environment(ServiceAddresses.self) private var addresses
    @State private var failure: String?

    private static let words = ["create": "Add", "update": "Change", "delete": "Remove", "keep": "Keep"]

    var body: some View {
        let changes = plan.changes ?? [], replaces = changes.contains { $0.before != nil && $0.action != "keep" }
        let text = replaces ? "Only these records of \(addresses.domain(domain)?.hostname ?? "it") change. Move Back puts them back as they were." : "Servera makes this record in \(plan.zone)."
        DialogFrame("Set Up with Cloudflare", text: plan.proxy == true ? "\(text) \(CloudflarePlan.proxyWord) For that, the zone’s SSL/TLS mode has to be Full (strict)." : text) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(changes.indices, id: \.self) { i in
                    if i > 0 { Hairline() }
                    let change = changes[i], word = Self.words[change.action] ?? change.action
                    if let before = change.before { line(word, before, old: change.action != "keep") }
                    if let after = change.after { line(change.before == nil ? word : "to", after) }
                }
                if let failure { Text(failure).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true) }
            }
        } footer: {
            Button("Back", action: back).dialogButton()
            WorkButton("Apply", .primary) {
                do { try await addresses.change(domain, "POST", "/cloudflare", .object(["hash": .string(plan.hash)])); back() } catch {
                    failure = error.said
                    if (error as? APIError)?.status == 409 { await again() }
                }
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    private func line(_ word: String, _ record: ServiceDomain.ProxiedRecord, old: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(word).type(.body, .medium).foregroundStyle(.fg).frame(width: 60, alignment: .leading)
            Text(record.type).foregroundStyle(.fgMuted).frame(width: 52, alignment: .leading)
            HostName(record.content).foregroundStyle(old ? .fgMuted : .fg).frame(maxWidth: .infinity, alignment: .leading)
            Text(record.proxy).foregroundStyle(.fgMuted).fixedSize()
        }
        .type(.body)
    }
}
