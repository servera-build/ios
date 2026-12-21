import SwiftUI

/// One public domain (DomainRow.tsx): its state in words, and until it is live, what was found and
/// the record to create, with Check Again. Its actions (who may open it, a rate limit, removal) are
/// in its menu.
struct SvcDomainRow: View {
    let client: APIClient
    let installation: Installation
    let domain: SvcDomain
    let isOwner: Bool
    let cloudflareConnected: Bool?
    let replace: (SvcDomain) -> Void
    let remove: () -> Void
    @State private var open = false
    @State private var limiting = false
    @State private var checking = false
    @State private var checked = false
    @State private var checkFailure: String?
    @Environment(\.svcToast) private var toast
    #if os(macOS)
    @Environment(AppRouter.self) private var router: AppRouter?
    #endif

    #if os(macOS)
    /// ConnectCloudflareHint.tsx's sentence, its link opening Settings → Cloudflare.
    private var cloudflareHint: AttributedString {
        var text = AttributedString(domain.dns?.dnsHost == "Cloudflare" ? "Its DNS is on Cloudflare. " : "Is this domain on Cloudflare? ")
        var link = AttributedString("Connect Cloudflare")
        link.link = URL(string: "servera-settings:cloudflare")
        link.foregroundColor = Theme.fg
        link.underlineStyle = .single
        text += link
        text += AttributedString(" and Servera sets the record up for you.")
        return text
    }
    #endif

