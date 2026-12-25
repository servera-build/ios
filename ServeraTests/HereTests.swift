#if os(iOS)
import SwiftUI
import Testing
@testable import Servera

/// Work that outlives its dialog says what became of it elsewhere, but not while the dialog is still there.
@MainActor
struct HereTests {
    @Observable final class Shown { var other = false; var gone = false }

    private struct Asks: View {
        let shown: Shown, here: Here
        var body: some View {
            if !shown.gone {
                Group { if shown.other { Text("Another question") } else { Text("The first question") } }.known(to: here)
            }
        }
    }

    @Test func staysWhenOneQuestionMakesWayForAnother() async throws {
        let shown = Shown(), here = Here()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Asks(shown: shown, here: here))
        window.isHidden = false
        defer { window.isHidden = true }
        func becomes(_ on: Bool) async -> Bool {
            for _ in 0..<100 where here.on != on { try? await Task.sleep(for: .milliseconds(20)) }
            return here.on == on
        }
        #expect(await becomes(true))
        withAnimation { shown.other = true }
        try await Task.sleep(for: .seconds(1))
        #expect(here.on)
        shown.gone = true
        #expect(await becomes(false))
    }
}
#endif
