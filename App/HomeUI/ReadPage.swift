import ETCore
import Foundation
import Observation

/// One exchange, ready to draw.
struct ReadTurn: Identifiable, Equatable, Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case text([MarkdownBlock])
            case tools([Transcript.ToolCall])
            /// The owner stopped the agent, the conversation was compacted,
            /// or lines were not recorded.
            case mark(Transcript.Mark)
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
/// text once; again when an agent wrote it anew under the same id.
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
    private typealias Drawn = (text: String, blocks: [MarkdownBlock])
    @ObservationIgnored private var cache: [String: Drawn] = [:]
    @ObservationIgnored private var pendingAfter: String?

    init(_ transcript: LogbookTranscript) { self.transcript = transcript }

    /// Changes when `build` has something to do.
    var version: [Int] { [transcript.revision, shown, transcript.complete ? 1 : 0] }

    /// The agent's last reply, exact, when the page has all of the
    /// transcript, on the branch asked for.
    var lastReply: String? {
        transcript.complete && transcript.onBranch ? transcript.turns.last { !$0.reply.isEmpty }?.reply : nil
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

    /// Draws the turns back to `turn`: Find goes to a match earlier than
    /// the page shows (plans/008).
    func reveal(_ turn: String) {
        guard let at = transcript.turns.firstIndex(where: { $0.id == turn }) else { return }
        shown = max(shown, transcript.turns.count - at)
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
            var parsed: [String: Drawn] = [:]
            let made = source.map { turn in
                var last: String?
                let items = turn.parts.enumerated().map { i, part -> ReadTurn.Item in
                    switch part {
                    case .text(let id, let text):
                        let blocks = if let drawn = known[id], drawn.text == text { drawn.blocks } else { Markdown.blocks(text) }
                        parsed[id] = (text, blocks)
                        last = text
                        return .init(id: id, kind: .text(blocks))
                    case .tools(let range):
                        return .init(id: "\(turn.id)-\(i)", kind: .tools(Array(turn.tools[range])))
                    case .mark(let id, let mark, _):
                        return .init(id: id, kind: .mark(mark))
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
