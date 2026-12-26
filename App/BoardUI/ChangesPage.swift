import ETCore
import SwiftUI

/// The changes page of a delivery on a task branch (docs/PLAN-review.md §4,
/// Board #350): from main or from the owner's last review to the branch's
/// tip, the checks etd recorded on that tip apart from what the agent says,
/// the commits, and each file's hunks. A tap on a hunk's header or on one
/// line quotes it into the Revise draft at the bottom. Accept and Revise
/// name the tip shown: etd merges nothing the owner did not see.
struct ChangesPage: View {
    let board: BoardModel
    let id: UInt32
    @Environment(\.dismiss) private var dismiss
    @State private var task: BoardTask?
    @State private var changes: BoardChanges?
    /// The diff's files by path.
    @State private var diffs: [String: DiffFile] = [:]
    @State private var scope = Scope.all
    @State private var expanded: Set<String> = []
    /// The hunks and lines quoted into the draft.
    @State private var quoted: Set<String> = []
    /// Taps that quoted something, for the haptic.
    @State private var quotes = 0
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?
    @State private var askMoved = false

    enum Scope: Hashable { case sinceReview, all }

    /// Open every file when the whole diff has at most this many lines,
    /// else each file that has at most `openOne`.
    private static let openAll = 300
    private static let openOne = 80

