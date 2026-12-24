import Foundation

/// Base64 data for a script E.T. runs on a machine (Board #188). etd runs
/// the script as one `/bin/sh -c` argument, and Linux takes at most 128 KiB
/// for one (MAX_ARG_STRLEN): a long Copilot request to Grok (120,000
/// characters, more as JSON and base64) did not start. Data that fits goes
/// inline; longer data goes in pieces to a temporary file first, which the
/// script reads and deletes.
public struct ScriptPayload: Sendable {
    /// Linux's limit for one argument.
    public static let argumentLimit = 128 * 1024
    /// Base64 in one script: the rest of the script has room under the limit.
    public static let pieceLimit = 96 * 1024

    /// Scripts to run first, in order: they write the data to the file.
    public let writes: [String]
    /// For the start of the script: the file goes when the script ends.
    public let setup: String
    /// Shell that prints the data, decoded.
    public let feed: String
    /// Deletes the file after a write that failed; nil for inline data.
    public let discard: String?

    /// `id`: part of the file's name, so nobody can guess it.
    public init(base64: String, id: String = UUID().uuidString, limit: Int = pieceLimit) {
        guard base64.utf8.count > limit else {
            writes = []
            setup = ""
            feed = "printf %s \(Shell.quote(base64)) | base64 -d"
            discard = nil
            return
        }
        // Base64 is ASCII: a character is a byte.
        var pieces: [Substring] = []
        var rest = base64[...]
        while !rest.isEmpty {
            pieces.append(rest.prefix(limit))
            rest = rest.dropFirst(limit)
        }
        let file = "\"${TMPDIR:-/tmp}/et-payload-\(id)\""
        // Only the owner reads it (a transcript); the first write makes a
        // new file and never follows one that is there. It also deletes old
        // files of scripts that were stopped before their end.
        let first = "find \"${TMPDIR:-/tmp}\" -maxdepth 1 -name 'et-payload-*' -mmin +60 -exec rm -f {} + 2>/dev/null; " +
            "umask 077; set -C; "
        writes = pieces.enumerated().map { i, piece in
            (i == 0 ? first : "") + "printf %s \(Shell.quote(String(piece))) >\(i == 0 ? "" : ">") \(file)"
        }
        setup = "pf=\(file); trap 'rm -f \"$pf\"' EXIT; "
        feed = "base64 -d < \"$pf\""
        discard = "rm -f \(file)"
    }
}
