import Foundation

/// What a tap may do to a Board task, from its state (plans/005).
public enum BoardRules {
    /// States with an agent on the task: etd's `held`.
    static let held: Set<String> = ["starting", "doing"]
    static let closed: Set<String> = ["done", "dropped"]

    /// A swipe marks it done: not closed, not delivered (that is Accept),
    /// no agent on it, and not a child's answer that its parent waits for.
    public static func canSwipeDone(state: String, parentWaits: Bool) -> Bool {
        !closed.contains(state) && !held.contains(state) && state != "review" && !parentWaits
    }

    /// Accept and Revise: a delivery for the owner. A child's answer is its
    /// parent's to take.
    public static func canReview(state: String, parentWaits: Bool) -> Bool {
        state == "review" && !parentWaits
    }

    /// Autopilot starts only tasks for anyone (etd #257): a task for you or
    /// for an agent stays where it is, whatever its switch says.
    public static func autopilotMayStart(forWho: String) -> Bool {
        forWho == "anyone"
    }
}

/// An agent's question to the owner on the Board, with choices to tap
/// (Board #447): `etd task add "Which date format?" --for you --choice …`.
/// A tap is the owner's done with the choice as its note: etd sends it to the
/// agent as a Reply would, and of two devices the first one wins.
public enum BoardQuestion {
    /// What etd adds to the task's text for an app without choices: a blank
    /// line, this, then `- <choice>` for each.
    static let heading = "Choices:"

    /// Choices to tap: a task for you that is open, with choices. A dropped
    /// or done one takes no answer.
    public static func asks(forWho: String, state: String, choices: [String]?) -> Bool {
        forWho == "you" && !BoardRules.closed.contains(state) && state != "review" && !(choices ?? []).isEmpty
    }

    /// The agent marks the one it recommends with "(Recommended)".
    public static func recommended(_ choice: String) -> Bool {
        choice.range(of: "(recommended)", options: .caseInsensitive) != nil
    }

    /// The recommended ones first, the rest as the agent gave them.
    public static func ordered(_ choices: [String]) -> [String] {
        choices.filter(recommended) + choices.filter { !recommended($0) }
    }

    /// A button's words: without the mark, which the button's style shows.
    public static func label(_ choice: String) -> String {
        guard let mark = choice.range(of: "(recommended)", options: .caseInsensitive) else { return choice }
        let words = choice.replacingCharacters(in: mark, with: "").trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? choice : words
    }

    /// The task's text without the lines that etd added for an older app;
    /// any other text stays as it is.
    public static func text(_ body: String, choices: [String]) -> String {
        strip(body, ([heading] + choices.map { "- \($0)" }).joined(separator: "\n"), when: !choices.isEmpty)
    }

    /// Several questions (Board #455): the text without the lines that etd
    /// added for an older app, `Questions:` and each numbered with its choices.
    public static func text(_ body: String, questions: [(text: String, choices: [String])]) -> String {
        var lines = ["Questions:"]
        for (n, question) in questions.enumerated() {
            lines.append("\(n + 1). \(question.text)")
            lines += question.choices.map { "   - \($0)" }
        }
        return strip(body, lines.joined(separator: "\n"), when: !questions.isEmpty)
    }

    /// Questions to tap: a task for you that is open, with questions.
    public static func asks(forWho: String, state: String, questions: Int) -> Bool {
        asks(forWho: forWho, state: state, choices: questions > 0 ? [""] : [])
    }

    /// One answer to several questions (Board #455): each numbered, with the
    /// words of its choice. Nil until each question has one: no question is
    /// ever answered for the owner.
    public static func answer(_ questions: [String], picked: [String?]) -> String? {
        guard questions.count == picked.count, !questions.isEmpty else { return nil }
        var lines: [String] = []
        for (n, (question, choice)) in zip(questions, picked).enumerated() {
            guard let choice else { return nil }
            lines.append("\(n + 1). \(question) \(label(choice))")
        }
        return lines.joined(separator: "\n")
    }

    private static func strip(_ body: String, _ lines: String, when asked: Bool) -> String {
        guard asked, body.hasSuffix(lines) else { return body }
        let rest = body.dropLast(lines.count)
        guard rest.isEmpty || rest.hasSuffix("\n\n") else { return body }
        return String(rest).trimmingCharacters(in: .newlines)
    }
}

