import ETCore
import Observation
import SwiftUI

// Watch for this (Board #353): literal text in a session's future output,
// watched by its machine (etd's op `watch`), one push when it appears.

/// The watches of every machine this device reaches, as each said last, and
/// the matches it says itself while it is open, once each.
@MainActor @Observable
final class TerminalWatches {
    private(set) var entries: [MilestoneWatch.Entry] = []
    /// Machines whose etd has no watches (0.0.53 or older).
    private(set) var older: Set<String> = []
    @ObservationIgnored private let hosts: @MainActor () -> [String: IrohHost]
    @ObservationIgnored private let say: @MainActor (String) -> Void
    /// Machines that answered once: a first look says no match.
    @ObservationIgnored private var looked: Set<String> = []
    @ObservationIgnored private var asked: Date?
    @ObservationIgnored private var announced: MilestoneWatch.Announced
    private static let announcedKey = "watches.announced"

    init(hosts: @escaping @MainActor () -> [String: IrohHost], say: @escaping @MainActor (String) -> Void) {
        self.hosts = hosts
        self.say = say
        announced = MilestoneWatch.Announced(Set(UserDefaults.standard.stringArray(forKey: Self.announcedKey) ?? []))
    }

    /// What Home shows.
    var shown: [MilestoneWatch.Entry] { MilestoneWatch.shown(entries) }

    /// Every machine's list, at most every 15 s unless `force`. A machine
    /// that does not answer keeps what it said last.
    func refresh(force: Bool = false) async {
        if !force, let asked, Date.now.timeIntervalSince(asked) < 15 { return }
        asked = .now
        var byMachine = Dictionary(grouping: entries, by: \.machine)
        var quiet: Set<String> = []
        for (machine, host) in hosts() where !older.contains(machine) {
            do {
                let reply = try await host.watch(.list)
                byMachine[machine] = (reply.watches ?? []).map { Self.entry($0, on: machine) }
                if looked.insert(machine).inserted { quiet.insert(machine) }
            } catch {
                if Self.isOlder(error) {
                    older.insert(machine)
                    byMachine[machine] = nil
                }
            }
        }
        let all = byMachine.values.flatMap { $0 }.sorted { $0.id < $1.id }
        if all != entries { entries = all }
        for match in announced.take(all, quiet: quiet) {
            say("“\(match.text)” appeared in \(match.session) on \(Nicknames.shared.machine(match.machine))")
        }
        UserDefaults.standard.set(Array(announced.ids), forKey: Self.announcedKey)
    }

    /// Asks the session's machine to watch.
    func add(machine: String, session: String, started: UInt64, text: String, until: UInt64?) async throws {
        guard let host = hosts()[machine] else { throw HostError.other("\(Nicknames.shared.machine(machine)) is not connected.") }
        do {
            _ = try await host.watch(.add(session: session, started: started, text: text, until: until))
        } catch let error where Self.isOlder(error) {
            throw HostError.other("\(Nicknames.shared.machine(machine)) runs an etd that cannot watch: it needs an etd after 0.0.53.")
        }
        older.remove(machine)
        await refresh(force: true)
    }

    /// Stop watching; an error text, or nil.
    func cancel(_ entry: MilestoneWatch.Entry) async -> String? {
        guard let host = hosts()[entry.machine] else { return "\(Nicknames.shared.machine(entry.machine)) is not connected." }
        do {
            _ = try await host.watch(.cancel(entry.number))
            await refresh(force: true)
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }

    private static func entry(_ watch: TerminalWatch, on machine: String) -> MilestoneWatch.Entry {
        MilestoneWatch.Entry(machine: machine, number: watch.id, session: watch.session, text: watch.text, created: watch.created,
                             until: watch.until, state: MilestoneWatch.State(watch.state), at: watch.at, why: watch.why)
    }

    /// An etd up to 0.0.53 answers that it does not know the request.
    private static func isOlder(_ error: any Error) -> Bool {
        ((error as? LocalizedError)?.errorDescription ?? String(describing: error)).contains("does not know this request")
    }
}

/// What to watch: a session, and the selected text.
struct WatchRequest: Identifiable {
    let machine: String
    let session: String
    let text: String
    var id: String { machine + "/" + session + "/" + text }
}

/// Watch for this: the text (from the selection, to change), once or for a
/// while. The session's machine watches its output from now on.
struct WatchSheet: View {
    let request: WatchRequest
    /// Asks the session's machine to watch for the text, until then; throws
    /// why not.
    let add: (_ text: String, _ until: UInt64?) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var wait = MilestoneWatch.Wait.once
    @State private var adding = false
    @State private var error: String?

    init(request: WatchRequest, add: @escaping (_ text: String, _ until: UInt64?) async throws -> Void) {
        self.request = request
        self.add = add
        _text = State(initialValue: MilestoneWatch.text(fromSelection: request.text) ?? "")
    }

    /// The session's start as its machine lists it: a session that takes
    /// the name later is another.
    init(request: WatchRequest, desk: any AgentDesk) {
        self.init(request: request) { text, until in
            let place = "\(request.session) on \(Nicknames.shared.machine(request.machine))"
            guard let started = desk.machines.first(where: { $0.name == request.machine })?.sessions.first(where: { $0.name == request.session })?
                .started else { throw HostError.other("\(place) does not run any more.") }
            try await desk.watches.add(machine: request.machine, session: request.session, started: UInt64(max(0, started)), text: text,
                                       until: until)
            desk.flash("Watching \(place) for “\(text)”")
        }
    }

