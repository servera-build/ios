#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import Servera

/// The editor of queries and documents, laid out as a page lays it out.
@MainActor
struct CodeFieldTests {
    private func field(_ text: String, _ refusal: Refusal?) throws -> CodeView {
        let host = UIHostingController(rootView: CodeField(text: .constant(text), kind: .shell, label: "Query", refusal: refusal, heights: 72...400).frame(width: 320))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        func find(_ view: UIView) -> CodeView? { view as? CodeView ?? view.subviews.lazy.compactMap(find).first }
        let view = try #require(find(host.view))
        view.layoutIfNeeded()
        return view
    }

    private func note(_ view: CodeView) -> UITextView? { view.subviews.compactMap { $0 as? UITextView }.first }

    private func top(_ line: String, in view: CodeView) -> CGFloat {
        let at = view.layoutManager.glyphIndexForCharacter(at: (view.text as NSString).range(of: line).location)
        return view.layoutManager.lineFragmentRect(forGlyphAt: at, effectiveRange: nil).minY
    }

    @Test func opensWithoutAnythingWrong() throws { #expect(try note(field("select 1", nil)) == nil) }

    @Test func saysWhatIsWrongUnderItsLine() throws {
        let text = "select nothing,\n1 + 1\nfrom mark"
        let view = try field(text, Refusal(text: "Column \"nothing\" does not exist", at: (text as NSString).range(of: "nothing")))
        let note = try #require(note(view))
        #expect(note.text == "Column \"nothing\" does not exist")
        #expect(note.frame.minY > 0 && note.frame.maxY <= top("1 + 1", in: view))
        #expect(note.frame.height >= note.sizeThatFits(CGSize(width: note.frame.width, height: .greatestFiniteMagnitude)).height)
    }

    @Test func makesRoomUnderTheLastLine() throws {
        let text = "select 1,\n2,\n3,\n4,\n5,\nnothing"
        let plain = try field(text, nil), view = try field(text, Refusal(text: "Column \"nothing\" does not exist", more: "Perhaps you meant to reference the column \"orders.nothing_at_all\", or one of a table that is not in the list yet.", at: (text as NSString).range(of: "nothing")))
        let note = try #require(note(view))
        #expect(note.frame.minY > top("nothing", in: view) && note.frame.maxY <= view.bounds.height)
        #expect(view.bounds.height > plain.bounds.height)
        #expect(note.frame.height >= note.sizeThatFits(CGSize(width: note.frame.width, height: .greatestFiniteMagnitude)).height)
    }

    /// What is said without a place stands under the field, not in it.
    @Test func leavesOutWhatHasNoPlace() throws { #expect(try note(field("select 1", Refusal(text: "The database did not answer."))) == nil) }
}
#endif
