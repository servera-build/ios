import SwiftUI

/// A domain's rate limit (ADR 0063): how many requests one visitor's address may make per second,
/// minute or hour; the edge answers the rest with 429.
struct SvcRateLimitSheet: View {
    let client: APIClient
    let domain: SvcDomain
    let replace: (SvcDomain) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var requests = ""
    @State private var per = 60
    @State private var busy = false
    @State private var failure: String?

    private var n: Int? { Int(requests) }
    private var valid: Bool { (n ?? 0) >= 1 && (n ?? 0) <= 1_000_000 }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("Requests one visitor may make to \(domain.hostname). Beyond it, the edge answers 429.")
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fgMuted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Requests").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                        SvcTextField(placeholder: "100", text: Binding(get: { requests }, set: { requests = $0.filter(\.isNumber) }), keyboard: .numberPad)
                            .frame(width: 140)
                        if !requests.isEmpty, !valid { Text("From 1 to 1,000,000").font(.ui.caption).foregroundStyle(Theme.danger) }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Per").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                        Picker("Per", selection: $per) {
                            ForEach(windows, id: \.seconds) { Text($0.label).tag($0.seconds) }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .tint(Theme.fg)
                        .frame(height: 44)
                    }
                }
                if let failure { SvcFailure(text: failure) }
                if domain.rateLimit != nil {
                    Button("Remove Limit", role: .destructive) { Task { await save(requests: 0, window: 0) } }
                        .font(.ui.subheadline)
                        .macForeground(Theme.danger)
                        .disabled(busy)
                }
                Spacer()
            }
            .padding(20)
            .navigationTitle("Rate Limit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Saving…" : "Save") { Task { await save(requests: n ?? 0, window: per) } }
                        .disabled(!valid || busy)
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            requests = String(domain.rateLimit?.requests ?? 100)
            per = domain.rateLimit?.windowSeconds ?? 60
        }
    }

    /// A window set through the API that the list does not offer stays as it is.
    private var windows: [(seconds: Int, label: String)] {
        let list = svcRateWindows.map { ($0.seconds, $0.label) }
        return list.contains { $0.0 == per } ? list : list + [(per, "\(per) seconds")]
    }

    private struct Payload: Encodable, Sendable { let rateLimit: SvcRateLimit }

    private func save(requests: Int, window: Int) async {
        busy = true
        defer { busy = false }
        do {
            let fresh: SvcDomain = try await client.call("PATCH", "/domains/\(domain.id.uuidString)",
                                                        body: Payload(rateLimit: SvcRateLimit(requests: requests, windowSeconds: window)))
            replace(fresh)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// Setting a custom domain up through Cloudflare (ADR 0023): the change shown record by record and
/// applied only when confirmed; afterwards the proxy can be turned on and the old records put back.
struct SvcCloudflareDomain: View {
    let client: APIClient
    let domain: SvcDomain
    let live: Bool
    let replace: (SvcDomain) -> Void
    @State private var plan: SvcCloudflarePlan?
    @State private var busy = false
    @State private var failure: String?
    @State private var confirmBack = false

    private static let orange = Color(red: 0.95, green: 0.5, blue: 0.13)
    private static let words = ["update": "Change", "create": "Add", "delete": "Remove", "keep": "Keep"]

    var body: some View {
        Group {
            if let cf = domain.cloudflare {
                applied(cf)
            } else if let plan {
                review(plan)
            } else {
                offer
            }
        }
        .padding(12)
        .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.control))
        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
    }

    private var offer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "cloud").foregroundStyle(Self.orange)
                Text("\(Text(domain.cloudflareZone ?? "").fontWeight(.medium)) is on Cloudflare. Servera can set the record up for you.")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fg)
            }
            if let failure { SvcFailure(text: failure) }
            SmallButton(title: "Set Up with Cloudflare", primary: true, busy: busy) { Task { await fetchPlan() } }
        }
    }

    private func review(_ plan: SvcCloudflarePlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(plan.done ? "The records in Cloudflare already point here." : "In \(plan.zone), Servera will:")
                .font(.ui.caption.weight(.medium))
                .foregroundStyle(Theme.fg)
            VStack(spacing: 0) {
                ForEach(Array((plan.changes ?? []).enumerated()), id: \.offset) { i, change in
                    HStack(alignment: .top, spacing: 10) {
                        Text(Self.words[change.action] ?? change.action)
                            .font(.ui.caption.weight(.medium))
                            .foregroundStyle(change.action == "delete" ? Theme.warning : change.action == "keep" ? Theme.fgSubtle : Theme.fg)
                            .frame(width: 56, alignment: .leading)
                        VStack(alignment: .leading, spacing: 4) {
                            if let before = change.before { recordLine(before, muted: change.action != "keep") }
                            if let after = change.after {
                                HStack(spacing: 4) {
                                    if change.before != nil { Image(systemName: "arrow.right").font(.ui.caption2).foregroundStyle(Theme.fgSubtle) }
                                    recordLine(after, muted: false)
                                }
                            }
                        }
                    }
                    .padding(10)
                    if i < (plan.changes ?? []).count - 1 { Divider().overlay(Theme.border) }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border, lineWidth: 1))
            if !plan.done {
                Text("New records are DNS only until the certificate is issued. Other records of this name (TXT, MX…) stay as they are, and Move Back puts the old ones back.")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
            }
            if let failure { SvcFailure(text: failure) }
            HStack(spacing: 8) {
                Spacer()
                SmallButton(title: plan.done ? "Close" : "Cancel") { self.plan = nil }
                if !plan.done {
                    SmallButton(title: "Apply Change", primary: true, busy: busy) { Task { await apply(plan.hash) } }
                }
            }
        }
    }

    private func applied(_ cf: SvcDomain.Cloudflare) -> some View {
        let proxied = (cf.created ?? []).contains { $0.proxied }
        let previous = cf.previous ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "cloud").foregroundStyle(Self.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Set up through Cloudflare \(cf.appliedAt.map { relativeTime($0) } ?? "")\(proxied ? ", proxied." : ", DNS only.")")
                        .font(.ui.caption)
                        .foregroundStyle(Theme.fg)
                    if !proxied, live {
                        Text("The proxy needs the zone's SSL/TLS mode set to \(Text("Full (strict)").fontWeight(.medium).foregroundStyle(Theme.fg)) in Cloudflare; Servera checks the domain through it afterwards.")
                            .font(.ui.caption)
                            .foregroundStyle(Theme.fgMuted)
                    }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                if proxied {
                    SmallButton(title: "Turn Off Proxy", busy: busy) { Task { await proxy(false) } }
                } else {
                    SmallButton(title: "Turn On Proxy", busy: busy) { Task { await proxy(true) } }
                        .disabled(!live)
                        .opacity(live ? 1 : 0.45)
                        .accessibilityHint(live ? "" : "Available once the domain is Live")
                }
                if !previous.isEmpty {
                    SmallButton(title: "Move Back", systemImage: "arrow.uturn.backward") { confirmBack = true }
                }
            }
            if let failure { SvcFailure(text: failure) }
        }
        .confirmationDialog("Move \(domain.hostname) back?", isPresented: $confirmBack, titleVisibility: .visible) {
            Button("Move Back") { Task { await moveBack() } }
        } message: {
            Text("Servera removes the records it created and puts back the ones it replaced. The domain is served from wherever it was before.\n\n\(previous.map { "\($0.type) \($0.content)" }.joined(separator: "\n"))")
        }
    }

    private func recordLine(_ r: SvcCfRecord, muted: Bool) -> some View {
        HStack(spacing: 6) {
            Text(r.type).font(.ui.caption2.monospaced()).foregroundStyle(Theme.fgSubtle).frame(width: 40, alignment: .leading)
            Text(r.content).font(.ui.caption.monospaced()).foregroundStyle(muted ? Theme.fgMuted : Theme.fg).strikethrough(muted)
                .lineLimit(1).truncationMode(.middle)
            Text(r.proxied ? "Proxied" : "DNS only")
                .font(.ui.caption2.weight(.medium))
                .foregroundStyle(r.proxied ? Self.orange : Theme.fgMuted)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(r.proxied ? Self.orange.opacity(0.15) : Theme.surface3, in: .rect(cornerRadius: 4))
        }
    }

    private var path: String { "/domains/\(domain.id.uuidString)/cloudflare" }

    private func fetchPlan() async {
        busy = true
        defer { busy = false }
        do {
            plan = try await client.get(path)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private struct Hash: Encodable, Sendable { let hash: String }
    private struct Proxied: Encodable, Sendable { let proxied: Bool }

    private func apply(_ hash: String) async {
        await run { try await client.call("POST", path, body: Hash(hash: hash)) }
        if failure == nil { plan = nil }
    }

    private func proxy(_ on: Bool) async {
        await run { try await client.call("POST", "\(path)/proxy", body: Proxied(proxied: on)) }
    }

    private func moveBack() async {
        await run { try await client.call("POST", "\(path)/revert", body: Empty()) }
    }

    private func run(_ call: () async throws -> SvcDomain) async {
        busy = true
        defer { busy = false }
        do {
            replace(try await call())
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}
