import SwiftUI

/// A cron job that only sends an HTTP request (ADR 0118): which one, and how hard it tries.
struct RequestSource: View {
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        let request = settings["source.request"]
        Pane {
            TextSetting("source.request.url", hint: "${{NAME}} is a variable of this service, here and in the headers and the body.", example: "https://api.example.com/jobs",
                        check: SettingCheck.requestURL, mono: true, long: true)
            SavedChoiceRow(path: "source.request.method", value: request["method"].string.flatMap { $0.isEmpty ? nil : $0 } ?? "GET",
                           options: AddRequest.methods.map { SettingChoice(id: $0, label: $0) })
            headers(request)
            TextSetting("source.request.body", hint: "Sent as JSON when it is JSON.", prompt: "None", check: { text in
                var request = request
                request["body"] = .string(text)
                return SettingCheck.requestSize(request)
            }, mono: true, lines: true)
            NumberSetting(path: "source.request.retries", hint: "How often a request that failed is sent again: after 1 second, then 2, 4 and so on.", prompt: "0",
                          check: SettingCheck.whole(0...10), steps: 0...10)
            NumberSetting(path: "source.request.timeoutSeconds", hint: "How long each try may take.", prompt: "30", unit: "s", check: SettingCheck.whole(1...3600))
        }
    }

    private func headers(_ request: JSONValue) -> some View {
        let path = "source.request.headers"
        return SettingField(title: SettingRules.labels[path] ?? path, hint: "One on each line. Keep a token in a variable.", waiting: settings.waiting(path),
                            value: (request["headers"].array ?? []).compactMap(\.string).joined(separator: "\n"),
                            prompt: "None", example: "Authorization: Bearer ${{TOKEN}}", check: { text in
            var request = request
            request["headers"] = Self.list(text)
            return SettingCheck.headers(Self.lines(text)) ?? SettingCheck.requestSize(request)
        }, mono: true, lines: true, lang: .headers) { text in
            try await settings.save(path, Self.list(text))
        }
        .anchored(path)
    }

    /// What is written on each line, without the empty ones.
    static func lines(_ text: String) -> [String] { text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    private static func list(_ text: String) -> JSONValue {
        let lines = lines(text)
        return lines.isEmpty ? .null : .array(lines.map(JSONValue.string))
    }
}
