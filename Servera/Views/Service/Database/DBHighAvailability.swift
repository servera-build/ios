import SwiftUI

/// High availability for Postgres (HighAvailability.tsx, ADR 0032): a standby on another server that
/// follows the database, and, when the database's server is lost, one confirmed tap that makes the
/// standby the database. Its state is read every five seconds.
struct DBHighAvailabilitySetting: View {
    let context: ServiceContext
    @Environment(Session.self) private var session
    @State private var status: DBStandby?
    @State private var adding = false
    @State private var confirmRemove = false
    @State private var confirmOff = false
    @State private var promoting = false
    @State private var switching = false
    @State private var nonce = 0
    @State private var toast: Toast?

    private static let words: [String: (label: String, tone: Color)] = [
        "copying": ("Copying the database", Theme.warning), "streaming": ("Following", Theme.success),
        "catching-up": ("Catching up", Theme.warning), "disconnected": ("Not connected", Theme.danger),
        "needs-copy": ("Fell too far behind: needs a new copy", Theme.danger),
    ]

    var body: some View {
        if context.service.standbyOf != nil {
            PaneSection("High availability",
                        detail: "This is a standby: a read-only copy that follows its database on another server. If the database's server is lost, its High availability setting makes this standby the database.") {
                EmptyView()
            }
        } else {
            primary
        }
    }

    private var has: Bool { status.map { $0.state != "none" } ?? false }

