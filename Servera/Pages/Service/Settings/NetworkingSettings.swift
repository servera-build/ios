import SwiftUI

/// Where an app is reached: from the internet, and by the other services of its environment.
struct NetworkingSettings: View {
    @Environment(ServiceSettings.self) private var settings

    var body: some View { Networking(addresses: ServiceAddresses(settings)) }
}

private struct Networking: View {
    @State var addresses: ServiceAddresses
    /// The port Servera asks it on, while none is set.
    @State private var port: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Addresses()
            Pane {
                PrivateAddress()
                NumberSetting(path: "networking.port", hint: "The port the app listens on. Automatic gives it a PORT variable to use.",
                              prompt: port.map { "Automatic, \($0)" } ?? "Automatic", check: SettingCheck.whole(1...65535))
            }
        }
        .environment(addresses)
        .task { await addresses.load() }
        .task {
            struct Known: Decodable, Sendable { let port: Int? }
            let settings = addresses.settings
            guard settings.canEdit else { return }
            let known: Known? = try? await settings.client.get("\(settings.path)/variables", query: settings.query)
            port = known?.port.flatMap { $0 > 0 ? $0 : nil }
        }
    }
}

/// Where the other services of its environment reach it.
struct PrivateAddress: View {
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        let slug = settings.item.service.slug ?? settings.name
        // Its name is one of them; others come with a compose file or a configuration file.
        let others = (settings["networking.aliases"].array ?? []).compactMap(\.string).filter { !$0.isEmpty && $0 != slug }
        AddressRow(title: "Private address",
                   hint: "The other services in \(settings.project.environment?.name ?? "its environment") reach it here, and nothing outside does. “\(slug)” is enough too.",
                   note: others.isEmpty ? nil : "Also \(others.joined(separator: ", "))", address: "\(slug).servera.internal")
            .anchored("private")
    }
}

/// The public addresses of an app: its domains, then the ports it has on the internet.
private struct Addresses: View {
    enum Asked: Identifiable {
        case domain, port, publish(Publishing), details(UUID), limit(ServiceDomain), proxy(ServiceDomain), back(ServiceDomain), remove(ServiceDomain), close(ServicePort)
        var id: String {
            switch self {
            case .domain: "domain"
            case .port: "port"
            case .publish: "publish"
            case .details(let id): "details-\(id)"
            case .limit(let d): "limit-\(d.id)"
            case .proxy(let d): "proxy-\(d.id)"
            case .back(let d): "back-\(d.id)"
            case .remove(let d): "remove-\(d.id)"
            case .close(let p): "close-\(p.id)"
            }
        }
    }

    /// So many of those that are well show at first; those that need a hand always do.
    private static let first = 8

    @Environment(ServiceSettings.self) private var settings
    @Environment(ServiceAddresses.self) private var addresses
    @State private var asked: Asked?
    @State private var all = false

    var body: some View {
        Group {
            if addresses.isRead { list } else {
                SkeletonRows(min(settings.item.domains?.count ?? 0, Self.first) + 1)
            }
        }
        .dialog(item: $asked) { asked in
            Group {
                switch asked {
                case .domain: AddDomain()
                case .port: AddPort()
                case .publish(let publishing):
                    PublishDialog(publishing) {
                        await addresses.loadDomains()
                        await settings.project.loadServices()
                    }
                case .details(let id): DomainDetails(id: id)
                case .limit(let domain): RateLimitDialog(domain: domain)
                case .proxy(let domain): ProxyQuestion(domain: domain)
                case .back(let domain): MoveBack(domain: domain)
                case .remove(let domain): RemoveAddress(id: domain.id, name: domain.shown, path: "/domains", text: "It stops leading to the service at once.")
                case .close(let port):
                    RemoveAddress(id: port.id, name: port.address, path: "/tcp-proxies",
                                  text: "Whoever is connected through it loses the connection. Another one gets another port.")
                }
            }
            .environment(addresses)
            .environment(settings)
        }
    }

