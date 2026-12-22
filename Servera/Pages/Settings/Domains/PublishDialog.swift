import SwiftUI

/// Says that nothing here is open to anyone yet, and opens it (ADR 0113): only while the installation
/// is private, the button for its administrators.
struct PublishRow: View {
    /// Says which name waits: where the addresses of the installation itself would be.
    var names = false
    let publish: (Publishing) -> Void
    @Environment(Session.self) private var session
    /// Not on an installation from before it could be published from here.
    @State private var can = false

    var body: some View {
        if session.isPrivate {
            EmptyRow("On this computer only", note: names && can ? Publishing.waiting(session.baseDomain) : nil) {
                if can {
                    // As it is now: Cloudflare may have been connected since.
                    WorkButton("Publish…", .primary, .small) { publish(try await session.client.get("/settings/publish")) }
                }
            }
            .task {
                guard session.isAdmin, let now: Publishing = try? await session.client.get("/settings/publish") else { return }
                can = now.canPublish
            }
        }
    }
}

/// Publishing, walked through: Cloudflare's token, the domain with what opens under it, and the wait
/// until it answers. It can be closed there: the server goes on by itself.
struct PublishDialog: View {
    let changed: () async -> Void
    @State private var state: Publishing
    @State private var step: Publishing.Step
    @Environment(Session.self) private var session

    init(_ state: Publishing, changed: @escaping () async -> Void) {
        self.changed = changed
        _state = State(initialValue: state)
        _step = State(initialValue: state.step)
    }

    var body: some View {
        Group {
            switch step {
            case .token: TokenStep(state: state, back: state.step == .domain ? { step = .domain } : nil) { now in
                take(now)
                Task { await changed() }
            }
            case .domain: DomainStep(state: state, replace: { step = .token }) { published in
                take(published)
                await session.load()
                await changed()
            }
            case .progress: OpeningStep(state: state)
            }
        }
        .takesOnePress(step)
        .transition(.opacity)
        .animation(.surface, value: step)
        .task(id: step) {
            guard step == .progress else { return }
            while !Task.isCancelled, !state.open {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let now: Publishing = try? await session.client.get("/settings/publish") else { continue }
                withAnimation(.surface) { state = now }
            }
            if !Task.isCancelled { await changed() }
        }
    }

    private func take(_ now: Publishing) {
        state = now
        step = now.step
    }
}

private struct TokenStep: View {
    let state: Publishing
    /// The way back to the domains, from a token that works.
    let back: (() -> Void)?
    let took: (Publishing) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var failure: String?

    var body: some View {
        let empty = token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, wrong = failure ?? (empty ? state.tokenProblem?.asSentence : nil)
        DialogFrame("Publish", text: "Your apps open to everyone. Visitors come through your own Cloudflare account: a free one is enough, without a domain, and nothing has to be opened on your router.") {
            VStack(alignment: .leading, spacing: 12) {
                FormField("API token", hint: "[Create one in Cloudflare](\(Publishing.newToken)): what it needs is chosen there.",
                          wants: empty ? "Paste the token" : nil) {
                    Field("API token", text: $token, secure: true, wrong: wrong != nil, focusesFirst: true)
                }
                // Under the hint, which stays: it is where another token comes from.
                RedLine(wrong)
            }
        } footer: {
            if let back { Button("Back", action: back).dialogButton() } else { Button("Cancel") { dismiss() }.dialogButton(leaves: true) }
            WorkButton("Continue", .primary) { await save() }.keyboardShortcut(.defaultAction)
        }
        .onChange(of: token) { failure = nil }
    }

    private func save() async {
        failure = nil
        do {
            let _: SetCloudflare = try await session.client.call("PUT", "/settings/cloudflare", body: ["token": token.trimmingCharacters(in: .whitespacesAndNewlines)])
            let now: Publishing = try await session.client.get("/settings/publish")
            token = ""
            took(now)
        } catch { failure = error.said }
    }
}

private struct DomainStep: View {
    let state: Publishing
    let replace: () -> Void
    let published: (Publishing) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Publishing.Choice?
    @State private var failure: String?

    init(state: Publishing, replace: @escaping () -> Void, published: @escaping (Publishing) async -> Void) {
        self.state = state
        self.replace = replace
        self.published = published
        _chosen = State(initialValue: state.usable.first)
    }

    var body: some View {
        DialogFrame("Publish") {
            VStack(alignment: .leading, spacing: 20) {
                if state.usable.count > 1 || !state.unusable.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        if state.usable.count > 1 {
                            FormField("Address") { PickerButton("Address", selection: $chosen, options: state.usable.map { (Optional($0), $0.title) }, asField: true) }
                        }
                        ForEach(state.unusable, id: \.name) { z in
                            Text("\(z.name): \(z.problem ?? "")").type(chosen == nil ? .body : .caption).foregroundStyle(.fgMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let chosen {
                    VStack(alignment: .leading, spacing: 14) {
                        PublishedLines(lines: state.lines(under: chosen.name))
                        Text("Everyone can open these. The dashboard asks for a sign-in.").type(.caption).foregroundStyle(.fgMuted)
                    }
                }
                RedLine(failure)
            }
        } footer: {
            Button("Replace Token…", action: replace).buttonStyle(.pill(.ghost)).modifier(AsideButton())
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Publish", .primary) { await publish() }.keyboardShortcut(.defaultAction).disabled(chosen == nil)
        }
        .onChange(of: chosen) { failure = nil }
    }

    private func publish() async {
        failure = nil
        guard let chosen else { return }
        var body = ["domain": chosen.name]
        if let account = chosen.account { body["account"] = account }
        do { await published(try await session.client.post("/settings/publish", body: body)) } catch {
            withAnimation(.panel) { failure = error.said }
        }
    }
}

private struct OpeningStep: View {
    let state: Publishing
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let frame = DialogFrame(state.open ? "Published" : "Opening…") {
            VStack(alignment: .leading, spacing: 20) {
                PublishedLines(lines: state.lines(), links: state.open)
                HStack(alignment: .top, spacing: 8) {
                    // Its turning is its own: where it stands does not move with it.
                    if !state.open { Spinner(size: 14).geometryGroup().padding(.top, 2) }
                    Text(state.open ? "Open to everyone" : state.problem?.asSentence ?? "Cloudflare takes up to a few minutes for a new name.")
                        .fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
                }
                .type(.body)
                .foregroundStyle(.fgMuted)
            }
        } footer: {
            if state.open { Button("Done") { dismiss() }.modifier(MainDialogButton(leaves: true)) } else {
                Button("Close") { dismiss() }.dialogButton(leaves: true)
            }
        }
        if state.open { frame.done() } else { frame }
    }
}

/// Whose address each is, and the address; as many as there are, the list scrolls.
private struct PublishedLines: View {
    let lines: [Publishing.Line]
    var links = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        DialogList(cap: 300) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                ForEach(lines) { line in
                    GridRow {
                        Text(line.name).foregroundStyle(.fgMuted).lineLimit(1).truncationMode(.middle)
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            if links, let url = line.url {
                                Button { openURL(url) } label: { address(line).underline(color: Ink.borderStrong.color(on: .over)) }.buttonStyle(.plain).accessibilityHint("Opens it")
                            } else { address(line) }
                            if line.teamOnly { Text("Team only").foregroundStyle(.fgMuted).fixedSize() }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .type(.body)
        }
    }

    private func address(_ line: Publishing.Line) -> Text { Text(line.address.breaking).foregroundStyle(.fg) }
}
