import XCTest

/// What the tests do with the app: open it somewhere, press things by their identifier, and tell one
/// page from another by what it says.
@MainActor
class Walk: XCTestCase {
    private(set) var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    /// The demo, from its first page or at an address of the dashboard; names work there.
    func open(_ address: String? = nil, _ more: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES"] + (address.map { ["-at", $0] } ?? []) + more
        app.launch()
        XCTAssertTrue(app.buttons["state"].waitForExistence(timeout: 30), "the bar did not show")
    }

    func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }

    /// Whatever says this.
    func any(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    func press(_ id: String, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let button = button(id)
        XCTAssertTrue(button.waitForExistence(timeout: 15), "\(id) is not there. \(message)", file: file, line: line)
        button.tap()
    }

    /// Presses the row of a list with these words, scrolling to it.
    func pressRow(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, label + ",")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no row \(label)", file: file, line: line)
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        row.tap()
    }

    func waitUntilGone(_ element: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: 10), message, file: file, line: line)
    }

    /// The words in view, without the frame's own.
    func words() -> Set<String> {
        guard let tree = try? app.snapshot() else { return [] }
        var words = Set<String>()
        func read(_ node: any XCUIElementSnapshot) {
            let id = node.identifier
            guard !id.hasPrefix("place-"), !id.hasPrefix("bar-"), !["state", "account", "back"].contains(id) else { return }
            if !node.label.isEmpty { words.insert(node.label) }
            if let value = node.value as? String, !value.isEmpty { words.insert(value) }
            for child in node.children { read(child) }
        }
        read(tree)
        return words
    }

    /// The page in view says something the one before did not, and nothing that means it failed.
    func assertOwn(_ page: String, since before: Set<String>, file: StaticString = #filePath, line: UInt = #line) {
        var own = Set<String>()
        for _ in 0..<20 {
            own = words().subtracting(before)
            if !own.isEmpty { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertFalse(own.isEmpty, "\(page) shows nothing of its own", file: file, line: line)
        for bad in ["could not be reached", "too far apart in version", "The server answered", "Servera did not answer", "ot in the demo"] {
            XCTAssertFalse(own.contains { $0.contains(bad) }, "\(page) failed: \(own.first { $0.contains(bad) } ?? "")", file: file, line: line)
        }
        keep(page)
    }

    /// A picture of the page, in the folder SHOTS names.
    func keep(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"], !folder.isEmpty else { return }
        let file = name.lowercased().replacing("/", with: "-").replacing(" ", with: "-")
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(file).png"))
    }
}