    private var list: some View {
        let names = addresses.domains ?? [], ports = addresses.ports ?? []
        let quiet = names.filter { !$0.isOff && $0.state != "unchecked" }
        let folded = Set(all || quiet.count <= Self.first + 2 ? [] : quiet.dropFirst(Self.first).map(\.id))
        let failures = [("Domains", addresses.domainsFailure), ("TCP proxies", addresses.portsFailure)].filter { $0.1 != nil }
        return Pane {
            ForEach(names.filter { !folded.contains($0.id) }) { domain in
                DomainRow(domain: domain) { asked = $0 }.anchored(domain.hostname)
            }
            if !folded.isEmpty { ActionRow("Show \(folded.count) More") { withAnimation(.panel) { all = true } } }
            ForEach(ports) { port in portRow(port).anchored(port.address) }
            ForEach(failures, id: \.0) { title, failure in
                SettingRow(title, note: failure, tone: .danger) { WorkButton("Try Again", .secondary, .small) { await addresses.load() } }
            }
            if names.isEmpty, ports.isEmpty, failures.isEmpty { EmptyRow("Not reachable from the internet") }
            if !names.isEmpty { PublishRow { asked = .publish($0) } }
            if settings.canEdit, failures.count < 2 {
                Menu { choices } label: {
                    HStack(spacing: 16) {
                        Icon(.plus).frame(width: 20)
                        Text("Add Address").type(.body, .medium)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.fgMuted)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .frame(minHeight: Size.row)
                    .contentShape(.rect)
                }
                .menuIndicator(.hidden).menuStyle(.button).toggleStyle(.automatic).buttonStyle(RowPressStyle())
            }
        }
    }

    @ViewBuilder
    private var choices: some View {
        Button("Custom Domain…") { asked = .domain }
        if addresses.domains?.contains(where: { $0.kind == "generated" }) == false { GeneratedDomain(addresses: addresses) }
        Button("TCP Proxy…") { asked = .port }
    }

    private func portRow(_ port: ServicePort) -> some View {
        let running = settings.item.deployment?.status == .active
        return AddressLine(name: port.address, dot: Dot(running ? .success : .neutral, label: running ? "Open" : "Open, and nothing answers until the service runs"),
                           facts: "TCP · port \(port.applicationPort)") {
            RowMenu("\(port.address): more") {
                Button("Copy Address") { Clipboard.copy(port.address) }
                if settings.canEdit {
                    Divider()
                    Button("Remove…", role: .destructive) { asked = .close(port) }
                }
            }
        }
    }

    /// A name under the installation's own domain, made at once.
    private struct GeneratedDomain: View {
        let addresses: ServiceAddresses
        @Environment(Toasts.self) private var toasts

        var body: some View {
            Button("Generate Domain") {
                Task {
                    do {
                        addresses.put(try await addresses.settings.client.call("POST", "\(addresses.settings.path)/domains", query: addresses.settings.query,
                                                                              body: JSONValue.object([:])) as ServiceDomain)
                    } catch { toasts.fail(error) }
                }
            }
        }
    }

    /// A name the service is reached at. Its dot says how it is; short of live, words say it too.
    private struct DomainRow: View {
        let domain: ServiceDomain
        let ask: (Asked) -> Void
        @Environment(ServiceSettings.self) private var settings
        @Environment(ServiceAddresses.self) private var addresses
        @Environment(Toasts.self) private var toasts
        @Environment(\.openURL) private var openURL

        var body: some View {
            let state = domain.condition, url = domain.isWildcard ? nil : settings.project.installation.url(domain.hostname, localHostname: domain.localHostname)
            let until = domain.dns?.certExpiresAt.map { ", certificate until \(Format.date($0))" } ?? ""
            // A local one works, as its name says, and the line under them all says for whom.
            AddressLine(name: domain.shown, dot: domain.state == "local" ? nil : Dot(state.tone, busy: state.busy, label: state.label + until),
                        state: domain.isProxyStuck ? ("Cloudflare proxy is off", .warning, false) : domain.isOff || domain.state == "unchecked" ? state : nil, facts: domain.facts, open: url.map { url in { openURL(url) } }) {
                if domain.isOff || domain.isProxyStuck {
                    Button(domain.toMake && domain.records?.isEmpty == false ? "Set Up" : "Details") { ask(.details(domain.id)) }.buttonStyle(.pill(.secondary, .small))
                }
                RowMenu("\(domain.shown): more") {
                    if let url { Button("Open") { openURL(url) } }
                    Button("Copy Address") { Clipboard.copy(settings.project.installation.address(domain.hostname, localHostname: domain.localHostname)) }
                    if domain.state == "live" && !domain.isProxyStuck || domain.state == "unchecked" { Button("DNS and Certificate…") { ask(.details(domain.id)) } }
                    if settings.canEdit { changes }
                }
            }
        }

        @ViewBuilder
        private var changes: some View {
            Divider()
            Button(domain.isProtected ? "Open to Everyone" : "Only This Project’s Team") { change("PATCH", "", ["protected": .bool(!domain.isProtected)]) }
            Button("Rate Limit…") { ask(.limit(domain)) }
            if settings.isAdmin, let cloudflare = domain.cloudflare {
                Divider()
                if cloudflare.isProxied {
                    Button("Turn Off Cloudflare Proxy") { change("POST", "/cloudflare/proxy", ["proxied": .bool(false)]) }
                } else {
                    Button { ask(.proxy(domain)) } label: {
                        Text("Turn On Cloudflare Proxy…")
                        if domain.state != "live" { Text("Once it is live") }
                    }
                    .disabled(domain.state != "live")
                }
                if cloudflare.previous?.isEmpty == false { Button("Move Back…") { ask(.back(domain)) } }
            }
            Divider()
            Button("Remove…", role: .destructive) { ask(.remove(domain)) }
        }

