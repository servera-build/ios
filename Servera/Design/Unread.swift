import Foundation

/// Why something could not be read, in one line.
enum Unread {
    private static let away = "Servera did not answer", offline = "This device is offline"

    /// Nobody answered, or only what stands in front of Servera did.
    static func isAway(_ error: Error) -> Bool { error is URLError || [0, 502, 503, 504].contains((error as? APIError)?.status) }

    static func why(_ error: Error) -> String {
        guard isAway(error) else { return error.localizedDescription }
        return (error as? URLError)?.code == .notConnectedToInternet ? offline : away
    }

    /// A reason that says it all, whatever was asked.
    static func saysAll(_ reason: String) -> Bool { [away, offline].contains(reason) }
}

extension Error {
    /// Why something that was asked for did not happen: the installation's own words, or that nobody answered.
    var said: String {
        guard Unread.isAway(self), (self as? APIError)?.message == nil else { return localizedDescription }
        return (self as? URLError)?.code == .notConnectedToInternet ? Unread.why(self) : "Cannot reach Servera. Try again in a moment."
    }
}