    private var place: String { "\(request.session) on \(Nicknames.shared.machine(request.machine))" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Listening on", text: $text, axis: .vertical)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                } header: {
                    Text("Watch \(place) for")
                } footer: {
                    Text("This text, as written, in what the session prints from now on, without its colors. What is on its screen now does not count.")
                }
                Section {
                    Picker("How long", selection: $wait) {
                        ForEach(MilestoneWatch.Wait.allCases) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text("One notification when it appears; a tap opens the session. The watch ends with the session, also when another session takes its name later. \(Nicknames.shared.machine(request.machine)) needs an etd after 0.0.53.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Watch for This")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if adding {
                        ProgressView()
                    } else {
                        Button("Watch") { Task { await watch() } }
                            .disabled(MilestoneWatch.text(fromSelection: text) == nil)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
    }

    private func watch() async {
        guard let text = MilestoneWatch.text(fromSelection: text) else { return }
        adding = true
        defer { adding = false }
        do {
            try await add(text, wait.until())
            dismiss()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }
}

/// Home's watches: those that watch, then the matches of the last hour. A
/// tap opens the session; Stop ends a watch.
struct WatchSection: View {
    let watches: TerminalWatches
    let open: (String, String) -> Void
    /// Why a Stop did not work.
    let failed: (String) -> Void

    var body: some View {
        let shown = watches.shown
        if !shown.isEmpty {
            Section("Watching") {
                ForEach(shown) { entry in
                    Button { open(entry.machine, entry.session) } label: { row(entry) }
                        .tint(.primary)
                        .swipeActions {
                            if entry.state == .watching {
                                Button("Stop", role: .destructive) { stop(entry) }
                            }
                        }
                        .contextMenu {
                            if entry.state == .watching {
                                Button("Stop Watching", systemImage: "eye.slash", role: .destructive) { stop(entry) }
                            }
                        }
                }
            }
        }
    }

    private func stop(_ entry: MilestoneWatch.Entry) {
        Task { if let why = await watches.cancel(entry) { failed(why) } }
    }

    private func row(_ entry: MilestoneWatch.Entry) -> some View {
        let matched = entry.state == .matched
        return HStack(spacing: 10) {
            Image(systemName: matched ? "checkmark.circle.fill" : "eye")
                .foregroundStyle(matched ? .green : .secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("“\(entry.text)”").lineLimit(1)
                Text(detail(entry)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .contentShape(Rectangle())
    }

    private func detail(_ entry: MilestoneWatch.Entry) -> String {
        let place = "\(entry.session) on \(Nicknames.shared.machine(entry.machine))"
        if entry.state == .matched {
            return place + " · seen " + boardAgo(entry.at ?? 0) + (entry.why.isEmpty ? "" : ": " + entry.why)
        }
        guard let until = entry.until else { return place + " · until it appears" }
        return place + " · until " + Date(timeIntervalSince1970: Double(until)).formatted(date: .omitted, time: .shortened)
    }
}

#if DEBUG
extension TerminalWatches {
    /// Shows these, from no machine.
    static func showing(_ entries: [MilestoneWatch.Entry]) -> TerminalWatches {
        let watches = TerminalWatches(hosts: { [:] }, say: { _ in })
        watches.entries = entries
        return watches
    }
}

/// `--watch <watch.json> [sheet]` (debug builds): Home's Watching section
/// with the watches of etd's fixture on mac-mini, as if just now; `sheet`:
/// Watch for This over it, with a selection, whose Watch says that a debug
/// build asks no machine.
struct DebugWatches: View {
    let watches: TerminalWatches
    let sheet: Bool

    init?(_ arguments: [String]) {
        guard let at = arguments.firstIndex(of: "--watch"), arguments.indices.contains(at + 1),
              let data = FileManager.default.contents(atPath: arguments[at + 1]),
              let replies = try? JSONDecoder().decode([WatchReply].self, from: data),
              let listed = replies.lazy.compactMap(\.watches).first else { return nil }
        let now = UInt64(Date.now.timeIntervalSince1970)
        watches = .showing(listed.map { watch in
            MilestoneWatch.Entry(machine: "mac-mini", number: watch.id, session: watch.session, text: watch.text, created: now - 600 + watch.id,
                                 until: watch.until.map { _ in now + 3600 }, state: MilestoneWatch.State(watch.state),
                                 at: watch.at.map { _ in now - 120 }, why: watch.why)
        })
        sheet = arguments.indices.contains(at + 2) && arguments[at + 2] == "sheet"
    }

    var body: some View {
        NavigationStack {
            List { WatchSection(watches: watches, open: { _, _ in }, failed: { _ in }) }
                .navigationTitle("Home")
        }
        .sheet(isPresented: .constant(sheet)) {
            WatchSheet(request: WatchRequest(machine: "mac-mini", session: "build", text: "  ➜  Local:   http://localhost:5173/\nmore")) { _, _ in
                throw HostError.other("A debug build asks no machine.")
            }
        }
    }
}
#endif
