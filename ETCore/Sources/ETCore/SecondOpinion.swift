import Foundation

/// Second opinion (Board #352): one reply of an agent, asked again of a
/// different agent, on any machine, in a fresh session. The owner picks the
/// turns to share and whether the first agent's answer goes with them, sees
/// and edits exactly the text, and the new session gets it in its input box,
/// unsent: nothing is sent by itself, and the first conversation is only
/// read. A link keeps the two answers together, also after both sessions end.
public enum SecondOpinion {
    /// The most of one prompt or reply that is shared.
    public static let longest = 6000
    /// A start with no transcript after this has no answer (cancelled, or
    /// never sent); its name may be another session's by then.
    public static let answerWithin: TimeInterval = 24 * 3600

    // MARK: - What is shared

    /// The text for the second agent, from the turns the owner picked (in
    /// the transcript's order) and the turn whose answer is in question.
    /// Turns before it are context; the question's answer, and turns after
    /// it, which can carry the answer, only with `includeAnswer`.
    public static func prompt(turns: [Transcript.Turn], question: String, includeAnswer: Bool, firstAgent: String,
                              project: String?) -> String {
        guard let at = turns.firstIndex(where: { $0.id == question }) else { return "" }
        let asked = turns[at]
        let place = project.map { " in the project \($0)" } ?? ""
        var text = """
        I would like a second opinion. Below is part of a conversation between me and another coding agent \
        (\(firstAgent))\(place). Look at the question yourself and give your own answer: say where you agree, \
        where you would do it differently, and why.
        """
        let before = turns[..<at].filter { !$0.prompt.isEmpty || !$0.reply.isEmpty }
        if !before.isEmpty {
            text += "\n\n## Before the question"
            for turn in before { text += exchange(turn, firstAgent: firstAgent) }
        }
        text += "\n\n## The question\n\n" + cut(asked.prompt)
        if includeAnswer {
            if !asked.reply.isEmpty { text += "\n\n## \(firstAgent)'s answer\n\n" + cut(asked.reply) }
            let after = turns[(at + 1)...].filter { !$0.prompt.isEmpty || !$0.reply.isEmpty }
            if !after.isEmpty {
                text += "\n\n## After the question"
                for turn in after { text += exchange(turn, firstAgent: firstAgent) }
            }
        } else {
            text += "\n\n\(firstAgent)'s answer is left out, so that yours is your own."
        }
        return text
    }

    private static func exchange(_ turn: Transcript.Turn, firstAgent: String) -> String {
        var text = ""
        if !turn.prompt.isEmpty { text += "\n\n### I asked\n\n" + cut(turn.prompt) }
        if !turn.reply.isEmpty { text += "\n\n### \(firstAgent) answered\n\n" + cut(turn.reply) }
        return text
    }

    /// At most `longest` characters, and how many more there were.
    static func cut(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > longest else { return text }
        return String(text.prefix(longest)) + "\n\n[… \(text.count - longest) more characters not shared]"
    }

    // MARK: - Who answers

    /// The agents to ask on a machine: those installed there, in that order,
    /// but the one that gave the first answer.
    public static func agents(installed: [String], first: String?) -> [String] {
        installed.filter { $0 != first }
    }

    /// Why a machine cannot take it now; nil: it can.
    public static func whyNot(answering: Bool, agents: [String], machine: String) -> String? {
        if !answering { return "\(machine) is asleep or does not answer: nothing starts there until it does." }
        if agents.isEmpty { return "\(machine) has no other agent installed." }
        return nil
    }

    /// The new agent can take the text: its screen has been still for a
    /// moment, a while after it started; or it has had long enough.
    public static func ready(sinceStart: TimeInterval, idle: TimeInterval) -> Bool {
        (sinceStart >= 3 && idle >= 1.5) || sinceStart >= 20
    }

    // MARK: - The two answers

    /// The first agent's answer, and the second agent's: its first reply.
    /// Nil: none yet.
    public static func answers(source: [Transcript.Turn], turn: String, target: [Transcript.Turn]) -> (first: String?, second: String?) {
        let first = source.first { $0.id == turn }.map(\.reply).flatMap { $0.isEmpty ? nil : $0 }
        let second = target.first { $0.id != Transcript.leadingTurnID && !$0.note }.map(\.reply).flatMap { $0.isEmpty ? nil : $0 }
        return (first, second)
    }

    /// One second opinion: the turn it is about, and the session that gives it.
    public struct Link: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        /// The first answer's transcript ("machine/sessionId") and turn.
        public var source: String
        public var turn: String
        public var firstAgent: String
        /// The second agent, and where it runs.
        public var agent: String
        public var machine: String
        public var session: String
        public var started: Date
        /// Its transcript ("machine/sessionId"), once the Logbook has it.
        public var target: String?
        /// The first agent's answer went with it.
        public var includedAnswer: Bool

        public init(id: String = UUID().uuidString, source: String, turn: String, firstAgent: String, agent: String, machine: String,
                    session: String, started: Date, target: String? = nil, includedAnswer: Bool) {
            (self.id, self.source, self.turn, self.firstAgent, self.agent, self.machine, self.session, self.started) =
                (id, source, turn, firstAgent, agent, machine, session, started)
            (self.target, self.includedAnswer) = (target, includedAnswer)
        }

        public enum State: Equatable, Sendable {
            /// Its session has no transcript yet: the text waits there.
            case waiting
            /// None within a day: cancelled, or never sent.
            case unanswered
            case answered(String)
        }

        public func state(now: Date = .now) -> State {
            if let target { return .answered(target) }
            return now.timeIntervalSince(started) < SecondOpinion.answerWithin ? .waiting : .unanswered
        }
    }

    /// A recorded session, as the Logbook lists it.
    public struct Recorded: Sendable {
        public var key: String
        public var machine: String
        public var mmSession: String
        public var first: Date

        public init(key: String, machine: String, mmSession: String, first: Date) {
            (self.key, self.machine, self.mmSession, self.first) = (key, machine, mmSession, first)
        }
    }

    /// Every link this device made.
    public struct Links: Codable, Equatable, Sendable {
        public private(set) var all: [Link] = []

        public init(_ all: [Link] = []) { self.all = all }

        public mutating func add(_ link: Link) { all.append(link) }

        /// Second opinions on this turn, the newest first.
        public func on(_ source: String, turn: String) -> [Link] {
            all.filter { $0.source == source && $0.turn == turn }.sorted { $0.started > $1.started }
        }

        /// The links whose second answer is this transcript.
        public func giving(_ target: String) -> [Link] { all.filter { $0.target == target } }

        /// Gives each link without a transcript the first one of its machine
        /// and session name that began after it started, within a day: an
        /// older session of that name is another, and so is a later one.
        /// True if any changed.
        @discardableResult
        public mutating func resolve(_ sessions: [Recorded]) -> Bool {
            var changed = false
            for index in all.indices where all[index].target == nil {
                let link = all[index]
                let found = sessions.filter {
                    $0.machine == link.machine && $0.mmSession == link.session
                        && $0.first >= link.started.addingTimeInterval(-10) && $0.first < link.started.addingTimeInterval(answerWithin)
                }.min { $0.first < $1.first }
                if let found {
                    all[index].target = found.key
                    changed = true
                }
            }
            return changed
        }
    }
}
