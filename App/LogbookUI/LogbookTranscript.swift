import ETCore
import Foundation
import Observation

/// Where a transcript's lines come from: the archive, or a test.
protocol TranscriptSource: Sendable {
    func follow(_ key: LogbookKey, from: UInt64) async throws -> any TranscriptFeed
}

/// The lines from there on, as `LogbookFeed` has them.
protocol TranscriptFeed: Sendable {
    func next() async throws -> (offset: UInt64, lines: [String], live: Bool)
    func close()
}

/// A reader for a transcript of an agent (a profile's id): etd's own in the
/// app (EtLinkTurns.swift), a stand-in in the tests. nil: this version cannot
/// read that agent's lines.
typealias TurnReaders = @MainActor (LogbookKey, String) -> (any TurnReader)?

/// One transcript, followed live: lines from the archive, read into turns by
/// etd's reader (docs/TRANSCRIPTS.md in Vendor/etd), so a turn has the id and
/// text that etd's signals and "Send to session" name. A Pi session shows one
/// branch of its file: the one Pi is at (`select`).
@MainActor @Observable
final class LogbookTranscript {
    let key: LogbookKey
    /// Whose lines: an agent profile's id; nil: as they look.
    let agent: String?
    private(set) var turns: [Transcript.Turn] = [] {
        didSet { if turns != oldValue { revision += 1 } }
    }
    /// Changes when anything in `turns` does: also a text that the agent
    /// wrote anew under the same id, and a tool that ended.
    private(set) var revision = 0
    /// A /compact summary's uuid → the turn it is in. An etd before 0.0.51
    /// names the summary as its signals' turn.
    private(set) var aliases: [String: String] = [:]
    private(set) var loading = true
    private(set) var error: String?
    /// The loaded part starts here; earlier turns load on request, 3 MB at a
    /// time. 0: there is nothing before it.
    private(set) var startOffset: UInt64 = 0
    /// "Load earlier" is running; the shown turns stay until it is done.
    private(set) var loadingEarlier = false
    /// `turns` has all that is stored, and follows what comes.
    private(set) var complete = false
    /// The entry whose branch `turns` show (Pi); nil: the last line's.
    private(set) var branch: String?

    /// Bytes a view loads first, and per "Load earlier" (sessions reach 75 MB+).
    static let tail: UInt64 = 3 * 1024 * 1024

    @ObservationIgnored private let archive: @MainActor () -> (any TranscriptSource)?
    @ObservationIgnored private let readers: TurnReaders
    @ObservationIgnored private let log: @MainActor (String) -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var feed: (any TranscriptFeed)?
    /// This follow's reader, and its turns: shown once it has read the
    /// stored part, or at once when nothing is kept.
    @ObservationIgnored private var reader: (any TurnReader)?
    @ObservationIgnored private var read: [Transcript.Turn] = []
    /// The reader that reads a chunk off the main actor now: one call at a
    /// time to it, in order.
    @ObservationIgnored private var reading: ObjectIdentifier?
    /// The stored part is all read (a chunk said `live`).
    @ObservationIgnored private var caughtUp = false
    /// The byte after the last line read, and whether a line came.
    @ObservationIgnored private var next: UInt64 = 0
    @ObservationIgnored private var hasLines = false
    /// Bytes loaded first, and per "Load earlier".
    @ObservationIgnored private let tail: UInt64
    /// How far back the lines were asked for, and where they start then.
    @ObservationIgnored private var reach = TranscriptReach(tail: 0)
    /// Load earlier until the first turn has its prompt.
    @ObservationIgnored private let wantsPrompt: Bool
    /// The branch to show (`select`); nil: the last line's.
    @ObservationIgnored private var wanted: String?
    /// The branch the reader was told; it follows Pi's new lines from there.
    @ObservationIgnored private var selected: String?
    /// Claude's /compact summaries: their uuid → their compaction's.
    @ObservationIgnored private var summaries: [String: String] = [:]
    @ObservationIgnored private var compaction: String?

    /// `tail`: smaller for a page that opens on a phone away from home.
    init(key: LogbookKey, agent: String?, tail: UInt64 = LogbookTranscript.tail, wantsPrompt: Bool = true,
         readers: @escaping TurnReaders,
         archive: @escaping @MainActor () -> (any TranscriptSource)?, log: @escaping @MainActor (String) -> Void) {
        self.key = key
        self.agent = agent
        self.tail = tail
        self.wantsPrompt = wantsPrompt
        self.readers = readers
        self.archive = archive
        self.log = log
    }

