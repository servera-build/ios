import SwiftUI

/// Networking: how the internet reaches the service (domains, TCP proxies), how other services
/// reach it, and the port it listens on.
struct SvcNetworkingSettings: View {
    let context: ServiceContext
    @Binding var draft: JSONValue
    @State private var environmentName = "this environment"

    private var isDatabase: Bool { context.service.kind == "database" }

    var body: some View {
        if isDatabase {
            SvcDatabaseProxy(context: context)
        } else {
            SvcPublicNetworking(context: context)
        }
        SvcSetting("Private network", detail: "Other services in \(environmentName) reach it here, and nothing outside it.",
                   keywords: "internal hostname dns private") {
            SvcPrivateName(slug: context.service.slug ?? "", aliases: svcStrings(draft["networking.aliases"]),
                           ready: context.item.deployment?.status == .active)
        }
        .task(id: context.environmentID) {
            struct Project: Decodable, Sendable {
                struct Env: Decodable, Sendable { let id: UUID; let name: String }
                let environments: [Env]
            }
            let project: Project? = try? await context.client.get("/projects/\(context.projectID.uuidString)")
            if let name = project?.environments.first(where: { $0.id == context.environmentID })?.name { environmentName = name }
        }
        if !isDatabase {
            SvcSetting("Port", detail: "The port the app listens on. Empty: it gets a PORT variable to use.", keywords: "listen http") {
                SvcTextField(placeholder: "Automatic", text: $draft.integer("networking.port"), keyboard: .numberPad)
                    .frame(maxWidth: 160)
                    .accessibilityLabel("Port")
            }
        }
    }
}

/// The service's private hostname, whether it answers yet, and the other names it answers to.
private struct SvcPrivateName: View {
    let slug: String
    let aliases: [String]
    let ready: Bool
    @State private var copied = false

