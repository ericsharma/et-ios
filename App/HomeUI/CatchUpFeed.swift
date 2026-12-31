import ETCore
import Foundation
import Observation

/// "Since you left" (Board #351): the Board's tasks and the agents' open
/// questions, by project, from where the owner last read each project on any
/// device (etd's op `read`, an etd after 0.0.53; else on this device only).
/// A refresh that fails keeps what was shown, and the read positions as they
/// were. Questions go only when they are answered.
@MainActor @Observable
final class CatchUpFeed {
    private(set) var groups: [CatchUp.Group] = []
    /// When the Board's tasks came last; nil: not yet.
    private(set) var loaded: Date?
    /// Why the last refresh failed; nil: it did not.
    private(set) var failure: String?
    private(set) var refreshing = false
    private(set) var read: ReadPositions

    @ObservationIgnored private var tasks: [BoardTask] = []
    @ObservationIgnored private var asks: [CatchUp.Item] = []
    /// The failed checks of a delivery, by its item: a commit's stay.
    @ObservationIgnored private var checks: [String: [String]] = [:]
    /// One Board op, through the archive's machine.
    @ObservationIgnored private let board: @MainActor (BoardOp) async throws -> BoardReply
    @ObservationIgnored private var sharing = false
    private static let readKey = "catchUp.read"
    /// The Board's tasks again after this, unless asked.
    private static let stale: TimeInterval = 300

    /// No machine to ask: as a request that failed.
    struct Offline: LocalizedError {
        var errorDescription: String? { "Not connected to the Board's machine yet" }
    }

    init(board: @escaping @MainActor (BoardOp) async throws -> BoardReply) {
        self.board = board
        let saved = UserDefaults.standard.dictionary(forKey: Self.readKey) as? [String: Int] ?? [:]
        read = ReadPositions(saved.mapValues { UInt64(max(0, $0)) })
    }

    /// Not questions: what Read takes away.
    var news: Int { groups.map(\.news).reduce(0, +) }
    var projects: Int { groups.filter { $0.news > 0 }.count }

    /// "5 new in 2 projects".
    var summary: String {
        "\(news) new in \(projects) project\(projects == 1 ? "" : "s")"
    }

    // MARK: - What comes in

    /// The Board's read positions, from each overview.
    func take(read board: [String: UInt64]?) {
        let before = read
        read.take(board)
        if read != before { save() }
        regroup()
        Task { await share() }
    }

    /// The agents' open questions, from Home's rows: one per session, a live
    /// one before the Logbook's (the same question, Board #351's notes).
    func take(rows: [AgentFeed.Row], live: LiveDesk) {
        let items = rows.compactMap { row -> CatchUp.Item? in
            let at = UInt64(max(0, row.active.timeIntervalSince1970))
            if row.asksLive, let ask = live.asks(machine: row.machine, name: row.name).first(where: \.isOpen) {
                return CatchUp.ask(machine: row.machine, session: row.name, id: "live:\(ask.instance):\(ask.question.id)",
                                   text: ask.question.title, title: row.title, project: row.project ?? "", at: at)
            }
            guard let ask = row.ask else { return nil }
            return CatchUp.ask(machine: row.machine, session: row.name, id: ask.id, text: ask.text, title: row.title,
                               project: row.project ?? "", at: at)
        }
        guard items != asks else { return }
        asks = items
        regroup()
    }

    /// The Board's tasks, then the checks of the newest deliveries shown.
    /// At most every 5 minutes unless `force`.
    func refresh(force: Bool = false) async {
        guard !refreshing else { return }
        if !force, let loaded, Date.now.timeIntervalSince(loaded) < Self.stale { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let overview = try await board(.overview)
            let list = try await board(.list(all: true))
            read.take(overview.read)
            tasks = list.tasks ?? []
            (loaded, failure) = (.now, nil)
        } catch {
            // What was shown stays, and so does each place.
            failure = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            return
        }
        save()
        regroup()
        await askChecks()
        await share()
    }

    // MARK: - Read

    /// Read up to its newest news; its questions stay.
    func markRead(_ group: CatchUp.Group) {
        guard let upTo = group.readUpTo else { return }
        read.mark(group.project, upTo: upTo)
        saved()
    }

    func markAllRead() {
        for group in groups {
            if let upTo = group.readUpTo { read.mark(group.project, upTo: upTo) }
        }
        saved()
    }

    private func saved() {
        save()
        regroup()
        Task { await share() }
    }

    // MARK: - Inside

    private func regroup() {
        var items = tasks.flatMap { CatchUp.items($0.catchUp) }
        items += items.compactMap { item in checks[item.id].flatMap { CatchUp.failed(item, checks: $0) } }
        let groups = CatchUp.groups(asks + items, read: read.positions, now: UInt64(Date.now.timeIntervalSince1970))
        if groups != self.groups { self.groups = groups }
    }

    /// Each delivery's checks once; one whose machine does not answer is
    /// asked again with the next refresh.
    private func askChecks() async {
        var found = false
        for item in CatchUp.checksToAsk(groups) where checks[item.id] == nil {
            guard case .boardChanges(let id) = item.route,
                  let changes = try? await board(.changes(id, since: nil)).changes else { continue }
            checks[item.id] = changes.failedChecks
            found = true
        }
        if found { regroup() }
    }

    /// Tells the Board, for the other devices. What does not arrive goes
    /// with the next overview.
    private func share() async {
        guard !sharing else { return }
        sharing = true
        defer { sharing = false }
        while case let due = read.due(), !due.isEmpty {
            do {
                _ = try await board(.read(due))
            } catch is BoardError {
                // It said no, and would again.
            } catch {
                return
            }
            read.sent(due)
        }
    }

    private func save() {
        UserDefaults.standard.set(read.positions.mapValues { Int(clamping: $0) }, forKey: Self.readKey)
    }
}
