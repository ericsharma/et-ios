import ETCore
import SwiftUI

/// ⋯ → Logbook (PLAN-logbook-v2 B4): the Mac's Logbook window. An iPad
/// shows its 3 columns; an iPhone a stack, places → cards → transcript.
struct LogbookScreen: View {
    let session: SessionController
    /// The agents of each machine, for a second opinion (Board #352).
    var agents: Agents?
    let done: () -> Void

    /// The session's own, which Home keeps warm.
    private var logbook: Logbook { session.logbook }

    var body: some View {
        LogbookWindow(logbook: logbook, machines: session.machines, showTerminal: { entry in
            session.openMm(machine: entry.key.machine, name: entry.mmSession)
            done()
        }, done: done)
        .environment(\.rankedSessions, session.feed.picks)
        .environment(\.opinionDesk, OpinionDesk(desk: session, agents: agents) { machine, name in
            session.openMm(machine: machine, name: name)
            done()
        })
        .overlay(alignment: .bottom) {
            if let notice = logbook.notice {
                Text(notice)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 16)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(3))
                        if logbook.notice == notice { logbook.notice = nil }
                    }
            }
        }
        .task { await logbook.watch() }
    }
}

#if DEBUG
/// `--logbook-search <file.json> [--logbook-query <words>]` (debug builds):
/// the Logbook's Archive with those words ("relay") in its field, the search
/// in what was said answered from a file of etd's `LogSearch` (its fixture),
/// with no archive machine, for layouts on a simulator. Show More finds no
/// more. `--logbook-search older`: the archive's etd is 0.0.52.
struct DebugLogbookSearch: View {
    @State private var logbook: Logbook

    init?(_ arguments: [String]) {
        func value(_ flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        guard let file = value("--logbook-search") else { return nil }
        let page = FileManager.default.contents(atPath: file).flatMap { try? LogbookSearchPage.decode(String(decoding: $0, as: UTF8.self)) }
        guard let last = try? LogbookSearchPage.decode("{}"), page != nil || file == "older" else { return nil }
        let logbook = Logbook(archive: { nil }, hosts: { [:] }, log: { _ in })
        logbook.place = .archive
        logbook.search = value("--logbook-query") ?? "relay"
        logbook.searchPages = { _, cursor in
            guard let page else { throw HostError.other("etd 0.0.52 does not know this request") }
            return cursor == nil ? page : last
        }
        _logbook = State(initialValue: logbook)
    }

    var body: some View {
        LogbookWindow(logbook: logbook, machines: [])
    }
}
#endif