    var body: some View {
        List {
            if let error = error ?? board.error {
                Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
            }
            if let task, (task.branch ?? "").isEmpty {
                Text("#\(id) has no branch: its agent committed to main. The task page has what it says.")
                    .foregroundStyle(.secondary)
            }
            if let changes {
                head(changes)
                checks(changes)
                if let delivery = task?.status.delivery, !delivery.isEmpty {
                    Section {
                        BoardText(text: delivery)
                    } header: {
                        Text("The agent says")
                    } footer: {
                        Text("Its own words: etd did not check them.")
                    }
                }
                commits(changes)
                files(changes)
            } else if error == nil, task.map({ !($0.branch ?? "").isEmpty }) ?? true {
                Label("Loading the changes…", systemImage: "hourglass").foregroundStyle(.secondary)
            }
        }
        // Diff lines; the other rows keep their height through their padding.
        .environment(\.defaultMinListRowHeight, 0)
        .sensoryFeedback(.selection, trigger: quotes)
        .navigationTitle("#\(id) changes")
        .boardInlineTitle()
        .safeAreaInset(edge: .bottom) {
            if let task, task.status.state == "review", !task.parentWaits { answerBar }
        }
        .confirmationDialog(movedTitle, isPresented: $askMoved, titleVisibility: .visible) {
            Button("Accept \(shortHash(changes?.tip ?? ""))") { accept() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(movedText)
        }
        .task {
            if draft.isEmpty, let kept = KeptReply.text(task: id) { draft = kept }
            await load(first: true)
        }
        .refreshable { await load(first: false) }
        // A draft the owner leaves here waits on the task page too.
        .onDisappear { KeptReply.set(draft, task: id) }
    }

    // MARK: - Sections

    private func head(_ changes: BoardChanges) -> some View {
        Section {
            if let task { Text(task.title).font(.headline).textSelection(.enabled) }
            Label("\(changes.branch) on \(changes.machine)", systemImage: "arrow.triangle.branch")
                .font(.subheadline).foregroundStyle(.secondary)
            LabeledContent(changes.from == changes.fork ? "Base (\(changes.main))" : "Your review") {
                Text(shortHash(changes.from)).monospaced().textSelection(.enabled)
            }
            LabeledContent(changes.delivered.isEmpty || !changes.moved ? "Delivered" : "Now") {
                Text(shortHash(changes.tip)).monospaced().textSelection(.enabled)
            }
            if changes.moved {
                Label(movedText, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline).foregroundStyle(.orange)
            }
            if !(task?.reviewed ?? "").isEmpty {
                Picker("Show", selection: Binding(get: { scope }, set: { show($0) })) {
                    Text("Since my review").tag(Scope.sinceReview)
                    Text("All changes").tag(Scope.all)
                }
                .pickerStyle(.segmented)
                if scope == .sinceReview, !changes.sinceWhy.isEmpty {
                    Text("All changes: \(changes.sinceWhy)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func checks(_ changes: BoardChanges) -> some View {
        Section {
            let rows = changes.checkRows
            if rows.isEmpty {
                Text("No check is recorded for this branch: whether it builds and passes its tests is unknown.")
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { CheckRow(check: $0) }
        } header: {
            Text("Checks on \(shortHash(changes.tip))")
        } footer: {
            Text("What etd recorded when the agent ran each check (etd check) on exactly this commit. Unknown: no result for it.")
        }
    }

    @ViewBuilder private func commits(_ changes: BoardChanges) -> some View {
        if !changes.commits.isEmpty {
            Section("\(changes.commits.count) commit\(changes.commits.count == 1 ? "" : "s")") {
                ForEach(changes.commits) { commit in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(commit.subject).lineLimit(3)
                        Text("\(shortHash(commit.id)) · \(boardAgo(commit.at))").font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    .copyMenu(commit.id)
                }
            }
        }
    }

    private func files(_ changes: BoardChanges) -> some View {
        Section {
            if changes.files.isEmpty { Text("No file changed").foregroundStyle(.secondary) }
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
            Text("Tap a hunk's header or a line: it goes into your revision below, with its place.")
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
                Button { quote(DiffQuote.hunk(hunk, in: diff), key: key) } label: {
                    HunkHead(hunk: hunk, quoted: quoted.contains(key))
                }
                .buttonStyle(.plain)
                .diffRow(Color.secondary.opacity(0.12))
                ForEach(hunk.lines) { line in
                    let key = "\(file.path)#\(hunk.id)#\(line.id)"
                    Button { quote(DiffQuote.line(line, in: diff), key: key) } label: {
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

    private var answerBar: some View {
        VStack(spacing: 8) {
            TextField("Revise: what to change", text: $draft, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 10) {
                Button {
                    if changes?.moved == true { askMoved = true } else { accept() }
                } label: {
                    CardButton(title: "Accept", main: true)
                }
                    .buttonStyle(.borderedProminent)
                    .disabled(changes == nil)
                Button { revise() } label: { CardButton(title: "Revise") }
                    .buttonStyle(.bordered)
                    .disabled(ReplyDraft.outgoing(draft).isEmpty)
            }
            .disabled(sending)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Actions

    /// The task, then its changes: since the owner's last review by
    /// default once there is one.
    private func load(first: Bool) async {
        do {
            let shown = try await board.ask(.show(id))
            task = shown.task
            let reviewed = task?.reviewed ?? ""
            if first { scope = reviewed.isEmpty ? .all : .sinceReview }
            guard !(task?.branch ?? "").isEmpty else { return }
            let reply = try await board.ask(.changes(id, since: scope == .sinceReview ? reviewed : nil))
            guard let changes = reply.changes else { throw BoardError(message: "The Board's answer has no changes") }
            let parsed = UnifiedDiff.parse(changes.diff)
            diffs = Dictionary(parsed.map { ($0.path, $0) }) { first, _ in first }
            if first || self.changes?.from != changes.from {
                let lines = parsed.map { ($0.path, $0.hunks.reduce(0) { $0 + $1.lines.count }) }
                let all = lines.reduce(0) { $0 + $1.1 } <= Self.openAll
                expanded = Set(lines.filter { all || $0.1 <= Self.openOne }.map(\.0))
            }
            self.changes = changes
            error = nil
        } catch {
            self.error = Self.words(error)
        }
    }

    private func show(_ next: Scope) {
        guard next != scope else { return }
        scope = next
        Task { await load(first: false) }
    }

    /// No notice: it would cover Accept and Revise. The row keeps a mark.
    private func quote(_ text: String, key: String) {
        draft = DiffQuote.adding(text, to: draft)
        quoted.insert(key)
        quotes += 1
    }

    private func accept() {
        guard let tip = changes?.tip else { return }
        sending = true
        Task {
            if await board.change(id, .accept(tip: tip)) {
                board.notice = "Accepted #\(id)"
                dismiss()
            } else {
                // Moved meanwhile: the page shows where it is now.
                await load(first: false)
            }
            sending = false
        }
    }

    /// As the task page's Revise: the draft stays until etd took it (Board #175).
    private func revise() {
        let field = draft
        sending = true
        Task {
            let ok = await board.change(id, .revise(ReplyDraft.outgoing(field), tip: changes?.tip))
            if ok { KeptReply.clear(task: id) }
            draft = ReplyDraft.after(sending: field, ok: ok, now: draft)
            sending = false
            if ok {
                board.notice = "Sent to \(task?.status.by ?? "its agent")"
                dismiss()
            }
        }
    }

    private var movedTitle: String { "\(changes?.branch ?? "The branch") moved after the delivery" }

    private var movedText: String {
        guard let changes else { return "" }
        return "The agent delivered \(shortHash(changes.delivered)); \(changes.branch) is at \(shortHash(changes.tip)) now. This page shows \(shortHash(changes.tip)), and Accept merges that."
    }

    /// An etd older than the op names it in its error.
    private static func words(_ error: Error) -> String {
        let text = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        return text.contains("unknown variant `changes`")
            ? "The Board's etd cannot show changes yet: update etd on the Board's machine."
            : text
    }
}

// MARK: - Rows

private struct CheckRow: View {
    let check: BoardChanges.Check

    var body: some View {
        if let tail = check.run?.tail, !tail.isEmpty {
            DisclosureGroup {
                Text(tail).font(.caption.monospaced()).textSelection(.enabled)
            } label: {
                label
            }
        } else {
            label
        }
    }

    private var label: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(check.name).font(.subheadline.monospaced()).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch check.state {
        case .passed: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        case .unknown: "questionmark.circle"
        }
    }

    private var color: Color {
        switch check.state {
        case .passed: .green
        case .failed: .red
        case .unknown: .orange
        }
    }

    private var detail: String {
        if let run = check.run {
            var parts = [run.code == 0 ? "passed" : "failed, exit \(run.code)"]
            if let secs = run.secs { parts.append(secs < 60 ? "\(Int(secs.rounded())) s" : "\(Int((secs / 60).rounded())) min") }
            if let by = run.by, !by.isEmpty { parts.append(by) }
            parts.append(boardAgo(run.at))
            return parts.joined(separator: " · ")
        }
        guard let older = check.older else { return "unknown: no result for this commit" }
        return "unknown: no result for this commit; \(older.code == 0 ? "passed" : "failed") on \(shortHash(older.commit)) \(boardAgo(older.at))"
    }
}

private struct FileLabel: View {
    let file: BoardChanges.File

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(name).font(.subheadline.monospaced().weight(.medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if let added = file.added, let removed = file.removed {
                    Text("+\(added)").foregroundStyle(.green)
                    Text("−\(removed)").foregroundStyle(.red)
                } else {
                    Text("binary").foregroundStyle(.secondary)
                }
            }
            .font(.caption.monospacedDigit())
            Text(folder).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
        }
        .copyMenu(file.path)
    }

    private var name: String { file.path.split(separator: "/").last.map(String.init) ?? file.path }

    private var folder: String {
        let dir = file.path.contains("/") ? String(file.path[..<file.path.lastIndex(of: "/")!]) : "."
        return file.from.map { "\(dir) · renamed from \($0)" } ?? dir
    }
}

private struct HunkHead: View {
    let hunk: DiffHunk
    let quoted: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text("@@ \(hunk.place)").fontWeight(.semibold)
            Text(hunk.section).lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: quoted ? "quote.bubble.fill" : "quote.bubble").foregroundStyle(quoted ? Theme.accent : .secondary)
        }
        .font(.caption.monospaced())
        .foregroundStyle(.secondary)
        .contentShape(Rectangle())
        .accessibilityLabel("Lines \(hunk.place). Quote in your revision")
    }
}

private struct LineRow: View {
    let line: DiffLine
    let quoted: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(number).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
            Text(text)
                .italic(line.kind == .note)
                .foregroundStyle(line.kind == .note ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.caption.monospaced())
        .padding(.leading, 4)
        .overlay(alignment: .leading) {
            if quoted { Rectangle().fill(Theme.accent).frame(width: 3) }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Copy line", systemImage: "doc.on.doc") { Clipboard.copy(line.text) }
        }
    }

    /// The new number, or the old one of a removed line.
    private var number: String { (line.new ?? line.old).map(String.init) ?? "" }

    /// A tab as two spaces: the phone has no width to spare.
    private var text: String {
        let body = line.text.replacingOccurrences(of: "\t", with: "  ")
        switch line.kind {
        case .added: return "+" + body
        case .removed: return "-" + body
        case .context: return " " + body
        case .note: return body
        }
    }
}

private extension DiffLine.Kind {
    var tint: Color? {
        switch self {
        case .added: .green.opacity(0.14)
        case .removed: .red.opacity(0.14)
        case .context, .note: nil
        }
    }
}

private extension View {
    /// A diff line: no separator, little inset, its color. As high as its
    /// text: the list has no minimum row height.
    func diffRow(_ tint: Color?) -> some View {
        listRowInsets(EdgeInsets(top: 1, leading: 12, bottom: 1, trailing: 12))
            .listRowSeparator(.hidden)
            .listRowBackground(tint)
    }
}
