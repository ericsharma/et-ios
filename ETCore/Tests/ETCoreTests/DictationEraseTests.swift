import Testing
@testable import ETCore

@Suite struct DictationEraseTests {
    @Test func oneBackspacePerCharacter() {
        #expect(DictationErase.backspaces(for: "fix the build") == Array(repeating: 0x7F, count: 13))
        // Precomposed letters and CJK are one code point each.
        #expect(DictationErase.backspaces(for: "café") == Array(repeating: 0x7F, count: 4))
        #expect(DictationErase.backspaces(for: "日本語です") == Array(repeating: 0x7F, count: 5))
    }

    @Test func nothingToErase() {
        #expect(DictationErase.backspaces(for: "") == nil)
    }

    @Test func graphemesOfSeveralCodePointsHaveNoCount() {
        #expect(DictationErase.backspaces(for: "cafe\u{301}") == nil)
        #expect(DictationErase.backspaces(for: "ok 👍🏽") == nil)
        #expect(DictationErase.backspaces(for: "🇫🇷") == nil)
        #expect(DictationErase.backspaces(for: "👨‍👩‍👧") == nil)
        #expect(DictationErase.backspaces(for: "क्षि") == nil)
    }

    @Test func aCodePointOfTwoUTF16UnitsHasNoCount() {
        #expect(DictationErase.backspaces(for: "ok 👍") == nil)
    }

    @Test func lineBreaksAndControlsHaveNoCount() {
        #expect(DictationErase.backspaces(for: "one\ntwo") == nil)
        #expect(DictationErase.backspaces(for: "one\r\ntwo") == nil)
        #expect(DictationErase.backspaces(for: "a\tb") == nil)
        #expect(DictationErase.backspaces(for: "a\u{2028}b") == nil)
    }

    @Test func marksAndZeroWidthCharactersHaveNoCount() {
        // A mark first joins the character before the dictation.
        #expect(DictationErase.backspaces(for: "\u{301}ok") == nil)
        #expect(DictationErase.backspaces(for: "a\u{200B}b") == nil)
        #expect(DictationErase.backspaces(for: "\u{200F}שלום") == nil)
    }
}