    var isPartial: Bool { startOffset > 0 }

    /// `turns` are of the branch asked for, also when that changed: what
    /// Copilot and Speaker may read. Never a sibling's.
    var onBranch: Bool { wanted == nil || branch == wanted }

    /// Follows from the last `tail` bytes of a `size`-byte transcript.
    func start(size: UInt64) {
        reach = TranscriptReach(tail: tail)
        follow(from: reach.first(size: size), keep: false)
    }

    /// Goes on after `stop` or a lost connection, from the last line read.
    func resume(size: UInt64) {
        guard task == nil, !isReading else { return }
        guard hasLines, reader != nil, !loadingEarlier else { return start(size: size) }
        follow(from: next, keep: true, more: true)
    }

    /// 3 MB more before the loaded part, or more when a longer line is there.
    func loadEarlier() {
        guard !loadingEarlier, startOffset > 0, let earlier = reach.earlier() else { return }
        follow(from: earlier, keep: true)
    }

    /// Shows the branch that ends at the entry `leaf`, where Pi is now
    /// (`AgentProcess.leaf`, also after `/tree` with no new line). nil: the
    /// one the last line is on, as Pi writes it while it works. Other agents
    /// have no branches: nothing changes.
    func select(leaf: String?) {
        guard leaf != wanted else { return }
        wanted = leaf
        if leaf == nil { selected = nil }
        selectWanted()
    }

    func stop() {
        task?.cancel()
        task = nil
        feed?.close()
        feed = nil
        caughtUp = false
        complete = false
    }

    private var isReading: Bool { reader.map { ObjectIdentifier($0) == reading } ?? false }