    private var primary: some View {
        PaneSection(title: "High availability",
                    detail: status?.takeover?.automatic == true
                        ? "A standby on another server follows this database. If this server is lost, the standby takes over by itself; while it is in sync, no committed write is lost. It doubles the database's memory and disk."
                        : "A standby on another server follows this database. If this server is lost, one confirmed \(setPress) makes the standby the database; while it is in sync, no committed write is lost. It doubles the database's memory and disk.") {
            if session.isAdmin, let s = status, !has {
                SmallButton(title: "Add Standby", systemImage: "checkmark.shield", busy: adding) { Task { await add() } }
                    .disabled(!s.canAdd)
                    .opacity(s.canAdd ? 1 : 0.4)
            }
        } content: {
            if let s = status {
                VStack(alignment: .leading, spacing: 12) {
                    if !has, !s.canAdd, let reason = s.reason, !reason.isEmpty {
                        Text(reason.capitalizedFirst).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                    }
                    if has {
                        if s.primaryLost { lostCard(s) }
                        CardList {
                            HStack(spacing: 10) {
                                Circle().fill(Self.words[s.state]?.tone ?? Theme.fgSubtle).frame(width: 8, height: 8)
                                Text(s.standby?.name ?? "Standby").font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                                Text(Self.words[s.state]?.label ?? s.state).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).lineLimit(2)
                                Spacer(minLength: 4)
                                if let node = s.node { Text("on \(node)").font(.ui.subheadline).foregroundStyle(Theme.fgMuted) }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            if s.state == "streaming" {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(s.sync == "sync" ? "In sync: every commit waits for it, so a takeover loses nothing." : "Catching up: commits do not wait for it yet.")
                                        .font(.ui.footnote)
                                        .foregroundStyle(Theme.fgMuted)
                                    Spacer(minLength: 4)
                                    Text(s.lagBytes > 0 ? "\(DBFormat.bytes(s.lagBytes)) behind" : "up to date").font(.ui.footnote.monospacedDigit()).foregroundStyle(Theme.fgMuted)
                                }
                                .padding(.leading, 34)
                                .padding(.trailing, 16)
                                .padding(.vertical, 10)
                            }
                        }
                        if let t = s.takeover { takeover(t, s) }
                        if session.isAdmin {
                            DBSmallButton(title: "Remove Standby", tone: Theme.danger) { confirmRemove = true }
                        }
                    } else if let t = s.takeover, t.automatic {
                        takeover(t, s)
                    }
                    if !s.previous.isEmpty { previous(s.previous) }
                }
            } else {
                OldSkeletonRows(rows: 1)
            }
        }
        .confirmationDialog("Remove the standby?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove Standby", role: .destructive) { Task { await remove() } }
        } message: {
            Text("Its copy of the database is deleted, and this database stops keeping write-ahead log for it. You can add a standby again later; it copies the database anew.")
        }
        .confirmationDialog("Turn automatic takeover off?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Turn Off", role: .destructive) { Task { await setAutomatic(false) } }
        } message: {
            Text("If this server is lost, the standby takes over only once you confirm that \(status?.primaryNode ?? "the server") is really off.")
        }
        .sheet(isPresented: $promoting) {
            TypeToConfirmSheet(
                title: "Make the standby \(context.service.name)?",
                message: "The standby on \(status?.node ?? "the other server") becomes \(context.service.name): same name, address and variables, so apps reconnect on their own. The data on \(status?.primaryNode ?? "the lost server") is kept, detached, and the old database never starts there again. Only do this if \(status?.primaryNode ?? "that server") is really off.",
                name: context.service.name,
                action: "Make It the Database"
            ) {
                try await promote()
            }
        }
        .task(id: "\(context.service.id)-\(nonce)") {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .toast($toast)
    }

    private func lostCard(_ s: DBStandby) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(s.primaryNode ?? "The database’s server") is lost.").font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.danger)
            Text(s.takeover?.automatic == true && s.takeover?.fresh == true && s.takeover?.mode == "sync"
                 ? "The standby on \(s.node ?? "another server") takes over by itself once a majority of the servers agree it is lost."
                 : "The standby on \(s.node ?? "another server") can take over. Do it only if \(s.primaryNode ?? "that server") is really off: if it is running cut off, the writes it takes would be lost.")
                .font(.ui.footnote)
                .foregroundStyle(Theme.fgMuted)
                .fixedSize(horizontal: false, vertical: true)
            if session.isAdmin {
                Button("Make the Standby the Database") { promoting = true }
                    .font(.ui.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Theme.danger, in: .rect(cornerRadius: Theme.control))
                    .buttonStyle(.plain)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.danger.opacity(0.1), in: .rect(cornerRadius: Theme.card))
    }

    /// Automatic takeover (ADR 0033): a majority of the servers decides, and nothing acknowledged is lost.
    private func takeover(_ t: DBStandby.Takeover, _ s: DBStandby) -> some View {
        let known = t.automatic && t.fresh
        let ready = known && t.mode == "sync"
        return CardList {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(get: { t.automatic }, set: { on in
                    if on { Task { await setAutomatic(true) } } else { confirmOff = true }
                })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Take over automatically").font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                        Text("A majority of the servers decides that this one is lost, and the standby takes over without waiting for anyone. Nothing acknowledged is lost: while the database commits without its standby, the standby does not take over.")
                            .font(.ui.caption)
                            .foregroundStyle(Theme.fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Theme.success)
                #if os(macOS)
                .toggleStyle(.dsLabeled)
                #endif
                .disabled(!session.isAdmin || switching || (!t.automatic && !t.available))
                if !t.automatic, !t.available, let reason = t.reason, !reason.isEmpty {
                    Text(reason.capitalizedFirst).font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
                if switching, !t.automatic {
                    Text("Asking the servers to vote: this takes up to a minute.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
            }
            .padding(16)
            if t.automatic {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(!known ? Theme.fgSubtle : ready ? Theme.success : Theme.warning).frame(width: 8, height: 8)
                        Text(!known
                             ? "Unknown right now: the app cannot reach a majority of the voters\(t.readAt.map { " (last answer \(relativeTime($0)))" } ?? ""). The servers still decide among themselves."
                             : ready ? "Ready: if this server is lost, the standby takes over within about half a minute."
                             : "Not ready: the database commits without its standby until it has caught up, and meanwhile no takeover can happen.")
                            .font(.ui.footnote)
                            .foregroundStyle(Theme.fg)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let fenced = t.fenced, !fenced.isEmpty {
                        Text("\(fenced.joined(separator: ", ")) stopped \(fenced.count == 1 ? "its copy" : "their copies") of the database after being cut off or replaced, and \(fenced.count == 1 ? "keeps it" : "keep them") stopped.")
                            .font(.ui.footnote)
                            .foregroundStyle(Theme.fgMuted)
                    }
                    HStack(spacing: 10) {
                        Text("Voters").foregroundStyle(Theme.fgMuted)
                        ForEach(t.voters, id: \.self) { v in
                            HStack(spacing: 5) {
                                Circle().fill(v.voting ? Theme.success : v.online ? Theme.warning : Theme.danger).frame(width: 6, height: 6)
                                Text(v.name).foregroundStyle(Theme.fg)
                                if !v.online { Text("offline").foregroundStyle(Theme.fgMuted) }
                            }
                        }
                    }
                    .font(.ui.footnote)
                }
                .padding(16)
            }
        }
    }

    private func previous(_ list: [DBStandby.Previous]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Data a takeover left behind, kept in case you need something from it. Remove it on its server once you do not.")
                .font(.ui.footnote)
                .foregroundStyle(Theme.fgMuted)
            CardList {
                ForEach(list, id: \.self) { p in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(Text(p.name).fontWeight(.medium).foregroundStyle(Theme.fg)) on \(p.node.isEmpty ? "an unknown server" : p.node)")
                            .font(.ui.subheadline)
                            .foregroundStyle(Theme.fgMuted)
                        HStack(spacing: 4) {
                            Text("docker volume rm \(p.docker)").font(.ui.caption.monospaced()).foregroundStyle(Theme.fg).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            DBCopyButton(value: "docker volume rm \(p.docker)", label: "Copy the command")
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 8)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private func load() async {
        if let s: DBStandby = try? await context.client.get("\(context.dbPath)/standby", query: context.query) { status = s }
    }

    private func add() async {
        adding = true
        defer { adding = false }
        do {
            status = try await context.client.call("POST", "\(context.dbPath)/standby", query: context.query, body: Empty())
            toast = Toast(text: "Adding a standby: it copies the database, then follows it")
            nonce += 1
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func remove() async {
        guard await OwnerCheck.confirm("Remove the standby of \(context.service.name)") else { return }
        do {
            try await context.client.send("DELETE", "\(context.dbPath)/standby", query: context.query)
            toast = Toast(text: "Standby removed")
            nonce += 1
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func setAutomatic(_ automatic: Bool) async {
        struct Body: Encodable, Sendable { let automatic: Bool }
        switching = true
        defer { switching = false }
        do {
            status = try await context.client.call("POST", "\(context.dbPath)/standby/takeover", query: context.query, body: Body(automatic: automatic))
            toast = Toast(text: automatic ? "Automatic takeover is on: it is ready once the standby has caught up"
                                          : "Automatic takeover is off: a takeover needs your confirmation again")
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func promote() async throws {
        struct Body: Encodable, Sendable { let confirmName: String }
        struct Answer: Decodable, Sendable { let node: String? }
        guard await OwnerCheck.confirm("Make the standby \(context.service.name)") else { return }
        let r: Answer? = try await context.client.call("POST", "\(context.dbPath)/standby/promote", query: context.query,
                                                        body: Body(confirmName: context.service.name))
        toast = Toast(text: r?.node.map { "\(context.service.name) runs on \($0) now" } ?? "Takeover completed")
        nonce += 1
        await context.reload()
    }
}
