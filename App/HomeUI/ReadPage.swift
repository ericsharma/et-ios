import ETCore
import Observation
import SwiftUI

/// A session that can show as a page: the iPhone's WindowPage, the Mac's
/// SessionRef, a row of the list.
@MainActor protocol PageSession {
    /// "machine/session".
    var pageID: String { get }
}

extension AgentFeed.Row: PageSession {
    var pageID: String { id }
}

/// Which sessions this device shows as a page instead of a terminal
/// (docs/PLAN-focus.md §3.3), and the message being written under each.
@MainActor @Observable
final class Reader {
    /// Remembered (D3).
    private var choices: ReadChoices {
        didSet { UserDefaults.standard.set(choices.chosen, forKey: Self.choicesKey) }
    }
    private var fields: [String: MessageField] = [:]
    /// A message that did not get to its session, when its field is not on
    /// the screen: an alert has it (Board #343).
    var lost: LostMessage?
    @ObservationIgnored private var pages: [(key: LogbookKey, page: ReadPage)] = []
    private static let choicesKey = "read.choices"

    init() {
        choices = ReadChoices(UserDefaults.standard.dictionary(forKey: Self.choicesKey) as? [String: Bool] ?? [:])
    }

    func isOn(_ page: some PageSession) -> Bool { choices.reads(page.pageID) }

    func set(_ reading: Bool, _ page: some PageSession) { choices.choose(page.pageID, reads: reading) }

    /// The machine lists these sessions.
    func keep(_ names: [String], on machine: String) {
        var kept = choices
        kept.keep(names, on: machine)
        if kept != choices { choices = kept }
    }

    func renamed(_ name: String, to new: String, on machine: String) {
        choices.rename(machine + "/" + name, to: machine + "/" + new)
        fields[machine + "/" + new] = fields.removeValue(forKey: machine + "/" + name)
    }

    // MARK: - The message

    func field(of page: some PageSession) -> MessageField { fields[page.pageID] ?? MessageField() }

    func change<T>(_ page: some PageSession, _ change: (inout MessageField) -> T) -> T {
        var field = field(of: page)
        defer { fields[page.pageID] = field == MessageField() ? nil : field }
        return change(&field)
    }

    func draft(of page: some PageSession) -> String { field(of: page).text }

    func setDraft(_ text: String, of page: some PageSession) { change(page) { $0.text = text } }

    /// Dictated, pasted or kept text goes after what is there.
    func write(_ text: String, to page: some PageSession) {
        setDraft(MessageDraft.adding(text, to: draft(of: page)), of: page)
    }

    /// It did not get there, and its field is not on the screen: the page's
    /// has it from now on.
    func lose(_ message: MessageField.Unsent, of page: some PageSession, title: String) {
        change(page) { $0.keep(message) }
        lost = LostMessage(session: title, message: message)
    }

    /// Shows it as sent until the transcript has it.
    func answered(_ transcript: LogbookKey, _ text: String) {
        pages.first { $0.key == transcript }?.page.sent(text)
    }

    // MARK: - Pages

    /// Opened again while it is on the screen (a push).
    func newVisit(_ transcript: LogbookKey?) {
        pages.first { $0.key == transcript }?.page.newVisit()
    }

    func isCleared(_ transcript: LogbookKey?) -> Bool {
        pages.first { $0.key == transcript }?.page.cleared ?? false
    }

    /// The agent's last reply, exact, when its page follows the transcript
    /// and has all of it (Speaker).
    func lastReply(_ transcript: LogbookKey?) -> String? {
        guard let page = pages.first(where: { $0.key == transcript })?.page, page.transcript.complete,
              let reply = page.transcript.turns.last(where: { !$0.reply.isEmpty })?.reply else { return nil }
        return reply
    }

    /// The last pages stay, so a swipe back shows them at once.
    func page(_ key: LogbookKey, agent: String?, archive: @escaping @MainActor () -> IrohHost?,
              log: @escaping @MainActor (String) -> Void) -> ReadPage {
        if let i = pages.firstIndex(where: { $0.key == key }) {
            let found = pages.remove(at: i)
            pages.append(found)
            return found.page
        }
        let page = ReadPage(LogbookTranscript(key: key, agent: agent, tail: 512 * 1024, wantsPrompt: false, archive: archive, log: log))
        pages.append((key, page))
        if pages.count > 4 { pages.removeFirst().page.transcript.stop() }
        return page
    }
}

