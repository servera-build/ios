import SwiftUI

/// Sends one request to the running function, without a domain, and shows its answer (TestPanel.tsx,
/// ADR 0067): the status, how long it took, its content type and the body, JSON indented.
struct FnTestPanel: View {
    let context: ServiceContext
    let running: Bool
    @State private var method = "GET"
    @State private var path = "/"
    @State private var requestBody = ""
    @State private var sending = false
    @State private var answer: FnAnswer?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    private static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE"]

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                form
                Rectangle().fill(Theme.border).frame(height: 1)
                ScrollView { result.padding(16).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .navigationTitle("Test")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .sensoryFeedback(trigger: answer) { _, new in
            guard let new else { return nil }
            return new.status >= 400 ? .warning : .success
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Picker("Method", selection: $method) {
                    ForEach(Self.methods, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(Theme.fg)
                .frame(minWidth: 96, minHeight: 40)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                TextField("/", text: $path)
                    .font(.ui.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 40)
                    .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                    .accessibilityLabel("Path")
                    .accessibilityIdentifier("test-path")
                SmallButton(title: "Send", primary: true, busy: sending, action: send)
                    .disabled(!running)
                    .opacity(running ? 1 : 0.4)
            }
            if method != "GET" {
                TextField("{\"hello\": \"world\"}", text: $requestBody, axis: .vertical)
                    .lineLimit(3...6)
                    .font(.ui.footnote.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                    .accessibilityLabel("Body")
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private var result: some View {
        if !running {
            Text("Deploy the function to send it a request.").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
        } else if let failure {
            Text(failure).font(.ui.subheadline).foregroundStyle(Theme.danger)
        } else if let answer {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(String(answer.status))
                        .fontWeight(.medium)
                        .foregroundStyle(answer.status >= 500 ? Theme.danger : answer.status >= 400 ? Theme.warning : Theme.success)
                    Text("\(answer.durationMs) ms")
                    if let type = answer.headers["content-type"] ?? answer.headers["Content-Type"] {
                        Text(type).lineLimit(1)
                    }
                }
                .font(.ui.caption.monospacedDigit())
                .foregroundStyle(Theme.fgMuted)
                .accessibilityIdentifier("test-answer")
                Text(FnPretty.body(answer.body))
                    .font(.ui.caption.monospaced())
                    .foregroundStyle(Theme.fg)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if answer.truncated == true {
                    Text("Cut at 256 KiB.").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                }
            }
        } else {
            Text("The answer shows here.").font(.ui.subheadline).foregroundStyle(Theme.fgSubtle)
        }
    }

    private func send() {
        guard running, !sending else { return }
        let request = FnInvoke(method: method,
                               path: path.hasPrefix("/") ? path : "/" + path,
                               body: method == "GET" ? nil : requestBody,
                               headers: method != "GET" && FnPretty.looksJSON(requestBody) ? ["content-type": "application/json"] : nil)
        Task {
            sending = true
            defer { sending = false }
            do {
                answer = try await context.client.call("POST", "/services/\(context.service.id.uuidString)/invoke",
                                                       query: context.query, body: request)
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// A JSON body indented two spaces, its keys in the order they came (as JSON.stringify does);
/// anything else as it is.
enum FnPretty {
    static func looksJSON(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return (t.hasPrefix("{") && t.hasSuffix("}")) || (t.hasPrefix("[") && t.hasSuffix("]"))
    }

    static func body(_ body: String) -> String {
        guard looksJSON(body), (try? JSONSerialization.jsonObject(with: Data(body.utf8))) != nil else { return body }
        var out = ""
        var depth = 0
        var inString = false
        var escaped = false
        let chars = Array(body)
        var i = 0
        func newline() { out += "\n" + String(repeating: "  ", count: depth) }
        while i < chars.count {
            let c = chars[i]
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                i += 1
                continue
            }
            switch c {
            case "\"":
                inString = true
                out.append(c)
            case "{", "[":
                // An empty object or array stays on its line.
                var j = i + 1
                while j < chars.count, chars[j].isWhitespace { j += 1 }
                if j < chars.count, chars[j] == (c == "{" ? "}" : "]") {
                    out += c == "{" ? "{}" : "[]"
                    i = j
                } else {
                    out.append(c)
                    depth += 1
                    newline()
                }
            case "}", "]":
                depth -= 1
                newline()
                out.append(c)
            case ",":
                out.append(c)
                newline()
            case ":":
                out += ": "
            case _ where c.isWhitespace:
                break
            default:
                out.append(c)
            }
            i += 1
        }
        return out
    }
}
