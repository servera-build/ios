import Testing
@testable import Servera

struct EchoTests {
    /// Letters typed while the page was still answering an earlier one were lost: its older text went back into the field.
    @Test func whatTheFieldSaidDoesNotComeBack() {
        var echo = Echo()
        for text in ["a", "ab", "abc"] { echo.say(text) }
        let answers = ["a", "ab"].map { echo.isNews($0, to: "abc") }
        #expect(answers == [false, false])
        // Agreed: from here on the same words are the page's own.
        let agreed = echo.isNews("abc", to: "abc"), back = echo.isNews("ab", to: "abc")
        #expect(!agreed && back)
    }

    @Test func whatThePageMakesOfItGoesIn() {
        var echo = Echo()
        echo.say("a b")
        let made = echo.isNews("a-b", to: "a b"), emptied = echo.isNews("", to: "a-b")
        #expect(made && emptied)
    }
}
