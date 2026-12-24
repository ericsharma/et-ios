import ETCore
import Observation
import SwiftUI

/// Which sessions this device shows as a page instead of a terminal
/// (docs/PLAN-focus.md §3.3), and the message being written under each.
@MainActor @Observable
final class Reader {
    /// Remembered. The iPhone opens an agent as a page (D3), the iPad its
    /// terminal, until D7 is decided.
    private var choices: ReadChoices {
        didSet { UserDefaults.standard.set(choices.chosen, forKey: Self.choicesKey) }
    }
    /// The terminal until the next visit: it waits at a menu there, or the
    /// owner was writing in it when the page came.
    var terminalVisit: WindowID?
    private(set) var openedAgain = 0
    private var drafts: [String: String] = [:]
    @ObservationIgnored private var pages: [(key: LogbookKey, page: ReadPage)] = []
    private static let choicesKey = "read.choices"

    init() {
        let saved = UserDefaults.standard.dictionary(forKey: Self.choicesKey) as? [String: Bool]
        // Before 2026-12-23: only the sessions shown as a page.
        let old = UserDefaults.standard.stringArray(forKey: "read.sessions") ?? []
        choices = ReadChoices(saved ?? Dictionary(old.map { ($0, true) }, uniquingKeysWith: { a, _ in a }),
                              first: UIDevice.current.userInterfaceIdiom == .phone)
    }

    private func id(_ page: WindowPage) -> String { page.mm.map { $0.machine + "/" + $0.name } ?? page.name }

    func isOn(_ page: WindowPage) -> Bool { choices.reads(id(page)) }

    func set(_ reading: Bool, _ page: WindowPage) {
        choices.choose(id(page), reads: reading)
        terminalVisit = nil
    }

    /// The machine lists these sessions.
    func keep(_ names: [String], on machine: String) {
        var kept = choices
        kept.keep(names, on: machine)
        if kept != choices { choices = kept }
    }

    func renamed(_ name: String, to new: String, on machine: String) {
        choices.rename(machine + "/" + name, to: machine + "/" + new)
        drafts[machine + "/" + new] = drafts.removeValue(forKey: machine + "/" + name)
    }

    // MARK: - The message

    func draft(of page: WindowPage) -> String { drafts[id(page)] ?? "" }

    func setDraft(_ text: String, of page: WindowPage) { drafts[id(page)] = text }

    /// Dictated or pasted text goes after what is there.
    func write(_ text: String, to page: WindowPage) {
        let old = draft(of: page)
        setDraft(old.isEmpty || old.last?.isWhitespace == true ? old + text : old + " " + text, of: page)
    }

    /// `transcript`: shows it as sent until the transcript has it.
    func sent(_ text: String, from page: WindowPage, transcript: LogbookKey?) {
        drafts[id(page)] = nil
        if let transcript { answered(transcript, text) }
    }

    func answered(_ transcript: LogbookKey, _ text: String) {
        pages.first { $0.key == transcript }?.page.sent(text)
    }

    /// Opened again while it is on the screen (a push).
    func openedAgain(_ page: WindowPage) {
        openedAgain += 1
        pages.first { $0.key == page.transcript }?.page.newVisit()
    }

    func isCleared(_ page: WindowPage) -> Bool {
        pages.first { $0.key == page.transcript }?.page.cleared ?? false
    }

    // MARK: - Pages

    /// The last pages stay, so a swipe back shows them at once.
    func page(_ key: LogbookKey, archive: @escaping @MainActor () -> IrohHost?, log: @escaping @MainActor (String) -> Void) -> ReadPage {
        if let i = pages.firstIndex(where: { $0.key == key }) {
            let found = pages.remove(at: i)
            pages.append(found)
            return found.page
        }
        let page = ReadPage(LogbookTranscript(key: key, tail: 512 * 1024, wantsPrompt: false, archive: archive, log: log))
        pages.append((key, page))
        if pages.count > 4 { pages.removeFirst().page.transcript.stop() }
        return page
    }
}

// MARK: - What a visit shows (docs/PLAN-focus.md D3)

extension SessionController {
    func isReading(_ page: WindowPage) -> Bool {
        reader.isOn(page) && reader.terminalVisit != page.id && page.transcript != nil
    }

    func setReading(_ on: Bool, _ page: WindowPage) {
        reader.set(on, page)
        if on { _ = page.terminal.view.resignFirstResponder() }
        log.add("\(page.name): \(on ? "read" : "terminal")")
    }

    /// The terminal has the session's own screen, not an older one.
    private func hasScreen(_ page: WindowPage) -> Bool {
        page.mm.map { $0.attachment != nil && !$0.awaitingOutput } ?? false
    }

    /// At a menu or a permission prompt, which only the terminal has.
    func waitsAtMenu(_ page: WindowPage) -> Bool {
        if hasScreen(page), page.terminal.showsMenu { return true }
        guard let row = self.row(for: page) else { return false }
        return row.group == .asks && row.ask == nil
    }

    /// The feed's word on the page's transcript. When the first one comes
    /// during a visit, the page takes the terminal's place, but not over a
    /// menu, and not while the owner writes in the terminal.
    func take(_ transcript: LogbookKey?, for page: WindowPage) {
        guard page.transcript != transcript else { return }
        let here = page.id == currentWindowID
        // Cleared on the page: it waits there for the new conversation.
        if here, transcript == nil, isReading(page), reader.isCleared(page) { return }
        if here, page.transcript == nil, waitsAtMenu(page) || page.terminal.view.isFirstResponder || selectMode != nil {
            reader.terminalVisit = page.id
        }
        withAnimation(here ? .snappy : nil) { page.transcript = transcript }
    }

    /// Changes when `followVisit` has to begin again.
    var visit: [AnyHashable] { [currentWindowID, reader.openedAgain, state == .connected, currentWindow?.transcript == nil] }

    /// Runs while a session is on the screen.
    func followVisit() async {
        guard state == .connected, let page = currentWindow else { return }
        guard page.transcript != nil else {
            // A new agent, or one after /clear: the page comes with its first
            // prompt. Over a terminal nothing else asks for the news.
            var asked = 0
            while !Task.isCancelled, agent(for: page)?.id == "claude" {
                await newsInSession()
                asked += 1
                try? await Task.sleep(for: .seconds(asked < 20 ? 3 : 10))
            }
            return
        }
        // The news it opened with can be old, the terminal's screen is not:
        // look at it for the first 3 seconds.
        var looks = 0, seen = 0
        while !Task.isCancelled, isReading(page), looks < 15 {
            if hasScreen(page) { looks += 1 }
            seen = waitsAtMenu(page) ? seen + 1 : 0
            if seen == 2 { return withAnimation(.snappy) { reader.terminalVisit = page.id } }
            try? await Task.sleep(for: .milliseconds(200))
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
    var version: [Int] {
        let last = transcript.turns.last
        return [transcript.turns.count, last?.parts.count ?? 0, last?.tools.filter { $0.output != nil }.count ?? 0,
                last?.ended == true ? 1 : 0, shown, transcript.turns.first?.parts.count ?? 0, transcript.complete ? 1 : 0]
    }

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
