import ETCore
import Observation
import SwiftUI

/// Which sessions this device shows as a page instead of a terminal
/// (docs/PLAN-focus.md §3.3), and the message being written under each.
@MainActor @Observable
final class Reader {
    /// "machine/session". Remembered; the terminal for all others (D3).
    private var on: Set<String>
    /// It waits at a menu: the terminal, until the next visit.
    var terminalVisit: WindowID?
    private var drafts: [String: String] = [:]
    @ObservationIgnored private var pages: [(key: LogbookKey, page: ReadPage)] = []
    private static let onKey = "read.sessions"

    init() {
        on = Set(UserDefaults.standard.stringArray(forKey: Self.onKey) ?? [])
    }

    private func id(_ page: WindowPage) -> String { page.mm.map { $0.machine + "/" + $0.name } ?? page.name }

    func isOn(_ page: WindowPage) -> Bool { on.contains(id(page)) }

    func set(_ reading: Bool, _ page: WindowPage) {
        if reading { on.insert(id(page)) } else { on.remove(id(page)) }
        terminalVisit = nil
        UserDefaults.standard.set(on.sorted(), forKey: Self.onKey)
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
    /// Turns drawn; `showEarlier` adds more.
    private var shown = 6
    @ObservationIgnored private var cache: [String: [MarkdownBlock]] = [:]
    @ObservationIgnored private var pendingAfter: String?

    init(_ transcript: LogbookTranscript) { self.transcript = transcript }

    /// Changes when `build` has something to do.
    var version: [Int] {
        let last = transcript.turns.last
        return [transcript.turns.count, last?.parts.count ?? 0, last?.tools.filter { $0.output != nil }.count ?? 0,
                last?.ended == true ? 1 : 0, shown, transcript.turns.first?.parts.count ?? 0]
    }

    var hasEarlier: Bool { transcript.turns.count > turns.count || transcript.isPartial }

    func showEarlier() {
        if transcript.turns.count > shown { shown += 10 } else { transcript.loadEarlier(); shown += 10 }
    }

    func sent(_ text: String) {
        // A command is not in the transcript as a message.
        guard !text.hasPrefix("/") else { return }
        pending = text
        pendingAfter = transcript.turns.last?.id
    }

    func build() async {
        let source = Array(transcript.turns.suffix(shown)), known = cache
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
        if made != turns { turns = made }
        if pending != nil {
            let at = transcript.turns.firstIndex { $0.id == pendingAfter }
            let newer = transcript.turns[(at.map { $0 + 1 } ?? 0)...]
            if newer.contains(where: { if case .owner = PromptText($0.prompt) { true } else { false } }) { pending = nil }
        }
    }
}
