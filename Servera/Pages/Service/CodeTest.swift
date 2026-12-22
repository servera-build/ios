import SwiftUI

/// A place in one of the function's files, as a line of its log names it.
struct CodePlace: Equatable {
    let path: String
    let line: Int
    let column: Int
}

/// Sends one request to the running function, without a domain, and shows what it answered and what it
/// printed for it (ADR 0067). It stands beside the code; where there is no room for both, over it.
struct CodeTest: View {
    let project: ProjectModel
    let item: CanvasService
    @Bindable var desk: FnDesk
    let flight: Deployment?
    let edited: Bool
    let files: [String]
    var covers = false
    /// Leads to a line of the code.
    let onPlace: (CodePlace) -> Void
    let close: () -> Void

    @Environment(\.isWide) private var wide
    @State private var sent: Sent?
    /// The answer before stays in its place until the next one is there.
    @State private var last: Sent?
    /// It was asked for while a deployment was on its way: the answer is to be the new code's.
    @State private var waits = false
    @State private var headers = false
    @State private var lines: [Printed] = []
    @State private var more = false
    @FocusState private var typing: Bool

    private static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE"]

    /// A request that was sent, and what came back.
    private struct Sent: Equatable {
        let at = Date.now
        /// The log is read from here on: the last line that was there before.
        var after: String?
        /// Where the log ended is known; otherwise nothing can be told apart, and none is shown.
        var logs = false
        /// There were changes in the editor that are not deployed.
        let edited: Bool
        /// Nothing of it was running, so the request starts it first.
        let idle: Bool
        var answeredAt: Date?
        var answer: FnAnswer?
        var error: String?
    }

    private struct Printed: Decodable, Sendable, Equatable, Identifiable {
        let id: String
        let level: String?
        let message: String
    }

    private struct PrintedPage: Decodable, Sendable {
        let entries: [Printed]
        let newest: String?
        let hasMore: Bool?
    }

    private var running: Bool { item.deployment?.status == .active }
    private var up: Bool { flight?.inProgress == true }
    private var busy: Bool { waits || sent != nil && sent?.answeredAt == nil }
    /// Under the page's own padding, where the panel covers the page.
    private var side: CGFloat { covers && wide ? 32 : 20 }

    var body: some View {
        if covers {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if wide { IconButton(.chevronLeft, "Back", action: close).keyboardShortcut(.cancelAction) }
                    Text("Test").type(wide ? .subtitle : .title, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if !wide { IconButton(.x, "Close", size: 20, action: close).padding(.trailing, -8) }
                }
                .padding(.leading, wide ? 14 : 20)
                .padding(.trailing, 20)
                .padding(.top, wide ? 12 : 20)
                .padding(.bottom, 12)
                content(bottom: 32)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        } else {
            VStack(spacing: 0) {
                HStack {
                    Text("Test").type(.body, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
                    Spacer()
                    IconButton(.x, "Close", action: close)
                }
                .padding(.leading, 20)
                .padding(.trailing, 10)
                .frame(height: 56)
                content(bottom: 20)
            }
            .onPane()
            .frame(maxHeight: .infinity, alignment: .top)
            #if os(macOS)
            .onExitCommand(perform: close)
            #endif
        }
    }

    @ViewBuilder
    private func content(bottom: CGFloat) -> some View {
        ask.padding(.horizontal, side)
        ScrollView {
            answer.padding(.horizontal, side).padding(.bottom, bottom).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        // As tall as what it holds, up to the page's foot.
        .frame(maxHeight: covers ? .infinity : nil)
        .fixedSize(horizontal: false, vertical: false)
        .task(id: sent?.at) { await follow() }
        .onChange(of: flight?.status) {
            guard waits, !up else { return }
            waits = false
            if flight?.status == .active { send() }
        }
    }

    // MARK: The request

    /// In one field, as an address is.
    private var ask: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                Menu {
                    Picker("Method", selection: $desk.request.method) { ForEach(Self.methods, id: \.self) { Text($0).tag($0) } }.pickerStyle(.inline).labelsHidden()
                } label: {
                    HStack(spacing: 4) {
                        Text(desk.request.method).type(.caption, .medium).foregroundStyle(.fg)
                        Icon(.chevronDown, size: 14).foregroundStyle(.fgMuted)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 8)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .menuIndicator(.hidden)
                .menuStyle(.button)
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("Method")
                TextField("Path", text: $desk.request.path, prompt: Text("/").foregroundStyle(.fgSubtle))
                    .textFieldStyle(.plain)
                    .type(.caption, mono: true)
                    .foregroundStyle(.fg)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .submitLabel(.send)
                    #endif
                    .focused($typing)
                    .onSubmit(go)
                    .frame(maxHeight: .infinity)
                    .accessibilityIdentifier("test-path")
                Button(action: go) { HStack(spacing: 6) { if busy { Spinner(size: 14) }; Text("Send") } }
                    .buttonStyle(.pill(.primary, .small))
                    .disabled(busy || !(running || up))
                    .keyboardShortcut(.return, modifiers: .command)
                    .padding(.trailing, 4)
                    .accessibilityIdentifier("test-send")
            }
            .frame(height: wide ? 40 : 48)
            .modifier(FieldGround(focused: typing))
            if desk.request.method != "GET" {
                TextArea("Body", text: $desk.request.body, prompt: "{\"hello\": \"world\"}", mono: true, lines: 3...12)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
            }
        }
        #if os(macOS)
        .onAppear { typing = true }
        #endif
    }