        private func change(_ method: String, _ path: String, _ body: [String: JSONValue]) {
            Task { do { try await addresses.change(domain.id, method, path, .object(body)) } catch { toasts.fail(error) } }
        }
    }
}

/// One address: how it is, its name, what is unusual about it, and what can be done with it.
private struct AddressLine<Trail: View>: View {
    let name: String
    let dot: Dot?
    var state: (label: String, tone: Tone, busy: Bool)?
    let facts: String
    var open: (() -> Void)?
    @ViewBuilder var trail: Trail
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        // They stand at the end of the row, unless it has a second line anyway or its name needs the room.
        let under = !facts.isEmpty && (state != nil || !wide || name.count > 40), alone = facts.prefix(1).uppercased() + facts.dropFirst()
        // Its name would be left a few letters wide beside a button.
        let stacks = type.isAccessibilitySize && state != nil
        (stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))) {
            HStack(spacing: 16) {
                if let dot { dot.frame(width: 20).help(dot.label ?? "") }
                VStack(alignment: .leading, spacing: 2) {
                    Group {
                        if let open {
                            Button(action: open) { HostName(name) }.buttonStyle(AddressLinkStyle()).accessibilityHint("Opens it")
                        } else {
                            HostName(name).type(.body, .medium).foregroundStyle(.fg)
                        }
                    }
                    if let state {
                        (Text(state.label).foregroundStyle(state.tone == .neutral ? .fgMuted : state.tone.ink) + Text(under ? " · \(facts)" : "").foregroundStyle(.fgMuted)).type(.caption)
                    } else if under {
                        Text(alone).type(.caption).foregroundStyle(.fgMuted)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            if !stacks { Spacer(minLength: 0) }
            if !under, !facts.isEmpty { Text(alone).type(.body).foregroundStyle(.fgMuted).monospacedDigit().lineLimit(1).fixedSize() }
            HStack(spacing: 4) { trail }.padding(.leading, stacks && dot != nil ? 36 : 0)
        }
        .padding(.leading, 20)
        .padding(.trailing, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
    }
}

/// An address that opens: underlined while it is pointed at.
private struct AddressLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }

    private struct Look: View {
        let configuration: Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label.type(.body, .medium).foregroundStyle(.fg).underline(hovered || configuration.isPressed).onHover { hovered = $0 }
                .contentShape(.rect)
        }
    }
}

// MARK: - Adding

/// A name of one's own. Once it is added, the same dialog says what is to be made where its DNS is.
private struct AddDomain: View {
    @Environment(ServiceSettings.self) private var settings
    @Environment(ServiceAddresses.self) private var addresses
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var port = ""
    @State private var added: UUID?

    var body: some View {
        let hostname = SettingCheck.address(text).hostname, checkPort = SettingCheck.whole(1...65535)
        let check = { (text: String) in
            let (name, end) = SettingCheck.address(text)
            return SettingCheck.domain(name) ?? (port.isEmpty && !SettingCheck.hasScheme(text) ? end.flatMap(checkPort) : nil) ?? (addresses.domains?.contains { $0.hostname == name } == true ? "This service has it already." : nil)
        }
        if let added {
            DomainDetails(id: added)
        } else {
            SettingForm("Add Custom Domain", submit: "Add") {
                // One that was typed at its end belongs there too.
                let typed = SettingCheck.hasScheme(text) ? nil : SettingCheck.address(text).port, port = port.isEmpty ? typed ?? "" : port
                let body = JSONValue.object(["hostname": .string(hostname), "targetPort": .number(Double(port))]), domain: ServiceDomain
                do { domain = try await settings.client.call("POST", "\(settings.path)/domains", query: settings.query, body: body) } catch {
                    guard error.localizedDescription.lowercased() == "already exists" else { throw error }
                    throw APIError(status: 409, message: "It is in use already, by another service or in another environment. Remove it there first.")
                }
                addresses.put(domain)
                if ["live", "local"].contains(domain.state) { dismiss() } else { withAnimation(.panel) { added = domain.id } }
            } fields: {
                FormInput(label: "Domain", text: Binding(get: { text }, set: take), prompt: "app.example.com", focusesFirst: true, check: check, wants: "Enter a domain", patient: true)
                FormInput(label: "Port", text: $port, prompt: "The one the service listens on", keys: .number, check: checkPort)
            }
        }
    }

