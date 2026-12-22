import Testing
@testable import Servera

/// Which page the way in shows, by where this Mac stands.
@MainActor
struct EntrancePageTests {
    private struct Mac: MacStanding {
        var isRemoving = false, needsApproval = false, settingUp = false, stopped = false, dismissed = false
        var elsewhere: String?
        var made = false, running = false, connected = false
        var needsOwner: Bool?
    }
    private func page(asked: Bool = true, watched: Bool = false, _ change: (inout Mac) -> Void = { _ in }) -> MacFirstRun.Page {
        var mac = Mac()
        change(&mac)
        return .of(mac, asked: asked, watched: watched)
    }

    @Test func theFirstScreenAndTheForm() {
        #expect(page(asked: false) == .choose)
        #expect(page() == .account)
        #expect(page { $0.needsApproval = true } == .approve)
        #expect(page { $0.elsewhere = "servera.example.com" } == .taken)
        #expect(page(asked: false) { $0.elsewhere = "servera.example.com" } == .choose)
    }

    /// The account is made and the app connected in one step: the picture must go on to its end, which
    /// lets the person in, and not give way to the form it began with.
    @Test func settingUpEndsInsideAndNotAtTheForm() {
        #expect(page(watched: true) { $0.settingUp = true } == .settingUp)
        for asked in [true, false] {
            #expect(page(asked: asked, watched: true) { ($0.made, $0.running, $0.connected, $0.needsOwner) = (true, true, true, false) } == .settingUp)
            #expect(page(asked: asked) { ($0.made, $0.running, $0.connected, $0.needsOwner) = (true, true, true, false) } == .choose)
        }
    }

    @Test func whatStoppedOrWaitsSaysSo() {
        #expect(page { $0.stopped = true } == .stopped)
        #expect(page { ($0.stopped, $0.dismissed) = (true, true) } == .account)
        #expect(page { $0.made = true } == .waiting)
        #expect(page { ($0.made, $0.running, $0.needsOwner) = (true, true, true) } == .account)
        #expect(page { ($0.made, $0.running, $0.needsOwner) = (true, true, false) } == .accountOnThisMac)
        #expect(page(asked: false) { ($0.made, $0.running, $0.needsOwner) = (true, true, false) } == .choose)
        #expect(page { $0.isRemoving = true } == .removing)
    }
}