    private func go() {
        guard !busy else { return }
        if up { waits = true } else if running { send() }
    }

    private func send() {
        let request = desk.request, client = project.client, query = project.query, id = item.id.uuidString, logs = "/projects/\(project.id.uuidString)/logs"
        var now = Sent(edited: edited, idle: item.condition.is == "idle")
        sent = now
        Task {
            if let before: PrintedPage = try? await client.get(logs, query: query.merging(["from": "15m", "services": id, "limit": "1"]) { _, b in b }) {
                now.after = before.newest
                now.logs = true
            }
            let json = request.method != "GET" && FnPretty.looksJSON(request.body)
            let body = FnInvoke(method: request.method, path: request.path.hasPrefix("/") ? request.path : "/" + request.path,
                                body: request.method == "GET" ? nil : request.body, headers: json ? ["content-type": "application/json"] : nil)
            do { now.answer = try await client.call("POST", "/services/\(id)/invoke", query: query, body: body) } catch { now.error = error.localizedDescription }
            now.answeredAt = .now
            sent = now
            last = now
        }
    }

    /// The function's log since the request. A line reaches the store about half a second after it was
    /// printed, on a busy server later.
    private func follow() async {
        guard let at = sent?.at else { return }
        while !Task.isCancelled, sent?.answeredAt == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let sent, sent.at == at, let answered = sent.answeredAt else { return }
        lines = []
        more = false
        guard sent.logs else { return }
        var query = project.query.merging(["from": "15m", "services": item.id.uuidString, "limit": "200"]) { _, b in b }
        query["after"] = sent.after
        while !Task.isCancelled, answered.timeIntervalSinceNow > -20 {
            if let page: PrintedPage = try? await project.client.get("/projects/\(project.id.uuidString)/logs", query: query), page.entries != lines {
                withAnimation(.surface) { lines = page.entries; more = page.hasMore == true }
            }
            try? await Task.sleep(for: .seconds(answered.timeIntervalSinceNow > -4 ? 0.4 : 2))
        }
    }

    // MARK: The answer

    @ViewBuilder
    private var answer: some View {
        if waits || !(running || up) && sent == nil {
            Text(waits ? "Waiting for the deployment" : "\(item.service.name) is not running").type(.body).foregroundStyle(.fgMuted).padding(.top, 20)
        } else {
            TimelineView(.periodic(from: .now, by: 0.5)) { time in
                let gone = sent.map { time.date.timeIntervalSince($0.at) } ?? 0, pending = sent != nil && sent?.answeredAt == nil, late = pending && gone >= 1
                if late, let sent {
                    Text("\(sent.idle ? "Starting" : "Waiting") \(Format.stopwatch(gone))").type(.body).monospacedDigit().foregroundStyle(.fgMuted).padding(.top, 20)
                } else if let shown = pending ? last : sent {
                    result(shown).opacity(pending ? 0.5 : 1)
                }
            }
        }
    }