/// What a visit shows first, the page or the terminal (docs/PLAN-focus.md
/// D3).
@MainActor
enum PageVisit {
    /// The news it opened with can be old, the terminal's screen is not: look
    /// at that for the first 3 seconds. True: it is at a menu, which only the
    /// terminal has.
    static func meetsMenu(while reading: () -> Bool, hasScreen: () -> Bool, atMenu: () -> Bool) async -> Bool {
        var looks = 0, seen = 0
        while !Task.isCancelled, reading(), looks < 15 {
            if hasScreen() { looks += 1 }
            seen = atMenu() ? seen + 1 : 0
            if seen == 2 { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    /// A new agent has no transcript before its first prompt, and over a
    /// terminal nothing else asks for the news.
    static func awaitPage(while missing: () -> Bool, news: () async -> Void) async {
        var asked = 0
        while !Task.isCancelled, missing() {
            await news()
            asked += 1
            try? await Task.sleep(for: .seconds(asked < 20 ? 3 : 10))
        }
    }
}

/// One exchange, ready to draw.
struct ReadTurn: Identifiable, Equatable, Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case text([MarkdownBlock])
            case tools([Transcript.ToolCall])
        }
        let id: String
        var kind: Kind
    }

    let id: String
    /// nil: before the loaded part.
    var prompt: PromptText?
    var time: Date?
    var items: [Item]
    /// The last text, as the agent wrote it (Copy).
    var last: String?
    var ended: Bool
}

/// A transcript as turns of drawn blocks. Parsed off the main actor, each
/// text once.
@MainActor @Observable
final class ReadPage {
    let transcript: LogbookTranscript
    private(set) var turns: [ReadTurn] = []
    /// A message on its way: typed, and not in the transcript yet.
    private(set) var pending: String?
    /// The owner ended this conversation in this visit (`/clear`), and nothing
    /// came after that. The next message begins another one, with its own
    /// transcript.
    var cleared: Bool { clearedAt != nil && transcript.turns.last?.id == clearedAt && transcript.turns.last?.ended == true }
    private var clearedAt: String?
    var isNew: Bool { cleared || transcript.complete && transcript.turns.isEmpty }
    /// Changes when the view must go to the last answer: a page from before
    /// opens at once, and what came since then follows a moment later.
    private(set) var looks = 0
    @ObservationIgnored private var settled = false
    /// Turns drawn; `showEarlier` adds more.
    private var shown = 6
    @ObservationIgnored private var cache: [String: [MarkdownBlock]] = [:]
    @ObservationIgnored private var pendingAfter: String?

    init(_ transcript: LogbookTranscript) { self.transcript = transcript }

    /// Changes when `build` has something to do.
    var version: [Int] { Transcript.version(of: transcript.turns) + [shown, transcript.complete ? 1 : 0] }

    func newVisit() {
        clearedAt = nil
        settled = transcript.complete
        looks += 1
    }

    var hasEarlier: Bool { transcript.turns.count > turns.count || transcript.isPartial }

    func showEarlier() {
        if transcript.turns.count > shown { shown += 10 } else { transcript.loadEarlier(); shown += 10 }
    }

    func sent(_ text: String) {
        if let command = text.split(whereSeparator: \.isWhitespace).first, ["/clear", "/new", "/reset"].contains(command) {
            clearedAt = transcript.turns.last?.id
        }
        // A command is not in the transcript as a message.
        guard !text.hasPrefix("/") else { return }
        pending = text
        pendingAfter = transcript.turns.last?.id
    }

    func build() async {
        let source = Array(transcript.turns.suffix(shown)), known = cache, complete = transcript.complete
        let (made, parsed) = await Task.detached(priority: .userInitiated) {
            var parsed: [String: [MarkdownBlock]] = [:]
            let made = source.map { turn in
                var last: String?
                let items = turn.parts.enumerated().map { i, part -> ReadTurn.Item in
                    switch part {
                    case .text(let id, let text):
                        let blocks = known[id] ?? Markdown.blocks(text)
                        parsed[id] = blocks
                        last = text
                        return .init(id: id, kind: .text(blocks))
                    case .tools(let range):
                        return .init(id: "\(turn.id)-\(i)", kind: .tools(Array(turn.tools[range])))
                    }
                }
                return ReadTurn(id: turn.id, prompt: turn.id == Transcript.leadingTurnID ? nil : PromptText(turn.prompt),
                                time: turn.timestamp, items: items, last: last, ended: turn.ended)
            }
            return (made, parsed)
        }.value
        guard !Task.isCancelled else { return }
        cache = parsed
        if made != turns {
            turns = made
            if !settled { looks += 1 }
        }
        if complete { settled = true }
        if pending != nil {
            let at = transcript.turns.firstIndex { $0.id == pendingAfter }
            let newer = transcript.turns[(at.map { $0 + 1 } ?? 0)...]
            if newer.contains(where: { if case .owner = PromptText($0.prompt) { true } else { false } }) { pending = nil }
        }
    }
}
