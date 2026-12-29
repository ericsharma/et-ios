/// Taking dictated text back off a terminal's input line, for the Edit
/// button: one backspace (DEL) per character it typed (Board #315).
public enum DictationErase {
    /// The DEL bytes that erase `text`, or nil when no count is right in
    /// every program. A backspace deletes one grapheme in some programs, one
    /// code point in shells' line editors, one UTF-16 unit in some written
    /// in JavaScript; the count holds only where all three agree. Where they
    /// don't (an emoji, a flag, an accent typed as its own mark) a wrong
    /// count leaves part of the text, or erases what was typed before it. A
    /// line break or other control character did more than add text, and a
    /// mark or zero-width character joins or hides in what is around it.
    public static func backspaces(for text: String) -> [UInt8]? {
        guard !text.isEmpty, text.allSatisfy(isOneKey) else { return nil }
        return Array(repeating: 0x7F, count: text.count)
    }

    private static func isOneKey(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first,
              scalar.value <= 0xFFFF else { return false }
        switch scalar.properties.generalCategory {
        case .control, .format, .nonspacingMark, .spacingMark, .enclosingMark, .lineSeparator, .paragraphSeparator:
            return false
        default:
            return true
        }
    }
}
