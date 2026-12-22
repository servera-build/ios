import SwiftUI

/// An agent that `servera mcp install` configures, and where it keeps its MCP servers.
struct Agent: Identifiable, Sendable {
    let id: String
    let name: String
    /// How a name says that it is this one: "Claude Code on alex-macbook", "claude-reviewer".
    fileprivate let match: String
    let install: String
    let location: String

    static let all = [
        Agent(id: "claude", name: "Claude Code", match: #"\bclaude\b"#, install: "servera mcp install", location: "Adds it for your user; --project adds it to this repository"),
        Agent(id: "cursor", name: "Cursor", match: #"\bcursor\b"#, install: "servera mcp install --agent cursor", location: "Writes ~/.cursor/mcp.json; --project writes .cursor/mcp.json"),
        Agent(id: "vscode", name: "VS Code", match: #"\b(vs ?code|copilot)\b"#, install: "servera mcp install --agent vscode --project", location: "Writes .vscode/mcp.json in this repository"),
        Agent(id: "codex", name: "Codex", match: #"\bcodex\b"#, install: "servera mcp install --agent codex", location: "Writes ~/.codex/config.toml; --project writes .codex/config.toml"),
        Agent(id: "gemini", name: "Gemini CLI", match: #"\bgemini\b"#, install: "servera mcp install --agent gemini", location: "Writes ~/.gemini/settings.json; --project writes .gemini/settings.json"),
        Agent(id: "windsurf", name: "Windsurf", match: #"\bwindsurf\b"#, install: "servera mcp install --agent windsurf", location: "Writes ~/.codeium/windsurf/mcp_config.json"),
    ]

    /// The agent a token is named after, if it is.
    static func named(_ name: String) -> Agent? { all.first { name.range(of: $0.match, options: [.regularExpression, .caseInsensitive]) != nil } }
}

/// What an agent is told, and what one types instead (features/agents/agents.ts).
enum AgentWords {
    private static func installCLI(_ origin: String) -> String { "curl -fsSL \(origin)/cli/install.sh | sh" }

    /// What any agent needs to be told to set itself up here and deploy what it is working on.
    static func prompt(_ origin: String) -> String {
        """
        Set up Servera for this project and deploy it:
        1. Install the CLI: `\(installCLI(origin))`
        2. Sign in: `servera login \(origin)`. Tell me the code it shows; I approve it in the browser.
        3. Add its MCP server for yourself: `servera mcp install` (or `--agent <yours>`), then reload your tools.
        4. With the servera tools: create a project, add the databases this code uses, set its variables, deploy this directory, give it a domain, and tell me the URL.
        Ask me before deleting anything.
        """
    }

    /// The same by hand, for one agent; without one, up to where its own settings begin.
    static func commands(_ origin: String, _ agent: Agent?) -> String {
        ([installCLI(origin), "servera login \(origin)"] + (agent.map { [$0.install] } ?? [])).joined(separator: "\n")
    }

    /// Where no browser can approve a sign-in, a token stands in for it.
    static func withToken(_ origin: String, _ agent: Agent?) -> String {
        ([installCLI(origin), "export SERVERA_URL=\(origin)", "export SERVERA_TOKEN=srv_…"] + (agent.map { [$0.install] } ?? [])).joined(separator: "\n")
    }

    /// For an agent that `servera mcp install` does not know.
    static let settings = """
    {
      "mcpServers": {
        "servera": {
          "command": "servera",
          "args": [
            "mcp"
          ]
        }
      }
    }
    """

    /// Tells whoever works on the repository next how it is deployed.
    static func file(_ origin: String) -> String {
        """
        ## Deploying
        This project runs on Servera (\(origin)).
        - `servera up` deploys this directory; `servera logs` shows how it runs.
        - Infrastructure is in servera.ts; change it, then `servera config apply`.
        - Never print or commit secrets; variables hold them.
        """
    }
}

/// An agent's own mark, bare like every icon; one without a colour of its own takes the text's.
struct AgentMark: View {
    let id: String?
    var size: CGFloat = 20

    var body: some View {
        Group {
            switch id {
            case "vscode", "gemini": Image("agent-\(id!)").resizable().scaledToFit()
            case "claude": Image("agent-claude").renderingMode(.template).resizable().scaledToFit().foregroundStyle(Color(red: 0.851, green: 0.467, blue: 0.341))
            case let id? where Agent.all.contains { $0.id == id }: Image("agent-\(id)").renderingMode(.template).resizable().scaledToFit().foregroundStyle(.fg)
            default: Icon(.braces, size: size).foregroundStyle(.fgMuted)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
