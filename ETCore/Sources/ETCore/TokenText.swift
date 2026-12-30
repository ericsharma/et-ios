import Foundation

/// What the Usage page and a task's page say of tokens (Board #451): counts
/// in short words, the windows to pick, and what the sum leaves out. Tokens
/// only: a subscription has no price for a token.
public enum TokenText {
    /// The windows of the Usage page.
    public enum Window: String, CaseIterable, Hashable, Sendable {
        case day, week, month, quarter

        public var label: String {
            switch self {
            case .day: "24 h"
            case .week: "7 days"
            case .month: "30 days"
            case .quarter: "90 days"
            }
        }

        var seconds: UInt64 {
            switch self {
            case .day: 86400
            case .week: 7 * 86400
            case .month: 30 * 86400
            case .quarter: 90 * 86400
            }
        }

        /// Unix seconds: the start of it, from `now`.
        public func since(now: UInt64) -> UInt64 {
            now > seconds ? now - seconds : 0
        }
    }

    /// "980", "52k", "4.1M", "1.2B".
    public static func count(_ n: UInt64) -> String {
        func short(_ value: Double, _ unit: String) -> String {
            let text = value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
            return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + unit
        }
        switch n {
        case ..<1000: return "\(n)"
        case ..<999_500: return short(Double(n) / 1000, "k")
        case ..<999_500_000: return short(Double(n) / 1_000_000, "M")
        default: return short(Double(n) / 1_000_000_000, "B")
        }
    }

    /// "4.1M in, 3.9M of it cached · 52k out".
    public static func line(input: UInt64, cached: UInt64, output: UInt64) -> String {
        let cache = cached > 0 ? ", \(count(cached)) of it cached" : ""
        return "\(count(input)) in\(cache) · \(count(output)) out"
    }

    /// A task's page: "This task: 4.1M in, 3.9M of it cached · 52k out".
    public static func task(input: UInt64, cached: UInt64, output: UInt64) -> String {
        "This task: " + line(input: input, cached: cached, output: output)
    }

    /// The share of the largest that a row's bar has, 0 to 1.
    public static func share(_ tokens: UInt64, of largest: UInt64) -> Double {
        largest == 0 ? 0 : min(1, Double(tokens) / Double(largest))
    }

    /// What the sum leaves out: the agents that write no tokens (name,
    /// transcripts), Do not record, what the archive pruned, and subagents'
    /// files of their own.
    public static func notes(unreported: [(String, UInt64)], keepDays: UInt32) -> [String] {
        var notes = unreported.map { name, n in "\(agentName(name)): not reported (\(n) session\(n == 1 ? "" : "s")): it writes no tokens." }
        notes.append("Without sessions on Do not record, and without subagents' own files: the archive does not have them.")
        if keepDays > 0 {
            notes.append("The archive keeps \(keepDays) days: an older session is not in the sum.")
        }
        return notes
    }

    /// The agent's name as the app shows it.
    public static func agentName(_ id: String) -> String {
        switch id {
        case "claude": "Claude Code"
        case "codex": "Codex"
        case "gemini": "Gemini CLI"
        case "grok": "Grok Build"
        case "antigravity": "Antigravity CLI"
        case "pi": "Pi"
        default: id
        }
    }

    /// An archive whose etd does not know `LogUsage`.
    public static func error(_ text: String) -> String {
        text.contains("does not know") || text.contains("unknown variant")
            ? "Tokens need etd 0.0.53 or newer on the Logbook's archive" : text
    }
}
