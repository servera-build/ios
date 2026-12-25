import XCTest

/// The demo's extension, page by page. The demo refuses every press as a server would, so what a press comes to
/// is seen where it was pressed.
final class ExtensionUITests: Walk {
    private let refusal = "nothing in it changes"
    private let error = "Cannot read properties of undefined"
    private var back: XCUIElement { app.buttons["Back"].firstMatch }

    private func says(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(any(words).waitForExistence(timeout: 10), "nothing says \(words)", file: file, line: line)
    }

    /// The first with these words: a dialog's button may be called as the one that opened it.
    private func pressWords(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no button \(label)", file: file, line: line)
        button.tap()
    }

    func testPages() {
        open("/settings/extensions")
        press("extension-Errors")
        says("1 new error")
        press("standing")
        says("We read the code of this version")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        waitUntilGone(any("We read the code of this version"), "what the seal means stays open")
        keep("extension")

        var seen = words()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", error)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(button("Resolve").waitForExistence(timeout: 10), "the error did not open")
        assertOwn("extension error", since: seen)
        back.tap()
        says("since the last deploy")

        // The rest of a long list, and a page from there.
        seen = words()
        let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Show ' AND label ENDSWITH ' More'")).firstMatch
        for _ in 0..<6 where !(more.exists && more.isHittable) { app.swipeUp() }
        more.tap()
        waitUntilGone(more, "the rest of the list does not show")
        assertOwn("extension list", since: seen)
        for _ in 0..<2 { back.tap(); if button("extension-Errors").waitForExistence(timeout: 3) { return } }
        XCTFail("the way back does not lead to the list")
    }

    func testPresses() {
        open("/settings/extensions/01a28400-1e55-7a10-8c3e-9b1f2f6f0f3f/error.e1")
        pressWords("Resolve")
        says(refusal)
        keep("extension refused")

        // A question with fields: nothing is sent before they have what they want.
        pressWords("Assign…")
        let who = app.buttons.matching(NSPredicate(format: "label == 'To'")).firstMatch
        XCTAssertTrue(who.waitForExistence(timeout: 10), "the form did not open")
        XCTAssertFalse(any(refusal).exists, "the form shows what another button came to")
        pressWords("Assign")
        says("Required")
        XCTAssertFalse(any(refusal).exists, "it was sent without an answer")
        who.tap()
        pressWords("Sam Rivera")
        // Every field says what it is.
        XCTAssertTrue(app.textViews["Note"].exists || app.textFields["Note"].exists, "the note has no name")
        pressWords("Assign")
        says(refusal)
        keep("extension form")
        pressWords("Cancel")
        waitUntilGone(who, "the form stays open")
        XCTAssertFalse(any(refusal).exists, "what the form said is said again on the page")

        // One that asks first.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More for'")).firstMatch.tap()
        pressWords("Ignore…")
        says("It is not shown again")
        keep("extension question")
        pressWords("Ignore")
        says(refusal)
        pressWords("Cancel")

        // Opened by its address, it goes back to the page it lies under.
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        says("since the last deploy")
    }
}
