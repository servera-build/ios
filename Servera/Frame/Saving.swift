import Foundation

/// What is being saved. A deploy takes what the server has, and a field saves when it is left, once the
/// press that left it is over. Where that press was on Deploy, the value would come after it.
@MainActor
enum Saving {
    private static var count = 0

    /// Lets a deploy wait for this, however it ends.
    static func hold<T: Sendable>(_ save: () async throws -> T) async throws -> T {
        count += 1
        defer { count -= 1 }
        return try await save()
    }

    /// Returns once what was typed until now is saved.
    static func done() async {
        repeat { try? await Task.sleep(for: .milliseconds(100)) } while count > 0 && !Task.isCancelled
    }
}