    /// A port at the end of an address that was pasted goes into the field for it.
    private func take(_ typed: String) {
        guard typed.count > text.count + 1, !SettingCheck.hasScheme(typed), let end = SettingCheck.address(typed).port else { return text = typed }
        text = typed.replacing(":\(end)", with: "", maxReplacements: 1)
        port = end
    }
}

private struct AddPort: View {
    @Environment(ServiceSettings.self) private var settings
    @Environment(ServiceAddresses.self) private var addresses
    @Environment(\.dismiss) private var dismiss
    @State private var port = ""

    var body: some View {
        let check = SettingCheck.whole(1...65535)
        SettingForm("Add TCP Proxy", text: "For what does not speak HTTP. It gets a port of its own on the internet, open to everyone.", submit: "Add") {
            addresses.put(try await settings.client.call("POST", "\(settings.path)/tcp-proxies", query: settings.query,
                                                         body: JSONValue.object(["applicationPort": .number(Double(port))])) as ServicePort)
            dismiss()
        } fields: {
            FormInput(label: "Port of the service", text: $port, prompt: "5432", keys: .number, focusesFirst: true, check: check, wants: "Enter a port")
        }
    }
}

private struct RemoveAddress: View {
    let id: UUID
    let name: String
    let path: String
    let text: String
    @Environment(ServiceSettings.self) private var settings
    @Environment(ServiceAddresses.self) private var addresses
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        QuestionFrame("Remove \(name.breaking)?", text: text, action: "Remove") {
            try await settings.client.delete("\(path)/\(id.uuidString)")
            addresses.remove(id)
            dismiss()
        }
    }
}

// MARK: - What was asked of a domain

/// How many requests one visitor's address may make (ADR 0063).
private struct RateLimitDialog: View {
    let domain: ServiceDomain
    @State private var requests: String
    @State private var per: Int
    @Environment(ServiceAddresses.self) private var addresses
    @Environment(\.dismiss) private var dismiss

    init(domain: ServiceDomain) {
        self.domain = domain
        _requests = State(initialValue: String(domain.rateLimit?.requests ?? 100))
        _per = State(initialValue: domain.rateLimit?.windowSeconds ?? 60)
    }

    var body: some View {
        let check = SettingCheck.whole(1...1_000_000)
        SettingForm("Rate Limit", text: "What one visitor may ask of \(domain.shown.breaking). More is answered with 429.",
                    removal: domain.rateLimit == nil ? nil : ("Remove Limit", { try await set(0, 0) })) {
            try await set(Int(requests) ?? 0, per)
        } fields: {
            FieldRow {
                FormInput(label: "Requests", text: $requests, keys: .number, focusesFirst: true, check: check, wants: "Enter a number")
                FormField("Per") { PickerButton("Per", selection: $per, options: windows, asField: true) }
            }
        }
    }

    /// A window set through the API that the list does not offer stays as it is.
    private var windows: [(value: Int, label: String)] {
        let all = ServiceDomain.Limit.windows.map { (value: $0.seconds, label: $0.label) }
        return all.contains { $0.value == per } ? all : all + [(per, "\(per) seconds")]
    }

    private func set(_ requests: Int, _ seconds: Int) async throws {
        try await addresses.change(domain.id, "PATCH", "", .object(["rateLimit": .object(["requests": .number(Double(requests)), "windowSeconds": .number(Double(seconds))])]))
        dismiss()
    }
}

/// The proxy asks for something of the zone first, or visitors meet an error.
private struct ProxyQuestion: View {
    let domain: ServiceDomain
    @Environment(ServiceAddresses.self) private var addresses
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        QuestionFrame("Turn On Cloudflare’s Proxy for \(domain.hostname.breaking)?", text: "In Cloudflare, the zone’s SSL/TLS mode has to be Full (strict), or visitors get an error.",
                      action: "Turn On", danger: false) {
            try await addresses.change(domain.id, "POST", "/cloudflare/proxy", .object(["proxied": .bool(true)]))
            dismiss()
        }
    }
}

private struct MoveBack: View {
    let domain: ServiceDomain
    @Environment(ServiceAddresses.self) private var addresses
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingForm("Move \(domain.hostname.breaking) Back?",
                    text: "Servera puts these records back in Cloudflare and takes its own away. Visitors go to where the domain was before.", submit: "Move Back") {
            try await addresses.change(domain.id, "POST", "/cloudflare/revert")
            dismiss()
        } fields: {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(domain.cloudflare?.previous ?? [], id: \.self) { record in
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(record.type).foregroundStyle(.fgMuted)
                        HostName(record.content).foregroundStyle(.fg)
                        Spacer(minLength: 0)
                        Text(record.proxy).foregroundStyle(.fgMuted)
                    }
                    .type(.body)
                }
            }
        }
    }
}
