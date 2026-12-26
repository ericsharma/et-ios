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

/// One transcript, followed live: lines from the archive, parsed into turns.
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
    /// A /compact summary's uuid → the turn it is folded into. etd's
    /// signals name the summary as their turn (Transcript.parse does).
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

    /// Bytes a view loads first, and per "Load earlier" (sessions reach 75 MB+).
    static let tail: UInt64 = 3 * 1024 * 1024

    @ObservationIgnored private let archive: @MainActor () -> (any TranscriptSource)?
    @ObservationIgnored private let log: @MainActor (String) -> Void
    @ObservationIgnored private var lines: [String] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var feed: (any TranscriptFeed)?
    @ObservationIgnored private var parsing = false
    @ObservationIgnored private var dirty = false
    /// The stored part is all read (a chunk said `live`).
    @ObservationIgnored private var caughtUp = false
    /// The byte after the last line read.
    @ObservationIgnored private var next: UInt64 = 0
    /// Bytes loaded first, and per "Load earlier".
    @ObservationIgnored private let tail: UInt64
    /// How far back the lines were asked for, and where they start then.
    @ObservationIgnored private var reach = TranscriptReach(tail: 0)
    /// Load earlier until the first turn has its prompt.
    @ObservationIgnored private let wantsPrompt: Bool

    /// `tail`: smaller for a page that opens on a phone away from home.
    init(key: LogbookKey, agent: String?, tail: UInt64 = LogbookTranscript.tail, wantsPrompt: Bool = true,
         archive: @escaping @MainActor () -> (any TranscriptSource)?, log: @escaping @MainActor (String) -> Void) {
        self.key = key
        self.agent = agent
        self.tail = tail
        self.wantsPrompt = wantsPrompt
        self.archive = archive
        self.log = log
    }

    var isPartial: Bool { startOffset > 0 }

    /// Follows from the last `tail` bytes of a `size`-byte transcript.
    func start(size: UInt64) {
        reach = TranscriptReach(tail: tail)
        follow(from: reach.first(size: size), keep: false)
    }

    /// Goes on after `stop` or a lost connection, from the last line read.
    func resume(size: UInt64) {
        guard task == nil else { return }
        guard !lines.isEmpty, !loadingEarlier else { return start(size: size) }
        follow(from: next, keep: true, more: true)
    }

    /// 3 MB more before the loaded part, or more when a longer line is there.
    func loadEarlier() {
        guard !loadingEarlier, startOffset > 0, let earlier = reach.earlier() else { return }
        follow(from: earlier, keep: true)
    }

    func stop() {
        task?.cancel()
        task = nil
        feed?.close()
        feed = nil
        caughtUp = false
        complete = false
    }

    /// `keep`: show the current turns until the new follow has read its
    /// stored part (no jump back to a half-loaded list). `more`: the lines
    /// go after the ones that are here.
    private func follow(from offset: UInt64, keep: Bool, more: Bool = false) {
        stop()
        if !more {
            startOffset = offset
            lines = []
        }
        loadingEarlier = keep && !more
        if !keep {
            turns = []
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
                    // The archive starts at the next whole line.
                    if lines.isEmpty, !chunk.lines.isEmpty { startOffset = reach.began(chunk.lines, end: chunk.offset) }
                    lines += chunk.lines
                    next = chunk.offset
                    if chunk.live { caughtUp = true }
                    if !chunk.lines.isEmpty || chunk.live { reparse() }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.feed = nil
                self.task = nil
                self.complete = false
                self.error = Logbook.describe(error)
                log("Logbook: follow \(key.id) failed: \(error)")
                loading = false
                loadingEarlier = false
            }
        }
    }

    /// Claude's summary after /compact is not a prompt the owner typed: its
    /// turn goes into the one before (or is dropped at the start).
    nonisolated static func foldCompactSummaries(_ turns: [Transcript.Turn], lines: [String]) -> ([Transcript.Turn], [String: String]) {
        var summaries = Set<String>()
        for line in lines where line.contains(#""isCompactSummary":true"#) {
            if let range = line.range(of: #""uuid":"[^"]+""#, options: .regularExpression) {
                summaries.insert(String(line[range].dropFirst(8).dropLast()))
            }
        }
        guard !summaries.isEmpty else { return (turns, [:]) }
        var folded: [Transcript.Turn] = []
        var aliases: [String: String] = [:]
        for turn in turns {
            guard summaries.contains(turn.id) else {
                folded.append(turn)
                continue
            }
            guard var last = folded.popLast() else { continue }
            aliases[turn.id] = last.id
            let shift = last.tools.count
            last.tools += turn.tools
            last.parts += turn.parts.map {
                if case .tools(let range) = $0 { .tools(range.lowerBound + shift..<range.upperBound + shift) } else { $0 }
            }
            last.ended = turn.ended
            if !turn.reply.isEmpty { last.reply += (last.reply.isEmpty ? "" : "\n\n") + turn.reply }
            folded.append(last)
        }
        return (folded, aliases)
    }

    /// Parses off the main actor; chunks that come while it runs are
    /// parsed together after it.
    private func reparse() {
        guard !parsing else {
            dirty = true
            return
        }
        parsing = true
        let snapshot = lines
        let leading = startOffset > 0
        let agent = agent
        Task {
            let (parsed, aliases) = await Task.detached(priority: .userInitiated) {
                Self.foldCompactSummaries(Transcript.parse(lines: snapshot, leading: leading, agent: agent), lines: snapshot)
            }.value
            parsing = false
            if dirty {
                dirty = false
                reparse()
                return
            }
            // Load earlier: keep the old turns until the stored part is read.
            if loadingEarlier && !caughtUp { return }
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
            if loading || loadingEarlier { log("Logbook: \(key.id): \(snapshot.count) lines, \(parsed.count) turns from \(startOffset)") }
            turns = parsed
            self.aliases = aliases
            complete = caughtUp
            loading = false
            loadingEarlier = false
        }
    }
}
