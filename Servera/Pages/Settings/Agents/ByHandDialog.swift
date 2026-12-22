import SwiftUI

/// The commands the prompt has an agent run, for each agent, and the note for its repository.
struct ByHandDialog: View {
    let origin: String
    @Environment(\.isWide) private var wide
    @State private var id = "claude"
    @State private var way = Way.terminal

    private enum Way { case terminal, token, file }

    private var agent: Agent? { Agent.all.first { $0.id == id } }

    private var code: String {
        switch way {
        case .terminal: AgentWords.commands(origin, agent)
        case .token: AgentWords.withToken(origin, agent)
        case .file: AgentWords.file(origin)
        }
    }

    var body: some View {
        DialogFrame("Set Up \(agent?.name ?? "Another Agent")") {
            VStack(alignment: .leading, spacing: 16) {
                marks
                Segmented("How", selection: $way, options: [(.terminal, "Terminal"), (.token, "Token"), (.file, "AGENTS.md")])
                CodeBlock(code)
                if way != .file {
                    if let agent { Text(agent.location).type(.caption).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true) } else {
                        CodeBlock(AgentWords.settings, title: "Its MCP Settings")
                    }
                }
            }
            .animation(.panel, value: id)
            .animation(.panel, value: way)
        }
    }

    private var marks: some View {
        HStack(spacing: wide ? 6 : 2) {
            ForEach(Agent.all.map(\.id) + ["other"], id: \.self) { each in
                let name = Agent.all.first { $0.id == each }?.name ?? "Another Agent"
                Button { id = each } label: {
                    AgentMark(id: each, size: 22)
                        .frame(maxWidth: wide ? 52 : .infinity)
                        .frame(height: 40)
                        .background { if each == id { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(.surface3) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(each == id ? .isSelected : [])
                .help(name)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent")
        .sensoryFeedback(.selection, trigger: id)
    }
}