    private var needsWork: Bool {
        domain.kind == "custom" && domain.dns != nil && !["live", "local", "unchecked"].contains(domain.dns?.state ?? "")
    }
    private var showCloudflare: Bool { isOwner && (domain.cloudflare != nil || (needsWork && domain.cloudflareZone != nil)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row
            if open {
                if needsWork { setUp.padding([.horizontal, .bottom], 12) }
                else if showCloudflare {
                    SvcCloudflareDomain(client: client, domain: domain, live: domain.dns?.state == "live", replace: replace)
                        .padding([.horizontal, .bottom], 12)
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: open)
        #if os(macOS)
        // Says what was saved, as RateLimitDialog.tsx does.
        .sheet(isPresented: $limiting) {
            SvcRateLimitSheet(client: client, domain: domain) { fresh in
                replace(fresh)
                toast.wrappedValue = Toast(text: fresh.rateLimit.map { "\(fresh.hostname): \(svcRateLabel($0)) per visitor" }
                                           ?? "\(fresh.hostname) has no rate limit")
            }
        }
        #else
        .sheet(isPresented: $limiting) { SvcRateLimitSheet(client: client, domain: domain, replace: replace) }
        #endif
    }

    @ViewBuilder
    private var row: some View {
        #if os(macOS)
        macRow
        #else
        iosRow
        #endif
    }

    #if os(macOS)
    @State private var hovering = false

    /// DomainRow.tsx: its state's mark, the address and what it is, then copy, who may open it,
    /// rate limit and remove, quiet until the row is hovered.
    private var macRow: some View {
        let state = svcDomainState(domain)
        return HStack(spacing: 12) {
            macStateIcon
            VStack(alignment: .leading, spacing: 0) {
                if domain.hostname.hasPrefix("*.") || domain.url(installation) == nil {
                    Text(domain.shown).ds(DS.Text.lead).foregroundStyle(DS.fg).lineLimit(1).truncationMode(.middle)
                } else if let url = domain.url(installation) {
                    Link(destination: url) {
                        Text(domain.shown).ds(DS.Text.lead).foregroundStyle(DS.fg).lineLimit(1).truncationMode(.middle)
                    }
                }
                meta(state).ds(DS.Text.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if needsWork || (isOwner && domain.cloudflare != nil) {
                DSButton(needsWork ? "Set Up" : "Cloudflare", variant: .ghost, size: .xs) { open.toggle() }
                    .accessibilityAddTraits(open ? .isSelected : [])
            }
            HStack(spacing: 0) {
                DSCopyButton(value: domain.address(installation), label: "Copy \(domain.hostname)")
                DSIconButton(domain.isProtected ? .lockKeyholeOpen : .lockKeyhole,
                             label: domain.isProtected ? "Open to Everyone" : "Only This Project’s Team", size: .sm, iconSize: 14) {
                    Task { await setProtected(!domain.isProtected) }
                }
                DSIconButton(.gauge, label: "Rate Limit…", size: .sm, iconSize: 14) { limiting = true }
                DSIconButton(.trash, label: "Remove \(domain.hostname)", size: .sm, iconSize: 14, action: remove)
            }
            .opacity(hovering ? 1 : 0.6)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 10)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: hovering)
        .contextMenu { actions }
    }

    @ViewBuilder
    private var macStateIcon: some View {
        switch domain.dns?.state {
        case "live": DSIcon(.circleCheck, size: 16).foregroundStyle(DS.success)
        case "local": DSIcon(.globe, size: 16).foregroundStyle(DS.fgMuted)
        case "ready": DSIcon(.clock, size: 16).foregroundStyle(DS.warning)
        case "unchecked", nil: DSIcon(.circleDashed, size: 16).foregroundStyle(DS.fgSubtle)
        default: DSIcon(.triangleExclamationPoint, size: 16).foregroundStyle(domain.dns?.state == "error" ? DS.danger : DS.warning)
        }
    }
    #endif

    private var iosRow: some View {
        let state = svcDomainState(domain)
        return HStack(spacing: 10) {
            stateIcon
            VStack(alignment: .leading, spacing: 3) {
                if domain.hostname.hasPrefix("*.") {
                    Text(domain.hostname).font(.ui.subheadline).foregroundStyle(Theme.fg).lineLimit(1).truncationMode(.middle)
                } else if let url = domain.url(installation) {
                    Link(domain.shown, destination: url)
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                meta(state)
            }
            Spacer(minLength: 4)
            if needsWork || (isOwner && domain.cloudflare != nil) {
                Button {
                    open.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Text(needsWork ? "Set Up" : "Cloudflare")
                        Image(systemName: "chevron.right").font(.ui.caption2.weight(.semibold)).rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .font(.ui.footnote.weight(.medium))
                    .foregroundStyle(Theme.fgMuted)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(open ? .isSelected : [])
            }
            Menu { actions } label: {
                Image(systemName: "ellipsis").font(.ui.footnote.weight(.semibold)).foregroundStyle(Theme.fgMuted)
                    .frame(width: 34, height: 34).contentShape(.rect)
            }
            .accessibilityLabel("\(domain.hostname) actions")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .contextMenu { actions }
    }

    @ViewBuilder
    private var actions: some View {
        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = domain.address(installation) }
        Button(domain.isProtected ? "Open to Everyone" : "Only This Project’s Team", systemImage: domain.isProtected ? "lock.open" : "lock") {
            Task { await setProtected(!domain.isProtected) }
        }
        Button("Rate Limit…", systemImage: "gauge.with.dots.needle.33percent") { limiting = true }
        Divider()
        Button("Remove…", systemImage: "trash", role: .destructive, action: remove)
    }

    @ViewBuilder
    private var stateIcon: some View {
        switch domain.dns?.state {
        case "live": Image(systemName: "checkmark.circle").foregroundStyle(Theme.success)
        case "local": Image(systemName: "globe").foregroundStyle(Theme.fgMuted)
        case "ready": Image(systemName: "clock").foregroundStyle(Theme.warning)
        case "unchecked", nil: Image(systemName: "circle.dashed").foregroundStyle(Theme.fgSubtle)
        default: Image(systemName: "exclamationmark.triangle").foregroundStyle(domain.dns?.state == "error" ? Theme.danger : Theme.warning)
        }
    }

    private func meta(_ state: (label: String, tone: SvcTone)) -> Text {
        var parts: [Text] = [Text(domain.kind == "generated" ? "Generated" : "Custom")]
        if let port = domain.targetPort { parts.append(Text("port \(port)")) }
        if domain.isProtected { parts.append(Text("\(Image(systemName: "lock")) Team only").foregroundStyle(Theme.fg)) }
        if let rl = domain.rateLimit { parts.append(Text("\(Image(systemName: "gauge.with.dots.needle.33percent")) \(svcRateLabel(rl))").foregroundStyle(Theme.fg)) }
        if domain.dns?.state != "local" {
            let tone: Color = switch state.tone {
            case .success: Theme.success
            case .warning: Theme.warning
            case .danger: Theme.danger
            case .neutral: Theme.fgMuted
            }
            parts.append(Text(state.label).foregroundStyle(tone))
        }
        if domain.dns?.state == "live", let until = domain.dns?.certExpiresAt {
            parts.append(Text("certificate until \(until.formatted(.dateTime.day().month(.abbreviated).year()))").foregroundStyle(Theme.fgSubtle))
        }
        var out = Text("")
        for (i, part) in parts.enumerated() { out = i == 0 ? part : Text("\(out) · \(part)") }
        return out.font(.ui.caption).foregroundStyle(Theme.fgMuted)
    }

    /// What to do until the domain is live: what DNS says now, the record to set, and Check Again.
    private var setUp: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let detail = domain.dns?.detail { Text(detail).font(.ui.subheadline).foregroundStyle(Theme.fg).fixedSize(horizontal: false, vertical: true) }
            if showCloudflare { SvcCloudflareDomain(client: client, domain: domain, live: false, replace: replace) }
            if isOwner, !showCloudflare, cloudflareConnected == false {
                #if os(macOS)
                // "Connect Cloudflare in Settings…" opens that pane.
                Text(cloudflareHint)
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.openURL, OpenURLAction { _ in
                        router?.openSettings(.cloudflare)
                        return .handled
                    })
                #else
                Text("\(domain.dns?.dnsHost == "Cloudflare" ? "Its DNS is on Cloudflare." : "Is this domain on Cloudflare?") Connect Cloudflare in Settings and Servera sets the record up for you.")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
                #endif
            }
            if let found = domain.dns?.found, !found.isEmpty {
                Text("Now: \(Text(found.joined(separator: " · ")).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg))")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
            }
            if domain.cloudflare != nil, domain.dns?.state != "ready" {
                Text("The record is in Cloudflare; public DNS shows it within a few minutes, and Servera checks again on its own.")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
            }
            if domain.cloudflare == nil, let records = domain.records, !records.isEmpty { recordTable(records) }
            Divider().overlay(Theme.border)
            HStack(spacing: 10) {
                Group {
                    if let checkFailure {
                        Text(checkFailure).foregroundStyle(Theme.danger)
                    } else if let at = domain.dns?.checkedAt {
                        Text("Checked \(relativeTime(at)) · again every 10 minutes")
                    } else {
                        Text("Not checked yet")
                    }
                }
                .font(.ui.caption)
                .foregroundStyle(Theme.fgSubtle)
                Spacer(minLength: 6)
                SmallButton(title: checked ? "Checked" : checking ? "Checking…" : "Check Again",
                            systemImage: checked ? "checkmark" : "arrow.clockwise", busy: checking) { Task { await recheck() } }
                    .disabled(checked)
            }
        }
        .padding(14)
        .background(Theme.surface, in: .rect(cornerRadius: Theme.control))
        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
    }

    private func recordTable(_ records: [SvcDomain.Record]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(domain.dns?.state == "ready" ? "The record is in place:" : showCloudflare ? "Or set it yourself:" : "At your DNS provider, set:")
                .font(.ui.caption.weight(.medium))
                .foregroundStyle(Theme.fg)
            VStack(spacing: 0) {
                ForEach(records, id: \.self) { r in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(r.type)  \(r.name)").font(.ui.caption.monospaced()).foregroundStyle(Theme.fgMuted)
                            Text(r.value).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg).textSelection(.enabled)
                        }
                        Spacer(minLength: 4)
                        if !r.value.contains(" ") { SvcCopyButton(value: r.value, label: "Copy \(r.value)") }
                    }
                    .padding(.leading, 10)
                    .padding(.vertical, 6)
                    if r != records.last { Divider().overlay(Theme.border) }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border, lineWidth: 1))
            Group {
                if domain.dns?.state == "proxied" || domain.dns?.provider == "Cloudflare" {
                    Text("In Cloudflare, set the record to \(Text("DNS only").fontWeight(.medium).foregroundStyle(Theme.fg)) (grey cloud) until the domain is live; the proxy can be turned back on afterwards.")
                } else {
                    Text("Lower the record's TTL first if you may want to move back quickly.")
                }
            }
            .font(.ui.caption)
            .foregroundStyle(Theme.fgMuted)
        }
    }

    private struct Protect: Encodable, Sendable { let protected: Bool }

    /// Behind sign-in (ADR 0058): only people who can see the project get through.
    private func setProtected(_ on: Bool) async {
        do {
            let fresh: SvcDomain = try await client.call("PATCH", "/domains/\(domain.id.uuidString)", body: Protect(protected: on))
            replace(fresh)
            toast.wrappedValue = Toast(text: fresh.isProtected ? "\(domain.hostname) is open only to this project's team" : "\(domain.hostname) is open to everyone")
        } catch {
            toast.wrappedValue = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func recheck() async {
        checking = true
        defer { checking = false }
        do {
            let fresh: SvcDomain = try await client.call("POST", "/domains/\(domain.id.uuidString)/check", body: Empty())
            replace(fresh)
            checkFailure = nil
            checked = true
            try? await Task.sleep(for: .seconds(2))
            checked = false
        } catch {
            checkFailure = error.localizedDescription
        }
    }
}