/// The Board's search field (plans/005): every word must be in one of the
/// task's texts, case and accents aside; "#12" is task 12 only.
public enum BoardSearch {
    public static func matches(_ query: String, id: UInt32, texts: [String?]) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return true }
        let fields = texts.compactMap { $0 }
        return words.allSatisfy { word in
            if word.hasPrefix("#"), let number = UInt32(word.dropFirst()) { return number == id }
            return fields.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}

/// Where Autopilot starts nothing on a machine (etd Board #460): at or above
/// these percents of its login's 5-hour and weekly windows. An etd up to
/// 0.0.52 sends none: it has 80 and 70 everywhere, and cannot change them.
public struct AutopilotLimits: Equatable, Sendable {
    public static let defaults = AutopilotLimits(fiveHour: 80, weekly: 70)
    /// What the page's steppers offer; etd takes 1 to 100.
    public static let range = 5...100
    public static let step = 5

    public var fiveHour: Int
    public var weekly: Int

    public init(fiveHour: Int, weekly: Int) {
        self.fiveHour = fiveHour
        self.weekly = weekly
    }

    /// A machine's, as etd sent them; nil from an etd without them.
    public init?(fiveHour: Int?, weekly: Int?) {
        guard let fiveHour, let weekly else { return nil }
        self.init(fiveHour: fiveHour, weekly: weekly)
    }

    /// How a window stands to its limit: Autopilot starts nothing at it.
    public enum Level: Equatable, Sendable {
        case under, near, at
    }

    /// Near: within 10 points of the limit.
    public static func level(used: Double, limit: Int) -> Level {
        used >= Double(limit) ? .at : used >= Double(limit - 10) ? .near : .under
    }
}

/// The model Autopilot's agents start with (etd Board #460), for `claude
/// --model`: an alias for the latest of a family, or a model's full name.
public enum AutopilotModel {
    /// What the page offers; "" is each machine's default.
    public static let presets = ["", "fable", "opus", "sonnet", "haiku"]

    /// "Each machine's default", "Opus", or a full name as it is.
    public static func label(_ model: String?) -> String {
        let model = (model ?? "").trimmingCharacters(in: .whitespaces)
        if model.isEmpty { return "Each machine's default" }
        return presets.contains(model) ? model.prefix(1).uppercased() + model.dropFirst() : model
    }
}

/// The projects that Allow projects… offers (Board #462): those the Board
/// knows that no standing approval names yet, in order. A second approval of
/// a project would count beside the first, so the approved ones are apart.
public enum AutopilotProjects {
    public static func offered(known: [String], approved: [String]) -> (free: [String], approved: [String]) {
        let named = Set(approved)
        let all = Array(Set(known).union(named)).filter { !$0.isEmpty && $0 != "*" }.sorted()
        return (all.filter { !named.contains($0) }, all.filter(named.contains))
    }
}

/// An Autopilot task's budget (etd's `Budget`), as two gauges: tool calls
/// and time, each of its limit. A limit of 0 is none (a child agent).
public struct BudgetMeter: Equatable, Sendable {
    public var calls: Int
    public var limitCalls: Int
    public var limitSecs: Int
    /// Seconds since `started`.
    public var elapsed: Int

    public init(calls: Int, limitCalls: Int, limitSecs: Int, started: UInt64, now: Date = Date()) {
        self.calls = calls
        self.limitCalls = limitCalls
        self.limitSecs = limitSecs
        elapsed = max(0, Int(now.timeIntervalSince1970) - Int(clamping: started))
    }

    public var unlimited: Bool { limitCalls == 0 && limitSecs == 0 }

    /// 0…1 (more when over), nil without a limit.
    public var callsFraction: Double? { limitCalls > 0 ? Double(calls) / Double(limitCalls) : nil }
    public var timeFraction: Double? { limitSecs > 0 ? Double(elapsed) / Double(limitSecs) : nil }

    /// "12 of 400 tool calls", or "12 tool calls" without a limit.
    public var callsText: String {
        let unit = calls == 1 ? "tool call" : "tool calls"
        return limitCalls > 0 ? "\(calls) of \(limitCalls) \(unit)" : "\(calls) \(unit)"
    }

    /// "1 h 5 min of 3 h", or "1 h 5 min" without a limit.
    public var timeText: String {
        limitSecs > 0 ? "\(Self.duration(elapsed)) of \(Self.duration(limitSecs))" : Self.duration(elapsed)
    }

    static func duration(_ secs: Int) -> String {
        let h = secs / 3600, m = secs % 3600 / 60
        switch (h, m) {
        case (0, 0): return "\(secs) s"
        case (0, _): return "\(m) min"
        case (_, 0): return "\(h) h"
        default: return "\(h) h \(m) min"
        }
    }
}
