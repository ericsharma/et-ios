import Foundation

/// A Board task made from the Logbook's friction (plans/009 step 5): a
/// finding of the meta run, or a turn with friction marks. Its body says
/// what happened, quotes the evidence and links each transcript (plans/003).
public enum FrictionTask {
    public struct Evidence: Equatable, Sendable {
        public var machine: String
        /// The manymux session, when the Logbook knows it: the link opens it.
        public var session: String?
        public var excerpt: String

        public init(machine: String, session: String?, excerpt: String) {
            self.machine = machine
            self.session = session
            self.excerpt = excerpt
        }
    }

    /// At most this many evidence lines.
    public static let evidenceLimit = 5

    /// "From the Logbook: …", then the evidence, one line each, with a link
    /// to its session's transcript where there is one.
    public static func body(summary: String, evidence: [Evidence]) -> String {
        var lines = ["From the Logbook: " + oneLine(summary, max: 300)]
        let shown = evidence.prefix(evidenceLimit)
        if !shown.isEmpty {
            lines.append("")
            lines.append("Evidence:")
            for item in shown {
                let place = item.session.map { item.machine + "/" + $0 } ?? item.machine
                var line = "- \(place): “\(oneLine(item.excerpt, max: 200))”"
                if let session = item.session, AppRoute.isSessionName(session), AppRoute.isName(item.machine) {
                    line += " ([transcript](\(AppRoute.logbook(machine: item.machine, session: session).url.absoluteString)))"
                }
                lines.append(line)
            }
            if evidence.count > shown.count { lines.append("- and \(evidence.count - shown.count) more") }
        }
        return lines.joined(separator: "\n")
    }

    /// The Board's project for a repository (a path or a name): its folder
    /// name, without ".git"; nil without one.
    public static func project(repo: String?) -> String? {
        guard var name = repo.map({ ($0 as NSString).lastPathComponent }), !name.isEmpty else { return nil }
        if name.hasSuffix(".git") { name.removeLast(4) }
        return name.isEmpty ? nil : name
    }

    /// One line of at most `max` characters, with "…" when cut.
    public static func oneLine(_ text: String, max: Int) -> String {
        let flat = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        return flat.count > max ? String(flat.prefix(max - 1)) + "…" : flat
    }
}