    private func result(_ sent: Sent) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let error = sent.error {
                Text(error.prefix(1).uppercased() + error.dropFirst()).type(.body).foregroundStyle(.danger).textSelection(.enabled).padding(.top, 20)
            }
            if let a = sent.answer {
                HStack(spacing: 10) {
                    Text(String(a.status)).type(.body, .semibold).foregroundStyle(a.status >= 500 ? .danger : .fg)
                    Text(Format.latency(Double(a.durationMs))).type(.body).foregroundStyle(.fgMuted)
                    if sent.edited { Text("before your changes").type(.body).foregroundStyle(.fgMuted).lineLimit(1) }
                    Spacer(minLength: 0)
                    Button("Headers") { withAnimation(.surface) { headers.toggle() } }.buttonStyle(.pill(.ghost, .small)).padding(.trailing, -12)
                        .accessibilityAddTraits(headers ? .isSelected : [])
                }
                .monospacedDigit()
                .padding(.top, 12)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("test-answer")
                if headers {
                    Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 4) {
                        ForEach(a.headers.sorted { $0.key < $1.key }, id: \.key) { name, value in
                            GridRow {
                                Text(name).foregroundStyle(.fgMuted)
                                Text(value).foregroundStyle(.fg).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .type(.caption, mono: true)
                    .padding(.top, 4)
                    .transition(.opacity)
                }
                if !a.body.isEmpty {
                    Text(FnPretty.body(a.body)).type(.caption, mono: true).lineSpacing(4).foregroundStyle(.fg).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 10)
                }
                if a.truncated == true { Text("Cut at 256 KB.").type(.caption).foregroundStyle(.fgMuted).padding(.top, 8) }
            }
            if !lines.isEmpty {
                Text("Log").type(.body, .semibold).foregroundStyle(.fg).padding(.top, 28).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 4) { ForEach(lines) { line($0) } }
                if more { Text("The rest is in Logs.").type(.caption).foregroundStyle(.fgMuted).padding(.top, 8) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ line: Printed) -> some View {
        let text = marked(line.message.replacing(#/\u{1b}\[[0-9;?]*[A-Za-z]/#, with: ""))
        return Text(text).type(.caption, mono: true).lineSpacing(4).foregroundStyle(.fg).tint(Color.primary).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) { if line.level == "error" { Rectangle().fill(.danger).frame(width: 3).offset(x: -12) } }
            .environment(\.openURL, OpenURLAction { url in
                let parts = url.fragment()?.split(separator: ":") ?? []
                guard url.scheme == "code", parts.count == 2, let path = url.path().removingPercentEncoding else { return .systemAction }
                onPlace(CodePlace(path: String(path.dropFirst()), line: Int(parts[0]) ?? 1, column: Int(parts[1]) ?? 1))
                return .handled
            })
    }

    /// A line of the log whose places in the code lead there. The agent puts a function's files in
    /// /fn/app (internal/agent/function.go); each runtime says a line its own way: "index.ts:7:41",
    /// 'main.py", line 12', "index.php on line 3".
    private func marked(_ text: String) -> AttributedString {
        var out = AttributedString(), end = text.startIndex
        for m in text.matches(of: #/\/fn\/app\/([\w./\-]+?)(?::(\d+)(?::(\d+))?|", line (\d+)| on line (\d+))/#) {
            let path = String(m.1)
            guard files.contains(path), let line = m.2 ?? m.4 ?? m.5 else { continue }
            let from = text.index(m.range.lowerBound, offsetBy: "/fn/app/".count)
            out += AttributedString(text[end..<from])
            var place = AttributedString(text[from..<m.range.upperBound])
            var url = URLComponents()
            url.scheme = "code"
            url.host = "file"
            url.path = "/" + path
            url.fragment = "\(line):\(m.3 ?? "1")"
            place.link = url.url
            place.underlineStyle = .single
            out += place
            end = m.range.upperBound
        }
        return out + AttributedString(text[end...])
    }
}
