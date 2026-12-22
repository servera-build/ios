import SwiftUI

// The pieces Settings' panes share, beyond Kit/Form.swift: a section with a count and an (i), a
// status line with its action, initials, a copyable field, the note a failed check leaves, and the
// way to the dashboard for what the server keeps to a signed-in browser.

/// People's pictures, kept by address while the app runs: the address changes with each upload,
/// so a kept picture is never stale, and a list of members asks for each one once.
@MainActor
enum AvatarImages {
    private static var kept: [String: UIImage] = [:]

    static func image(_ address: String, client: APIClient) async -> UIImage? {
        if let image = kept[address] { return image }
        guard let data = try? await client.data(at: address), let image = UIImage(data: data) else { return nil }
        kept[address] = image
        return image
    }
}

// MARK: - The dashboard, for what only a signed-in browser may do

/// The dashboard's Settings pane on the installation, for the system's browser.
/// What a person does to a control, in a sentence: "click" on the Mac, "tap" on a phone.
#if os(macOS)
let setPress = "click"
#else
let setPress = "tap"
#endif

func setDashboardURL(_ installation: Installation, pane: String) -> URL {
    var components = URLComponents(url: installation.dashboardURL, resolvingAgainstBaseURL: false) ?? URLComponents()
    components.path = "/settings"
    components.fragment = pane
    return components.url ?? installation.dashboardURL
}

// MARK: - Time and sizes, in the dashboard's words

/// An error page's markup and entities taken out of a channel's answer, cut to a line (plainError).
func setPlainError(_ text: String, max: Int = 160) -> String {
    var text = text
    if let page = text.range(of: #"<(!doctype|html|head|body)\b"#, options: [.regularExpression, .caseInsensitive]), page.lowerBound > text.startIndex {
        text = String(text[..<page.lowerBound]).replacingOccurrences(of: #"[\s:;,-]+$"#, with: "", options: .regularExpression)
    }
    let plain = text
        .replacingOccurrences(of: #"<[^>]*>"#, with: " ", options: .regularExpression)
        .replacingOccurrences(of: #"&[a-z]+;"#, with: " ", options: [.regularExpression, .caseInsensitive])
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    return plain.count > max ? String(plain.prefix(max - 1)).trimmingCharacters(in: .whitespaces) + "…" : plain
}

#if os(macOS)
// MARK: - The Mac's look (docs/design.md)

#endif

#if os(macOS)
#endif
