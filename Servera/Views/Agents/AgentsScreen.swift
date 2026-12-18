import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The dashboard's Agents (features/agents/AgentsPage.tsx): how to let an AI agent deploy and
/// operate projects here. One prompt that has the agent set itself up, the same steps by hand for
/// each agent, a token for agents without a browser, a note for the repository; beside them who is
/// signed in, the guardrails and what an agent can do.
struct AgentsScreen: View {
    @Environment(AppRouter.self) private var router
    @Environment(Session.self) private var session
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var agent = "claude"
    @State private var tokens: [AgentToken]?

    private var origin: String { homeOrigin(session.installation) }
    private var install: String { "curl -fsSL \(origin)/cli/install.sh | sh" }
    private var selected: AgentInfo? { AgentInfo.all.first { $0.id == agent } }

    private var prompt: String {
        [
            "Set up Servera for this project and deploy it:",
            "1. Install the CLI: `\(install)`",
            "2. Sign in: `servera login \(origin)`. Tell me the code it shows; I approve it in the browser.",
            "3. Add its MCP server for yourself: `servera mcp install` (or `--agent <yours>`), then reload your tools.",
            "4. With the servera tools: create a project, add the databases this code uses, set its variables, deploy this directory, give it a domain, and tell me the URL.",
            "Ask me before deleting anything.",
        ].joined(separator: "\n")
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    KitHeaderStack {
                        Text("Your AI agent creates services and databases, deploys, reads the logs and fixes what failed, with your rights.")
                            .font(KitInset.centered ? .system(size: 14) : .ui.subheadline)
                            .foregroundStyle(Theme.fgMuted)
                            .frame(maxWidth: KitInset.centered ? .infinity : nil, alignment: .leading)
                        HStack(spacing: KitInset.centered ? 8 : 10) {
                            ForEach(AgentInfo.all) { a in
                                Button {
                                    agent = a.id
                                    withAnimation(.snappy) { proxy.scrollTo("set-up", anchor: .top) }
                                } label: {
                                    AgentMark(id: a.id, size: KitInset.centered ? 28 : 30)
                                }
                                .buttonStyle(PressableStyle())
                                .accessibilityLabel("Set up \(a.name)")
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Works with")
                    }
                    if sizeClass == .regular {
                        HStack(alignment: .top, spacing: 48) {
                            VStack(alignment: .leading, spacing: 36) { main }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 36) { aside }
                                .frame(width: 300)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 36) {
                            main
                            aside
                        }
                    }
                }
                #if os(macOS)
                .macPageColumn()
                .padding(.top, 24)
                .padding(.bottom, 96)
                .dsPageLeading()
                #else
                .padding(.horizontal, sizeClass == .regular ? 32 : 16)
                .padding(.vertical, 20)
                .frame(maxWidth: 1240, alignment: .leading)
                .frame(maxWidth: .infinity)
                #endif
            }
            .background(Theme.bg)
        }
        .navigationTitle("Agents")
        .refreshable { await loadTokens() }
        .task { await loadTokens() }
    }

    // MARK: The guide

    @ViewBuilder
    private var main: some View {
        HomeSection(title: "Paste into your agent",
                    info: "Your agent installs the CLI, asks you to approve its sign-in on this dashboard, connects itself to Servera and deploys this project. You approve each step it asks about.") {
            AgentCopyPromptButton(text: prompt)
        } content: {
            #if os(macOS)
            // The prompt as the dashboard sets it: prose with its commands highlighted, the AI edge on top.
            Text(DSHighlight.code(prompt, .prose))
                .ds(DS.Text.caption, design: .mono, leading: .loose)
                .foregroundStyle(DS.fg)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .background(DS.logBg, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
                .overlay(alignment: .top) { DSAIEdge() }
            #else
            Text(prompt)
                .font(.ui.caption.monospaced())
                .lineSpacing(5)
                .foregroundStyle(Theme.fg)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(Theme.bgSubtle, in: .rect(cornerRadius: Theme.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
            #endif
        }

        HomeSection("Set up by hand", info: "Once per computer. The prompt above does the same steps for you.") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(AgentInfo.all + [AgentInfo(id: "other", name: "", command: "", where: "")]) { a in
                        Button { withAnimation(.snappy) { agent = a.id } } label: {
                            HStack(spacing: 6) {
                                AgentMark(id: a.id, size: 20)
                                if !a.name.isEmpty { Text(a.name) }
                            }
                            .font(.ui.caption.weight(.medium))
                            .foregroundStyle(agent == a.id ? Theme.fg : Theme.fgMuted)
                            .padding(.leading, 6)
                            .padding(.trailing, a.name.isEmpty ? 6 : 10)
                            .frame(height: 34)
                            .background(agent == a.id ? Theme.surface2 : .clear, in: .rect(cornerRadius: Theme.control))
                            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(agent == a.id ? Theme.borderStrong : .clear, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(a.name.isEmpty ? "Another agent" : a.name)
                        .accessibilityAddTraits(agent == a.id ? .isSelected : [])
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: agent)
            // Hairlines between the steps and no container: each step holds a snippet of its own.
            Group(subviews: steps) { subviews in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(subviews.enumerated()), id: \.offset) { _, subview in
                        Rectangle().fill(Theme.border).frame(height: 1)
                        subview
                    }
                }
            }
        }
        .id("set-up")

        HomeSection(title: "Without a browser",
                    info: "For CI jobs, servers and cloud agents. Limit the token to the projects it needs, with the least role that does the job, and an expiry. The MCP server and every CLI command read these variables.") {
            Button { router.openSettings(.tokens) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "key").font(.ui.caption.weight(.semibold))
                    Text("Create Token")
                }
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(Theme.fg)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
            }
            .buttonStyle(PressableStyle())
        } content: {
            HomeSnippet(code: "export SERVERA_URL=\(origin)\nexport SERVERA_TOKEN=srv_…")
        }

        HomeSection("Tell the next agent",
                    info: "An AGENTS.md in the repository tells any agent how the project is deployed. servera.ts describes the services, databases, variables and domains: servera config generate writes it from what runs now, servera config apply applies it.") {
            HomeSnippet(code: [
                "## Deploying",
                "This project runs on Servera (\(origin)).",
                "- `servera up` deploys this directory; `servera logs` shows how it runs.",
                "- Infrastructure is in servera.ts; change it, then `servera config apply`.",
                "- Never print or commit secrets; variables hold them.",
            ].joined(separator: "\n"), title: "AGENTS.md")
        }
    }

    @ViewBuilder
    private var steps: some View {
        step(1, "Install the CLI", tip: "It matches this installation's version and is checked against the release's checksums.") {
            HomeSnippet(code: install)
        }
        step(2, "Sign in", tip: "Opens this dashboard to approve the code it shows. The token stays on your computer.") {
            HomeSnippet(code: "servera login \(origin)")
        }
        step(3, selected.map { "Connect \($0.name)" } ?? "Connect your agent",
             tip: selected?.where ?? "Any agent that starts MCP servers over stdio: add this to its MCP settings.") {
            HomeSnippet(code: selected?.command ?? #"{ "mcpServers": { "servera": { "command": "servera", "args": ["mcp"] } } }"#)
                .id(agent)
                .transition(.opacity)
        }
    }

    private func step<Content: View>(_ n: Int, _ title: String, tip: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(n)")
                .font(.ui.caption.weight(.semibold))
                .foregroundStyle(Theme.fgMuted)
                .monospacedDigit()
                .frame(width: 24, height: 24)
                .background(Theme.surface2, in: .circle)
                .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 2) {
                    Text(title).font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fg)
                    HomeInfoButton(text: tip)
                }
                .frame(minHeight: 24)
                content()
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 16)
    }

    // MARK: Beside it

    @ViewBuilder
    private var aside: some View {
        let list = (tokens ?? []).sorted { ($0.lastUsedAt ?? .distantPast) > ($1.lastUsedAt ?? .distantPast) }
        HomeSection(title: "Signed in", count: tokens == nil ? nil : list.count) {
            Button { router.openSettings(.tokens) } label: {
                HStack(spacing: 4) {
                    Text("Manage")
                    Image(systemName: "arrow.right").font(.ui.caption2.weight(.semibold))
                }
                .font(.ui.caption.weight(.medium))
                .foregroundStyle(Theme.fgMuted)
            }
        } content: {
            if tokens == nil {
                Text("Loading…").font(.ui.caption).foregroundStyle(Theme.fgMuted)
            } else if list.isEmpty {
                Text("No agent or CLI yet.").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
            } else {
                CardList {
                    ForEach(list.prefix(4)) { t in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(t.name).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(t.lastUsedAt.map { relativeTime($0) } ?? "unused").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            }
        }

        HomeSection("Guardrails") {
            CardList {
                ForEach(AgentInfo.guardrails, id: \.0) { title, detail in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "checkmark.shield").font(.ui.subheadline).foregroundStyle(Theme.success).padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                            Text(detail).font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
        }

        HomeSection("What it can do") {
            CardList {
                ForEach(AgentInfo.capabilities, id: \.title) { c in AgentCapabilityRow(capability: c) }
            }
        }
    }

    private func loadTokens() async {
        if let list: [AgentToken] = try? await session.client.get("/tokens") { tokens = list }
    }
}

/// An API token as the Signed in list shows it (GET /tokens).
struct AgentToken: Decodable, Sendable, Identifiable {
    let id: UUID
    let name: String
    let lastUsedAt: Date?
}

/// An agent `servera mcp install --agent` configures, and where it keeps its MCP servers.
struct AgentInfo: Identifiable {
    let id: String
    let name: String
    let command: String
    let `where`: String

    static let all = [
        AgentInfo(id: "claude", name: "Claude Code", command: "servera mcp install", where: "Registers it with claude mcp add for your user; --project registers it for this repository."),
        AgentInfo(id: "cursor", name: "Cursor", command: "servera mcp install --agent cursor", where: "Writes ~/.cursor/mcp.json; --project writes .cursor/mcp.json."),
        AgentInfo(id: "vscode", name: "VS Code", command: "servera mcp install --agent vscode --project", where: "Writes .vscode/mcp.json in this repository."),
        AgentInfo(id: "codex", name: "Codex", command: "servera mcp install --agent codex", where: "Writes ~/.codex/config.toml; --project writes .codex/config.toml."),
        AgentInfo(id: "gemini", name: "Gemini CLI", command: "servera mcp install --agent gemini", where: "Writes ~/.gemini/settings.json; --project writes .gemini/settings.json."),
        AgentInfo(id: "windsurf", name: "Windsurf", command: "servera mcp install --agent windsurf", where: "Writes ~/.codeium/windsurf/mcp_config.json."),
    ]

    static let guardrails = [
        ("Your rights, no more", "An agent acts as the person or token it signs in with, and a token can be limited to projects and a role."),
        ("Asks before deleting", "Deleting a project, environment or service needs its name again, and agents ask you before destructive tools."),
        ("Stops when revoked", "Revoke its token in Settings and the agent loses access at once."),
    ]

    struct Capability {
        let icon: String
        let title: String
        let detail: String
    }

    static let capabilities = [
        Capability(icon: "paperplane", title: "Deploy", detail: "A directory, a Git repository or a Docker image, with its build and start settings."),
        Capability(icon: "cylinder", title: "Databases", detail: "Postgres, MySQL, MariaDB, Redis and MongoDB, with backups, restores and versions."),
        Capability(icon: "text.alignleft", title: "Logs", detail: "Build and runtime logs, and why a deploy failed, so it can fix it."),
        Capability(icon: "globe", title: "Domains & variables", detail: "Custom domains, variables with references, TCP proxies."),
        Capability(icon: "waveform.path.ecg", title: "Operate", detail: "Metrics, commands in containers, restarts, scaling."),
        Capability(icon: "doc.text", title: "Config as code", detail: "servera.ts in the repository, applied and generated."),
    ]
}

/// What an agent can do, a line each; the detail the dashboard keeps in a tooltip opens on a tap.
private struct AgentCapabilityRow: View {
    let capability: AgentInfo.Capability
    @State private var shown = false
    #if os(macOS)
    private static let lucide: [String: DSIcons] = [
        "Deploy": .rocket, "Databases": .database, "Logs": .scrollText,
        "Domains & variables": .globe, "Operate": .activity, "Config as code": .fileCodeCorner,
    ]
    #endif

    var body: some View {
        Button { shown = true } label: {
            HStack(spacing: 12) {
                #if os(macOS)
                // AgentsPage.tsx's CAPABILITIES icons.
                DSIcon(Self.lucide[capability.title] ?? .circle, size: 16).foregroundStyle(DS.fgMuted).frame(width: 20)
                #else
                Image(systemName: capability.icon).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).frame(width: 20)
                #endif
                Text(capability.title).font(.ui.subheadline).foregroundStyle(Theme.fg)
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(capability.detail)
        .popover(isPresented: $shown) {
            Text(capability.detail)
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fg)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 260, alignment: .leading)
                .padding(16)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// Each agent's mark on its brand's tile, as its app icon shows it (assets/agents in the dashboard).
struct AgentMark: View {
    let id: String
    var size: CGFloat = 24

    private static let tiles: [String: (UInt32, Bool)] = [
        "claude": (0xD97757, false), "cursor": (0x0B0B0C, false), "vscode": (0xFFFFFF, true),
        "codex": (0x0B0B0C, false), "gemini": (0xFFFFFF, true), "windsurf": (0x0B100F, false),
    ]

    var body: some View {
        let tile = Self.tiles[id]
        RoundedRectangle(cornerRadius: size * 0.26)
            .fill(tile.map { Color(red: Double(($0.0 >> 16) & 0xFF) / 255, green: Double(($0.0 >> 8) & 0xFF) / 255, blue: Double($0.0 & 0xFF) / 255) } ?? Theme.surface3)
            .overlay(RoundedRectangle(cornerRadius: size * 0.26).strokeBorder(Theme.border, lineWidth: 1))
            .frame(width: size, height: size)
            .overlay {
                if let tile {
                    Image("agent-\(id)").resizable().scaledToFit().frame(width: size * (tile.1 ? 0.64 : 0.58), height: size * (tile.1 ? 0.64 : 0.58))
                } else {
                    Image(systemName: "curlybraces").font(.system(size: size * 0.45, weight: .medium)).foregroundStyle(Theme.fgMuted)
                }
            }
            .accessibilityHidden(true)
    }
}

/// The prompt's copy button: the page's one primary action.
private struct AgentCopyPromptButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.ui.caption.weight(.semibold))
                Text(copied ? "Copied" : "Copy prompt")
            }
            .font(.ui.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accentFg)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Theme.accent, in: .rect(cornerRadius: Theme.control))
        }
        .buttonStyle(PressableStyle())
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}
