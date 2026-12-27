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
    /// and has all of it (Speaker), on `branch` (where Pi is now; nil: the
    /// last line's). A page of another branch has none: no sibling's words.
    func lastReply(_ transcript: LogbookKey?, branch: String?) -> String? {
        guard let page = pages.first(where: { $0.key == transcript })?.page else { return nil }
        if branch != nil, page.transcript.branch != branch { return nil }
        return page.lastReply
    }

    /// The last pages stay, so a swipe back shows them at once.
    func page(_ key: LogbookKey, agent: String?, archive: @escaping @MainActor () -> IrohHost?,
              log: @escaping @MainActor (String) -> Void) -> ReadPage {
        if let i = pages.firstIndex(where: { $0.key == key }) {
            let found = pages.remove(at: i)
            pages.append(found)
            return found.page
        }
        let page = ReadPage(LogbookTranscript(key: key, agent: agent, tail: 512 * 1024, wantsPrompt: false, readers: EtLinkTurns.reader,
                                                   archive: archive, log: log))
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
