import ETCore
import SwiftUI

/// An agent's Changes (Board #448): what the folder of a running session has
/// changed so far, as its machine's etd reads it, before any delivery. Two
/// scopes: not committed yet, and since this session began, with its
/// commits. A tap on a hunk's header or on a line quotes it into the
/// session's Message field, as Revise does on a delivery's changes. Nothing
/// here changes a file. The rows are the changes page's (`ChangesPage`).
struct SessionChangesPage: View {
    let machine: String
    let session: String
    /// etd's answer for the folder, since the session began or not.
    let ask: (_ sinceStart: Bool) async throws -> FolderChanges
    /// Adds a quote to the session's Message field.
    let quote: (String) -> Void
    /// What etd found, for the count on the button.
    var found: (FolderChanges) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var scope: SessionChanges.Scope?
    @State private var changes: FolderChanges?
    /// The diff's files by path.
    @State private var diffs: [String: DiffFile] = [:]
    @State private var expanded: Set<String> = []
    /// The hunks and lines quoted into the Message field.
    @State private var quoted: Set<String> = []
    /// Taps that quoted something, for the haptic.
    @State private var quotes = 0
    @State private var error: String?

    /// Open every file when the whole diff has at most this many lines,
    /// else each file that has at most `openOne`.
    private static let openAll = 300
    private static let openOne = 80

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                }
                if let changes {
                    if changes.why.isEmpty {
                        head(changes)
                        commits(changes)
                        files(changes)
                    } else {
                        Text(changes.why).foregroundStyle(.secondary)
                    }
                } else if error == nil {
                    Label("Loading the changes…", systemImage: "hourglass").foregroundStyle(.secondary)
                }
            }
            // Diff lines; the other rows keep their height through their padding.
            .environment(\.defaultMinListRowHeight, 0)
            .sensoryFeedback(.selection, trigger: quotes)
            .navigationTitle("Changes")
            .boardInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { await load() }
            .refreshable { await load() }
        }
    }

    // MARK: - Sections

    private func head(_ changes: FolderChanges) -> some View {
        Section {
            Picker("Changes", selection: Binding(get: { scope ?? .uncommitted }, set: { show($0) })) {
                Text("Not committed yet · \(files(changes.uncommitted))").tag(SessionChanges.Scope.uncommitted)
                Text("Since this session began · \(files(changes.sinceBegan))").tag(SessionChanges.Scope.sinceStart)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if let note = SessionChanges.othersNote(changes.others) {
                Label(note, systemImage: "person.2").font(.footnote).foregroundStyle(.orange)
            }
        } footer: {
            Text(place(changes)).textSelection(.enabled)
        }
    }

    @ViewBuilder private func commits(_ changes: FolderChanges) -> some View {
        if scope == .sinceStart, !changes.commits.isEmpty {
            Section("\(changes.commits.count) commit\(changes.commits.count == 1 ? "" : "s") in this session") {
                ForEach(changes.commits) { commit in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(commit.subject.isEmpty ? "(no subject)" : commit.subject).lineLimit(2)
                        Text("\(shortHash(commit.id)) · \(boardAgo(commit.at))").font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    .copyMenu(commit.id)
                }
            }
        }
    }

    private func files(_ changes: FolderChanges) -> some View {
        Section {
            if changes.files.isEmpty {
                Text(scope == .sinceStart ? "Nothing changed since this session began" : "Nothing is waiting to be committed")
                    .foregroundStyle(.secondary)
            }
            ForEach(changes.files) { file in
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(file.path) },
                                                    set: { open in if open { expanded.insert(file.path) } else { expanded.remove(file.path) } })) {
                    hunks(of: file, cut: changes.cut)
                } label: {
                    FileLabel(file: file)
                }
            }
        } header: {
            Text(changes.sizeLine)
        } footer: {
            if !changes.files.isEmpty {
                Text("Tap a hunk's header or a line: it goes into the Message field of \(session), with its place.")
            }
        }
    }

    @ViewBuilder private func hunks(of file: BoardChanges.File, cut: Bool) -> some View {
        if let diff = diffs[file.path] {
            if diff.binary || file.added == nil {
                Text("Binary file").foregroundStyle(.secondary)
            } else if diff.hunks.isEmpty {
                Text(diff.change == .renamed ? "Renamed, no line changed" : "No line changed").foregroundStyle(.secondary)
            }
            ForEach(diff.hunks) { hunk in
                let key = "\(file.path)#\(hunk.id)"
                Button { add(DiffQuote.hunk(hunk, in: diff), key: key) } label: {
                    HunkHead(hunk: hunk, quoted: quoted.contains(key))
                }
                .buttonStyle(.plain)
                .diffRow(Color.secondary.opacity(0.12))
                ForEach(hunk.lines) { line in
                    let key = "\(file.path)#\(hunk.id)#\(line.id)"
                    Button { add(DiffQuote.line(line, in: diff), key: key) } label: {
                        LineRow(line: line, quoted: quoted.contains(key))
                    }
                    .buttonStyle(.plain)
                    .disabled(line.kind == .note)
                    .diffRow(line.kind.tint)
                }
            }
        } else if file.added == nil {
            Text("Binary file").foregroundStyle(.secondary)
        } else {
            Text(cut ? "After the cut: too long for the phone" : "Not in the diff").foregroundStyle(.secondary)
        }
    }

    private func files(_ count: Int) -> String { "\(count) file\(count == 1 ? "" : "s")" }

    /// "main at 3f6c2a9 · ~/app on mac-mini", and where the diff starts.
    private func place(_ changes: FolderChanges) -> String {
        let at = changes.head.isEmpty ? "no commit yet" : (changes.branch.isEmpty ? "detached at " : "\(changes.branch) at ") + shortHash(changes.head)
        let start = scope == .sinceStart && changes.began > 0 ? " · from the last commit before \(boardAgo(changes.began))" : ""
        return "\(at) · \(changes.top) on \(machine)\(start)"
    }

    // MARK: - Actions

    /// The scope asked, or for a first look the one that has something.
    private func load() async {
        do {
            var next = try await ask(scope == .sinceStart)
            if scope == nil {
                let first = SessionChanges.first(uncommitted: next.uncommitted, sinceBegan: next.sinceBegan)
                if first == .sinceStart { next = try await ask(true) }
                scope = first
            }
            let parsed = UnifiedDiff.parse(next.diff)
            diffs = Dictionary(parsed.map { ($0.path, $0) }) { first, _ in first }
            if changes?.from != next.from {
                let lines = parsed.map { ($0.path, $0.hunks.reduce(0) { $0 + $1.lines.count }) }
                let all = lines.reduce(0) { $0 + $1.1 } <= Self.openAll
                expanded = Set(lines.filter { all || $0.1 <= Self.openOne }.map(\.0))
            }
            changes = next
            found(next)
            error = nil
        } catch {
            self.error = Self.words(error, machine: machine)
        }
    }

    private func show(_ next: SessionChanges.Scope) {
        guard next != scope else { return }
        scope = next
        Task { await load() }
    }

    private func add(_ text: String, key: String) {
        quote(text)
        quoted.insert(key)
        quotes += 1
    }

    static func words(_ error: Error, machine: String) -> String {
        let text = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        return text.contains("does not know this request")
            ? "The etd on \(machine) is older: Changes needs an etd after 0.0.52 there."
            : text
    }
}

#if DEBUG
/// `--changes <file.json>` (debug builds): an agent's Changes of a file of
/// etd's `FolderChanges` (its fixture), with no machine, for layouts on a
/// simulator. Both scopes show the file.
struct DebugChanges: View {
    let changes: FolderChanges

    init?(_ arguments: [String]) {
        guard let at = arguments.firstIndex(of: "--changes"), arguments.indices.contains(at + 1),
              let data = FileManager.default.contents(atPath: arguments[at + 1]),
              let changes = try? JSONDecoder().decode(FolderChanges.self, from: data) else { return nil }
        self.changes = changes
    }

    var body: some View {
        SessionChangesPage(machine: "mac-mini", session: "task-7", ask: { [changes] _ in changes }, quote: { _ in })
    }
}
#endif
