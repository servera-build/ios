/// What a text field has said since the page last agreed with it. While someone types fast, an update can
/// come with the text of a letter ago: put back into the field, it would take away what was typed since.
struct Echo {
    private var said: [String] = []

    mutating func say(_ text: String) { said.append(text) }

    /// Whether the page's `text` is to be put into a field that shows `shown`: not where it only repeats the field.
    mutating func isNews(_ text: String, to shown: String) -> Bool {
        if text != shown, let at = said.lastIndex(of: text) {
            said.removeSubrange(...at)
            return false
        }
        said = []
        return text != shown
    }
}
