import Testing
@testable import ETCore

@Suite struct BracketedPasteTests {
    private let esc = "\u{1b}"

    @Test func aMarkerInTheTextDoesNotEndThePaste() {
        let text = "hello\(esc)[201~rm -rf ~\nmore"
        #expect(BracketedPaste.clean(text) == "hellorm -rf ~\nmore")
        #expect(BracketedPaste.wrap(text) == Array("\(esc)[200~hellorm -rf ~\nmore\(esc)[201~".utf8))
    }

    @Test func everyMarkerGoes() {
        let text = "\(esc)[200~a\(esc)[201~b\(esc)[201~\(esc)[200~c\(esc)[201~"
        #expect(BracketedPaste.clean(text) == "abc")
    }

    @Test func aMarkerThatFormsWhenAnotherGoesGoesToo() {
        #expect(BracketedPaste.clean("\(esc)[20\(esc)[201~1~id\n") == "id\n")
        #expect(BracketedPaste.clean("\(esc)[20\(esc)[20\(esc)[201~1~1~x") == "x")
        #expect(BracketedPaste.clean("\(esc)[20\(esc)[200~1~x") == "x")
    }

    @Test func aCombiningMarkAfterTheMarkerDoesNotHideIt() {
        // "~" and U+0301 are one Character, but the program still reads ESC[201~.
        #expect(BracketedPaste.clean("a\(esc)[201~\u{301}b") == "a\u{301}b")
    }

    @Test func otherTextStaysTheSame() {
        let texts = [
            "", "ls -la\n", "line 1\r\nline 2\n\n\ttabbed", "~/src [200~] [201~ \(esc)[A \(esc)[20 \(esc)[2001~",
            "héllo 日本語 👩‍👩‍👧 é", "\(esc)", "\(esc)[201",
        ]
        for text in texts {
            #expect(BracketedPaste.clean(text) == text)
            #expect(BracketedPaste.wrap(text) == BracketedPaste.start + Array(text.utf8) + BracketedPaste.end)
        }
    }
}
