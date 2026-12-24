/// A paste marked as one (bracketed paste, xterm mode 2004): the program
/// gets ESC[200~, the text, ESC[201~, and takes the text as pasted, not
/// typed. A marker inside the text would end the paste early, and what
/// follows it, such as a command and a newline, would run (Board #170).
public enum BracketedPaste {
    public static let start = Array("\u{1b}[200~".utf8)
    public static let end = Array("\u{1b}[201~".utf8)

    /// The bytes to send: `text` without markers, between the markers.
    public static func wrap(_ text: String) -> [UInt8] {
        start + clean(Array(text.utf8)) + end
    }

    /// `text` without markers.
    public static func clean(_ text: String) -> String {
        String(decoding: clean(Array(text.utf8)), as: UTF8.self)
    }

    /// Removes every marker, also one that only forms when another is
    /// removed (ESC[20 ESC[201~ 1~). Byte by byte, not by Character: a
    /// combining mark after the `~` joins it into one Character, and the
    /// program still reads the marker. The markers are ASCII, so removing
    /// them keeps the rest valid UTF-8.
    private static func clean(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        for byte in bytes {
            out.append(byte)
            // `out` holds no marker before this byte, so a new one ends here.
            if byte == UInt8(ascii: "~"), out.count >= start.count,
               out.suffix(start.count).elementsEqual(start) || out.suffix(end.count).elementsEqual(end) {
                out.removeLast(start.count)
            }
        }
        return out
    }
}