    var body: some View {
        let host = "\(slug).servera.internal"
        let others = [slug] + aliases.filter { !$0.isEmpty && $0 != slug }
        #if os(macOS)
        // PrivateName: the mark at 18, the host in mono lead, every other name as a code chip.
        HStack(spacing: 14) {
            DSIcon(ready ? .circleCheck : .circleDashed, size: 18)
                .foregroundStyle(ready ? DS.success : DS.fgSubtle)
                .accessibilityLabel(ready ? "Reachable" : "Reachable once it runs")
            VStack(alignment: .leading, spacing: 2) {
                Text(host).ds(DS.Text.lead, design: .mono).foregroundStyle(DS.fg).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                HStack(spacing: 4) {
                    Text("\(ready ? "Ready" : "Reachable once it runs") · also")
                    ForEach(Array(others.enumerated()), id: \.offset) { i, name in
                        HStack(spacing: 0) {
                            Text(name).ds(DS.Text.caption, design: .mono, leading: .none).foregroundStyle(DS.fg)
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(DS.surface3, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
                            if i < others.count - 1 { Text(",") }
                        }
                    }
                }
                .ds(DS.Text.caption)
                .foregroundStyle(DS.fgMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DSCopyButton(value: host, label: "Copy private hostname")
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 12)
        .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        #else
        HStack(spacing: 12) {
            Image(systemName: ready ? "checkmark.circle" : "circle.dashed")
                .foregroundStyle(ready ? Theme.success : Theme.fgSubtle)
                .accessibilityLabel(ready ? "Reachable" : "Reachable once it runs")
            VStack(alignment: .leading, spacing: 3) {
                Text(host).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg).lineLimit(1).truncationMode(.middle)
                Text("\(ready ? "Ready" : "Reachable once it runs") · also \(others.joined(separator: ", "))")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
            }
            Spacer(minLength: 6)
            SvcCopyButton(value: host, label: "Copy private hostname")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 10)
        .svcCard(padding: 0)
        #endif
    }
}

/// A copy button that says it copied.
struct SvcCopyButton: View {
    let value: String
    let label: String
    @State private var copied = false

    var body: some View {
        #if os(macOS)
        DSCopyButton(value: value, label: label)
        #else
        iosBody
        #endif
    }

    private var iosBody: some View {
        Button {
            UIPasteboard.general.string = value
            copied = true
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.ui.footnote)
                .foregroundStyle(copied ? Theme.success : Theme.fgMuted)
                .frame(width: 34, height: 34)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// An app's public network: its domains and TCP proxies, and the ways to add one.
private struct SvcPublicNetworking: View {
    let context: ServiceContext
    @Environment(Session.self) private var session: Session?
    @State private var domains: Loadable<[SvcDomain]> = .loading
    @State private var proxies: [SvcTCPProxy] = []
    @State private var form: Form?
    @State private var hostname = ""
    @State private var port = ""
    @State private var busy = false
    @State private var removing: Removal?
    @Environment(\.svcToast) private var toast
    @State private var cloudflareConnected: Bool?

    enum Form { case domain, tcp }

    struct Removal: Identifiable {
        let id: UUID
        let tcp: Bool
        let name: String
    }

    private var path: String { "/services/\(context.service.id.uuidString)" }

    var body: some View {
        SvcSetting("Public network", detail: "Reach the service from the internet over HTTPS, or raw TCP.", keywords: "domain custom generated tcp proxy https") {
            switch domains {
            case .loading:
                SkeletonBlock(radius: Theme.card).frame(height: 56)
            case .failed(let reason):
                SvcFailure(text: reason)
            case .loaded(let list):
                if !list.isEmpty || !proxies.isEmpty {
                    CardList {
                        ForEach(list) { domain in
                            SvcDomainRow(client: context.client, installation: context.installation, domain: domain, isOwner: session?.isAdmin == true, cloudflareConnected: cloudflareConnected,
                                         replace: replace, remove: { removing = Removal(id: domain.id, tcp: false, name: domain.hostname) })
                        }
                        ForEach(proxies) { proxy in
                            SvcEndpointRow(address: "\(proxy.domain):\(proxy.publicPort)", port: proxy.applicationPort) {
                                removing = Removal(id: proxy.id, tcp: true, name: "\(proxy.domain):\(proxy.publicPort)")
                            }
                        }
                    }
                }
                formView(hasGenerated: list.contains { $0.kind == "generated" })
            }
        }
        .task(id: context.service.id) { await load() }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { r in
            Button("Remove", role: .destructive) { Task { await remove(r) } }
        } message: { r in
            Text(r.tcp ? "Clients using the public port lose access." : "The hostname stops routing to the service at once.")
        }
    }

    @ViewBuilder
    private func formView(hasGenerated: Bool) -> some View {
        switch form {
        case .domain?:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    SvcTextField(placeholder: "app.example.com", text: $hostname, keyboard: .URL).accessibilityLabel("Hostname")
                    SvcTextField(placeholder: "Port", text: $port, keyboard: .numberPad).frame(width: 90).accessibilityLabel("Target port")
                }
                HStack(spacing: 8) {
                    Spacer()
                    SmallButton(title: "Cancel") { close() }
                    SmallButton(title: "Add", primary: true, busy: busy) { Task { await createDomain(hostname.trimmingCharacters(in: .whitespaces)) } }
                        .disabled(hostname.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .svcCard(padding: 12)
        case .tcp?:
            VStack(alignment: .leading, spacing: 10) {
                SvcTextField(placeholder: "Port the service listens on", text: $port, keyboard: .numberPad).accessibilityLabel("Application port")
                HStack(spacing: 8) {
                    Spacer()
                    SmallButton(title: "Cancel") { close() }
                    SmallButton(title: "Add", primary: true, busy: busy) { Task { await createTCP() } }
                        .disabled(port.isEmpty)
                }
            }
            .svcCard(padding: 12)
        case nil:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    SmallButton(title: "Generate Domain", systemImage: "sparkles", busy: busy) { Task { await createDomain(nil) } }
                        .disabled(hasGenerated)
                        .opacity(hasGenerated ? 0.45 : 1)
                        .accessibilityHint(hasGenerated ? "It already has a generated domain" : "")
                    SmallButton(title: "Custom Domain", systemImage: "plus") { form = .domain }
                    SmallButton(title: "TCP Proxy", systemImage: "plus") { form = .tcp }
                }
            }
            .scrollClipDisabled()
        }
    }

    private func close() {
        form = nil
        hostname = ""
        port = ""
    }

    private func replace(_ fresh: SvcDomain) {
        if case .loaded(var list) = domains, let i = list.firstIndex(where: { $0.id == fresh.id }) {
            list[i] = fresh
            domains = .loaded(list)
        }
    }

    private func load() async {
        do {
            let list: [SvcDomain] = try await context.client.get("\(path)/domains", query: context.query)
            domains = .loaded(list)
        } catch {
            if domains.value == nil { domains = .failed(error.localizedDescription) }
        }
        proxies = (try? await context.client.get("\(path)/tcp-proxies", query: context.query)) ?? proxies
        if session?.isAdmin == true, cloudflareConnected == nil,
           let status: SvcCloudflareStatus = try? await context.client.get("/settings/cloudflare") {
            cloudflareConnected = status.connected
        }
    }

    private struct DomainBody: Encodable, Sendable {
        let hostname: String?
        let targetPort: Int?
    }

    private func createDomain(_ host: String?) async {
        busy = true
        defer { busy = false }
        do {
            let d: SvcDomain = try await context.client.call("POST", "\(path)/domains", query: context.query,
                                                            body: DomainBody(hostname: host, targetPort: Int(port)))
            toast.wrappedValue = Toast(text: "\(d.hostname) added")
            close()
            await load()
            await context.reload()
        } catch {
            toast.wrappedValue = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private struct TCPBody: Encodable, Sendable { let applicationPort: Int? }

    private func createTCP() async {
        busy = true
        defer { busy = false }
        do {
            let p: SvcTCPProxy = try await context.client.call("POST", "\(path)/tcp-proxies", query: context.query,
                                                              body: TCPBody(applicationPort: Int(port)))
            toast.wrappedValue = Toast(text: "Listening on \(p.domain):\(p.publicPort)")
            close()
            await load()
            await context.reload()
        } catch {
            toast.wrappedValue = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func remove(_ r: Removal) async {
        if await svcRun(toast, success: "Removed", {
            try await context.client.delete(r.tcp ? "/tcp-proxies/\(r.id.uuidString)" : "/domains/\(r.id.uuidString)")
        }) {
            await load()
            await context.reload()
        }
    }
}

/// A public endpoint: the address clients use, and the port it reaches inside the service.
private struct SvcEndpointRow: View {
    let address: String
    let port: Int
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(Theme.fgMuted)
            Text(address).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg).lineLimit(1).truncationMode(.middle)
            Image(systemName: "arrow.right").font(.ui.caption).foregroundStyle(Theme.fgSubtle).accessibilityLabel("to")
            Text(":\(port)").font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fgMuted)
            Spacer(minLength: 4)
            SvcCopyButton(value: address, label: "Copy \(address)")
            Button(action: remove) {
                Image(systemName: "trash").font(.ui.footnote).foregroundStyle(Theme.fgMuted).frame(width: 34, height: 34).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(address)")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .contextMenu {
            Button("Remove…", systemImage: "trash", role: .destructive, action: remove)
        }
    }
}

/// For databases: public access through a TCP proxy, one switch, and whether it requires TLS.
private struct SvcDatabaseProxy: View {
    let context: ServiceContext
    @State private var proxy: Loadable<SvcTCPProxy?> = .loading
    @State private var busy = false
    @State private var confirmOff = false
    @Environment(\.svcToast) private var toast

    private var path: String { "/services/\(context.service.id.uuidString)" }

    var body: some View {
        SvcSetting("Public network", detail: "Connect from outside Servera over TCP, through a proxied address and port. Adds a *_PUBLIC_URL variable.",
                   keywords: "tcp proxy external connect public url access") {
            switch proxy {
            case .loading:
                SkeletonBlock(radius: Theme.card).frame(height: 48)
            case .failed(let reason):
                SvcFailure(text: reason)
            case .loaded(let p?):
                CardList {
                    SvcEndpointRow(address: "\(p.domain):\(p.publicPort)", port: p.applicationPort) { confirmOff = true }
                    if let proto = p.protocolName, !proto.isEmpty {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: p.requireTls == true ? "lock" : "lock.open")
                                .foregroundStyle(p.requireTls == true ? Theme.fgMuted : Theme.warning)
                            Toggle(isOn: Binding(get: { p.requireTls == true }, set: { on in Task { await requireTLS(p, on) } })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Require TLS").font(.ui.subheadline).foregroundStyle(Theme.fg)
                                    Text(p.requireTls == true
                                         ? "Every connection is encrypted, with a certificate for \(p.domain) that clients can verify."
                                         : "Unencrypted connections are let in too: their password and data cross the internet in plain text.")
                                        .font(.ui.caption)
                                        .foregroundStyle(Theme.fgMuted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .tint(Theme.success)
                            #if os(macOS)
                            .toggleStyle(.dsLabeled)
                            #endif
                            .disabled(busy)
                        }
                        .padding(14)
                    }
                }
            case .loaded(nil):
                SmallButton(title: "TCP Proxy", systemImage: "plus", busy: busy) { Task { await create() } }
            }
        }
        .task(id: context.service.id) { await load() }
        .confirmationDialog("Remove the TCP proxy?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await remove() } }
        } message: {
            Text("Clients outside Servera lose access. Services using the public URL keep the old value until they are redeployed.")
        }
    }

    private func load() async {
        do {
            let list: [SvcTCPProxy] = try await context.client.get("\(path)/tcp-proxies", query: context.query)
            proxy = .loaded(list.first)
        } catch {
            proxy = .failed(error.localizedDescription)
        }
    }

    private struct Empty: Encodable, Sendable {}

    private func create() async {
        busy = true
        defer { busy = false }
        if await svcRun(toast, {
            let _: SvcTCPProxy = try await context.client.call("POST", "\(path)/tcp-proxies", query: context.query, body: Empty())
        }) {
            await load()
            await context.reload()
        }
    }

    private func remove() async {
        guard case .loaded(let p?) = proxy else { return }
        if await svcRun(toast, { try await context.client.delete("/tcp-proxies/\(p.id.uuidString)") }) {
            await load()
            await context.reload()
        }
    }

    private struct TLSBody: Encodable, Sendable { let requireTls: Bool }

    private func requireTLS(_ p: SvcTCPProxy, _ on: Bool) async {
        busy = true
        defer { busy = false }
        if await svcRun(toast, { try await context.client.patch("/tcp-proxies/\(p.id.uuidString)", body: TLSBody(requireTls: on)) }) {
            await load()
        }
    }
}
