import Foundation

/// The end of a log file, cut at a line (plans/007): the iPhone's debug
/// log keeps a few MB on disk, so a run that iOS ended can still be shared.
public enum LogTail {
    /// At most `max` bytes from the end of `data`, starting at a line.
    public static func keep(_ data: Data, max: Int) -> Data {
        guard data.count > max else { return data }
        let tail = data.suffix(max)
        // Already at a line's start.
        if data[tail.startIndex - 1] == UInt8(ascii: "\n") { return Data(tail) }
        guard let newline = tail.firstIndex(of: UInt8(ascii: "\n")) else { return Data() }
        return Data(tail[tail.index(after: newline)...])
    }

    /// The last `count` lines of a log's text, without an empty last one.
    public static func lines(_ data: Data, count: Int) -> [String] {
        let all = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        let trimmed = all.last == "" ? all.dropLast() : all[...]
        return trimmed.suffix(count).map(String.init)
    }
}