    /// `keep`: show the current turns until the new follow has read its
    /// stored part (no jump back to a half-loaded list). `more`: the lines
    /// go after the ones that are here, to the same reader.
    private func follow(from offset: UInt64, keep: Bool, more: Bool = false) {
        stop()
        if !more {
            startOffset = offset
            reader = nil
            read = []
            hasLines = false
            selected = nil
            (summaries, compaction) = ([:], nil)
        }
        loadingEarlier = keep && !more
        if !keep {
            turns = []
            branch = nil
            loading = true
        }
        error = nil
        log("Logbook: follow \(key.id) from \(offset)")
        task = Task {
            guard let host = archive() else {
                error = "No archive machine connected"
                task = nil
                loading = false
                loadingEarlier = false
                return
            }
            do {
                let feed = try await host.follow(key, from: offset)
                guard !Task.isCancelled else {
                    feed.close()
                    return
                }
                self.feed = feed
                while !Task.isCancelled {
                    let chunk = try await feed.next()
                    guard !Task.isCancelled else { return }
                    try await take(chunk)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.feed = nil
                self.task = nil
                self.complete = false
                self.error = (error as? Unreadable)?.text ?? Logbook.describe(error)
                log("Logbook: follow \(key.id) failed: \(self.error ?? "")")
                loading = false
                loadingEarlier = false
            }
        }
    }

    /// No reader for these lines: this version of the app does not know
    /// the agent. They are not read as another agent's.
    private struct Unreadable: Error {
        let text: String
    }

    private func take(_ chunk: (offset: UInt64, lines: [String], live: Bool)) async throws {
        if reader == nil {
            guard !chunk.lines.isEmpty || chunk.live else { return }
            let agent = agent ?? Transcript.agent(of: chunk.lines)
            guard let made = readers(key, agent) else {
                throw Unreadable(text: "This version of E.T. cannot read \(agent.capitalized)'s transcripts. Update E.T. to read them.")
            }
            reader = made
        }
        guard let reader else { return }
        // The archive starts at the next whole line.
        if !hasLines, !chunk.lines.isEmpty {
            startOffset = reach.began(chunk.lines, end: chunk.offset)
            hasLines = true
        }
        noteSummaries(chunk.lines)
        let id = ObjectIdentifier(reader)
        reading = id
        let change = await Task.detached(priority: .userInitiated) {
            reader.read(offset: chunk.offset, lines: chunk.lines, live: chunk.live)
        }.value
        if reading == id { reading = nil }
        guard reader === self.reader else { return }
        // Also when stopped meanwhile: the reader has the chunk.
        if change.reset, let start = reader.startOffset {
            // Lines were missing: the reader starts again from this chunk.
            log("Logbook: \(key.id): a chunk did not go on from \(next); read again from \(start)")
            startOffset = start
        }
        next = chunk.offset
        read = change.applied(to: read)
        guard !Task.isCancelled else { return }
        if chunk.live { caughtUp = true }
        if !chunk.lines.isEmpty || chunk.live { show() }
    }

    /// Tells the reader the branch asked for, once it has read the stored
    /// part (a line read later would select its own). A leaf that is not in
    /// the lines read leaves no turns: its branch is before them, so read
    /// from farther back; at the start of the file its line is still to come.
    private func selectWanted() {
        guard let wanted, wanted != selected, caughtUp, !isReading, let reader else { return }
        let known = read.contains { turn in turn.id == wanted || turn.parts.contains { Self.entry(of: $0) == wanted } }
        selected = wanted
        read = reader.select(leaf: wanted).applied(to: read)
        if read.isEmpty, !known, startOffset > 0, let earlier = reach.earlier() {
            log("Logbook: \(key.id): branch \(wanted) is before \(startOffset), loading more")
            // Not the branch that was left: nothing until this one is read.
            follow(from: earlier, keep: false)
            return
        }
        show()
    }

    private static func entry(of part: Transcript.Part) -> String? {
        switch part {
        case .text(let id, _): id
        case .mark(_, _, let entry): entry
        case .tools: nil
        }
    }

    /// Shows the reader's turns, once that is right: a "Load earlier"
    /// keeps the old ones until its stored part is read.
    private func show() {
        if wanted != nil, wanted != selected {
            // Not one turn of another branch meanwhile: the reader is told
            // once it has read the stored part.
            return selectWanted()
        }
        if loadingEarlier && !caughtUp { return }
        // A stop, a compaction or a gap before the first prompt is nothing
        // to read.
        let parsed = read.filter { $0.id != Transcript.leadingTurnID || $0.hasContent }
        // A loaded part without a prompt (large tool output, such as
        // images), or a "Load earlier" that ended inside the line before
        // it: start earlier.
        if caughtUp, startOffset > 0,
           loadingEarlier && !reach.broughtLines || !parsed.contains(where: { $0.id != Transcript.leadingTurnID || (!wantsPrompt && !$0.reply.isEmpty) }),
           let earlier = reach.earlier() {
            log("Logbook: \(key.id): no prompt after \(startOffset), loading more")
            follow(from: earlier, keep: loadingEarlier)
            return
        }
        if loading || loadingEarlier { log("Logbook: \(key.id): \(parsed.count) turns from \(startOffset)") }
        turns = parsed
        branch = selected
        aliases = Self.aliases(parsed, summaries: summaries)
        complete = caughtUp
        loading = false
        loadingEarlier = false
    }

    /// Claude's summary after /compact comes after its compaction line. An
    /// etd before 0.0.51 names the summary as its signals' turn, which is
    /// no turn here: it is in the turn of the compaction.
    private func noteSummaries(_ lines: [String]) {
        for line in lines {
            if line.contains(#""subtype":"compact_boundary""#) {
                compaction = Self.uuid(in: line)
            } else if line.contains(#""isCompactSummary":true"#), let summary = Self.uuid(in: line), let compaction {
                summaries[summary] = compaction
            }
        }
    }

    private nonisolated static func uuid(in line: String) -> String? {
        line.range(of: #""uuid":"[^"]+""#, options: .regularExpression).map { String(line[$0].dropFirst(8).dropLast()) }
    }

    /// A summary's uuid → the turn of its compaction.
    nonisolated static func aliases(_ turns: [Transcript.Turn], summaries: [String: String]) -> [String: String] {
        guard !summaries.isEmpty else { return [:] }
        var turnOf: [String: String] = [:]
        for turn in turns {
            for case .mark(_, .compacted, let entry) in turn.parts where !entry.isEmpty { turnOf[entry] = turn.id }
        }
        return summaries.compactMapValues { turnOf[$0] }
    }
}
