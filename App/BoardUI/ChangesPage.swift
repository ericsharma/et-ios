import ETCore
import SwiftUI

/// The changes page of a delivery on a task branch (docs/PLAN-review.md §4,
/// Board #350): from main or from the owner's last review to the branch's
/// tip, the checks etd recorded on that tip apart from what the agent says,
/// the commits, and each file's hunks. A tap on a hunk's header or on one
/// line quotes it into the Revise draft at the bottom. Accept and Revise
/// name the tip shown: etd merges nothing the owner did not see.
///
/// From an etd with #405's evidence (Board #406): what the agent says in
/// fields first (revisions, what to look at, compatibility, what it skipped),
/// then the checks the change needs as etd finds them on this commit, each
/// stage of the work on its own, and every other run apart. An older etd's
/// answer shows as before.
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
    /// Every other run, not only the first `extraShown`.
    @State private var allExtra = false

    enum Scope: Hashable { case sinceReview, all }

    /// Other runs shown before "Show all".
    private static let extraShown = 5

    /// Open every file when the whole diff has at most this many lines,
    /// else each file that has at most `openOne`.
    private static let openAll = 300
    private static let openOne = 80

    var body: some View {
        ScrollViewReader { proxy in
            page
            #if DEBUG
                .task(id: changes?.tip) {
                    if let at = DebugReview.at, changes != nil { proxy.scrollTo(at, anchor: .top) }
                }
            #endif
        }
    }

    private var page: some View {
        List {
            if let error = error ?? board.error {
                Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
            }
            if let task, !task.hasChanges {
                Text("#\(id) has no branch, and its delivery names no commit. The task page has what it says.")
                    .foregroundStyle(.secondary)
            }
            if let changes {
                head(changes)
                if let evidence = changes.evidence {
                    said(changes.delivery ?? task?.delivery).id("said")
                    shots(changes.delivery ?? task?.delivery).id("shots")
                    needed(changes, evidence.needed).id("needed")
                    stages(changes).id("stages")
                    extra(evidence.extra).id("extra")
                } else {
                    checks(changes).id("needed")
                    said(changes.delivery ?? task?.delivery).id("said")
                    shots(changes.delivery ?? task?.delivery).id("shots")
                }
                commits(changes).id("commits")
                files(changes)
            } else if error == nil, task.map(\.hasChanges) ?? true {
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
            Label(changes.branch.isEmpty ? "No branch: the delivered commit, on \(changes.machine)" : "\(changes.branch) on \(changes.machine)",
                  systemImage: "arrow.triangle.branch")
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

    /// What the agent says: in fields when its etd sends them (what to look
    /// at, revisions, compatibility and gaps first), with the whole text
    /// below; else the text alone, as before.
    @ViewBuilder private func said(_ delivery: BoardDelivery?) -> some View {
        let text = task?.status.delivery ?? ""
        if let delivery {
            Section {
                if !delivery.summary.isEmpty { BoardText(text: delivery.summary) }
                ForEach(delivery.focus, id: \.self) { SaidRow(icon: "eye", tint: Theme.accent, title: "Look at", text: $0) }
                if !delivery.source.isEmpty {
                    SaidRow(icon: "number", title: "Commit",
                            text: shortHash(delivery.source) + (delivery.base.isEmpty ? "" : " (from \(shortHash(delivery.base)))"), mono: true)
                }
                ForEach(delivery.depends, id: \.self) { revision in
                    SaidRow(icon: "shippingbox", title: "Depends on", text: "\(revision.name) \(revisionText(revision.revision))", mono: true)
                }
                if !delivery.compatibility.isEmpty {
                    SaidRow(icon: "arrow.left.arrow.right", title: "Compatibility", text: delivery.compatibility)
                }
                ForEach(delivery.skipped, id: \.self) { SaidRow(icon: "exclamationmark.triangle", tint: .orange, title: "Not checked", text: $0.line) }
                ForEach(delivery.risks, id: \.self) { SaidRow(icon: "bolt.trianglebadge.exclamationmark", tint: .orange, title: "Risk", text: $0) }
                ForEach(delivery.ran, id: \.self) { SaidRow(icon: "quote.bubble", title: "Says it ran", text: $0.line) }
                if !text.isEmpty {
                    DisclosureGroup("The whole text") { BoardText(text: text) }.font(.subheadline)
                }
            } header: {
                Text("The agent says")
            } footer: {
                Text("Its own words\(delivery.by.isEmpty ? "" : " (\(delivery.by))"): etd did not check them. A check it says ran elsewhere is no result here.")
            }
        } else if !text.isEmpty {
            Section {
                BoardText(text: text)
            } header: {
                Text("The agent says")
            } footer: {
                Text("Its own words: etd did not check them.")
            }
        }
    }

    /// The delivery's pictures (Board #449): a tap shows them full screen.
    @ViewBuilder private func shots(_ delivery: BoardDelivery?) -> some View {
        if let delivery, !delivery.shots.isEmpty {
            ReviewShotsSection(board: board, id: id, shots: delivery.shots, delivered: delivery.source)
        }
    }

    /// The checks this change needs (or main's usual ones, where the project
    /// has no rules), as etd finds them on exactly this commit.
    private func needed(_ changes: BoardChanges, _ rows: [BoardChanges.CheckResult]) -> some View {
        Section {
            if rows.isEmpty {
                Text(changes.stages?.verified == .nothingRequired
                     ? "The project's rules require no check for these files."
                     : "No required check is known for this commit.")
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { ResultRow(result: $0) }
        } header: {
            Text("\(rows.contains { $0.kind == .required } ? "Required checks" : "Checks") on \(shortHash(changes.tip))")
        } footer: {
            Text("What etd found on exactly this commit. A run on an earlier commit, by another command or on another machine is no result here.")
        }
    }

    /// Implemented, verified, accepted, merged, released: each on its own.
    @ViewBuilder private func stages(_ changes: BoardChanges) -> some View {
        if let rows = changes.stageRows {
            Section {
                ForEach(rows) { StageRow(stage: $0) }
            } header: {
                Text("What there is evidence for")
            } footer: {
                Text("Each looked up on its own: none follows from another, and none says that a device runs it.")
            }
        }
    }

    /// Focused runs and checks the rules do not ask for: apart, and only the
    /// first few until "Show all".
    @ViewBuilder private func extra(_ rows: [BoardChanges.CheckResult]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(allExtra ? rows : Array(rows.prefix(Self.extraShown))) { ResultRow(result: $0) }
                if rows.count > Self.extraShown {
                    Button(allExtra ? "Show the first \(Self.extraShown)" : "Show all \(rows.count)") { allExtra.toggle() }
                }
            } header: {
                Text("Other runs (\(rows.count))")
            } footer: {
                Text("Diagnostics: they do not verify the change.")
            }
        }
    }

    /// A commit's start; a version stays whole.
    private func revisionText(_ revision: String) -> String {
        revision.count >= 40 && revision.allSatisfy(\.isHexDigit) ? shortHash(revision) : revision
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
            guard task?.hasChanges == true else { return }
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

/// One field of what the agent says.
private struct SaidRow: View {
    let icon: String
    var tint: Color = .secondary
    let title: String
    let text: String
    var mono = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(text).font(mono ? .subheadline.monospaced() : .subheadline).textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A check as etd finds it on the commit (Board #405): a result of this
/// commit, or why there is none; the agent's word of it apart.
private struct ResultRow: View {
    let result: BoardChanges.CheckResult

    var body: some View {
        if let tail = result.run?.tail, !tail.isEmpty {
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
                Text(result.name).font(.subheadline.monospaced()).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(result.state.onTip ? Color.secondary : color)
                if !result.said.isEmpty {
                    Label("The agent says: \(result.said)", systemImage: "quote.bubble")
                        .font(.caption.italic()).foregroundStyle(.secondary)
                }
                if !result.filesLine.isEmpty {
                    Text("Needed for \(result.filesLine)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                if !result.how.isEmpty, !result.state.onTip {
                    Text(result.how).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch result.state {
        case .passed: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        case .notRun, .changed, .otherCommand: "exclamationmark.circle"
        case .older: "clock.arrow.circlepath"
        case .missing: "circle.dashed"
        case .unknown: "questionmark.circle"
        }
    }

    private var color: Color {
        switch result.state {
        case .passed: .green
        case .failed: .red
        case .notRun, .changed, .otherCommand, .older, .missing, .unknown: .orange
        }
    }

    /// The state's words, then the run's time, length and agent.
    private var detail: String {
        guard let run = result.run, result.state != .unknown else { return result.stateLine }
        var parts = [result.stateLine]
        if let secs = run.secs, result.state.onTip { parts.append(secs < 60 ? "\(Int(secs.rounded())) s" : "\(Int((secs / 60).rounded())) min") }
        if let by = run.by, !by.isEmpty { parts.append(by) }
        parts.append(boardAgo(run.at))
        return parts.joined(separator: " · ")
    }
}

/// A stage of the work and what there is for it.
private struct StageRow: View {
    let stage: BoardChanges.Stage

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(stage.name).font(.subheadline.weight(.medium))
                Text(stage.text + (stage.at.map { " · \(boardAgo($0))" } ?? "")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch stage.mark {
        case .yes: "checkmark.seal.fill"
        case .no: "circle"
        case .unknown: "questionmark.circle"
        }
    }

    private var color: Color {
        switch stage.mark {
        case .yes: .green
        case .no: .secondary
        case .unknown: .orange
        }
    }
}

struct FileLabel: View {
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

struct HunkHead: View {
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
        .accessibilityLabel("Lines \(hunk.place). Quote it")
    }
}

struct LineRow: View {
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

extension DiffLine.Kind {
    var tint: Color? {
        switch self {
        case .added: .green.opacity(0.14)
        case .removed: .red.opacity(0.14)
        case .context, .note: nil
        }
    }
}

extension View {
    /// A diff line: no separator, little inset, its color. As high as its
    /// text: the list has no minimum row height.
    func diffRow(_ tint: Color?) -> some View {
        listRowInsets(EdgeInsets(top: 1, leading: 12, bottom: 1, trailing: 12))
            .listRowSeparator(.hidden)
            .listRowBackground(tint)
    }
}

#if DEBUG
/// `--review <file.json>` (debug builds): the changes page of a file of
/// Board answers, a `task` and a `changes` as etd's board.json has them,
/// with no Board. For layouts on a simulator and a headless Mac (Board #406).
/// `--review-at <said|needed|stages|extra|commits>` scrolls to that section.
struct DebugReview: View {
    let board: BoardModel
    let id: UInt32

    static let at: String? = {
        let args = CommandLine.arguments
        return args.firstIndex(of: "--review-at").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
    }()

    init?(_ arguments: [String]) {
        guard let at = arguments.firstIndex(of: "--review"), arguments.indices.contains(at + 1),
              let data = FileManager.default.contents(atPath: arguments[at + 1]),
              let replies = try? JSONDecoder().decode([BoardReply].self, from: data),
              let task = replies.lazy.compactMap(\.task).first else { return nil }
        board = BoardModel(host: { nil }, log: { _ in })
        board.canned = replies
        id = task.id
    }

    /// The file's answer to `op`: its task, its changes, and for `--board`
    /// the overview, the list, the inbox and a change; nothing else.
    static func answer(_ op: BoardOp, from replies: [BoardReply]) throws -> BoardReply {
        let reply: BoardReply? = switch op {
        case .show(let id): replies.first { $0.task?.id == id } ?? replies.first { $0.task != nil }
        case .changes: replies.first { $0.changes != nil }
        case .overview: replies.first { $0.reply == "overview" }
        case .list: replies.first { $0.reply == "tasks" }
        case .inbox: replies.first { $0.reply == "inbox" }
        case .change: replies.first { $0.reply == "changed" }
        case .autopilot: replies.first { $0.reply == "autopilot" }
        case .read: replies.first { $0.reply == "ok" }
        case .shot(_, let hash):
            replies.first { $0.reply == "shot" && ReviewShots.verified(Data(base64Encoded: $0.data ?? "") ?? Data(), hash: hash) != nil }
                ?? replies.first { $0.reply == "shot" }
        default: nil
        }

        guard let reply else { throw BoardError(message: "Not in the --review file") }
        return reply
    }

    var body: some View {
        NavigationStack { ChangesPage(board: board, id: id) }
    }
}

/// `--board <file.json>` (debug builds): the Board of a file of answers, as
/// `--review` has them, with no Board: for an agent's question with its
/// choices (Board #447) on a simulator. `--board-open N`: task N's page;
/// `--board-cards`: Home's cards of the questions for you; `--board-working
/// <words>`: a change on its way that does not end (Board #461);
/// `--board-autopilot [edit|allow|select]`: Autopilot's page, with that
/// sheet or mode (Board #462); `--board-catchup [fail]`: Since You Left of
/// the file's tasks, and with `fail` a second refresh that fails 3 s later
/// (Board #351).
struct DebugBoard: View {
    /// Kept: the app's body makes this view again at each change.
    @State private var board: BoardModel
    @State private var agents: Agents?
    let cards: Bool
    let working: String?
    @State private var opening: AppRoute?
    @State private var catchUp: CatchUpFeed?
    let catchUpFails: Bool

    /// The lists asked for, so the second can fail.
    private final class Asked { var lists = 0 }

    init?(_ arguments: [String]) {
        guard let at = arguments.firstIndex(of: "--board"), arguments.indices.contains(at + 1),
              let data = FileManager.default.contents(atPath: arguments[at + 1]),
              let replies = try? JSONDecoder().decode([BoardReply].self, from: data) else { return nil }
        let board = BoardModel(host: { nil }, log: { _ in })
        board.canned = replies
        if let at = arguments.firstIndex(of: "--board-usage"), arguments.indices.contains(at + 1),
           let json = FileManager.default.contents(atPath: arguments[at + 1]) {
            board.cannedUsage = try? TokenReport.decode(String(decoding: json, as: UTF8.self))
        }
        _board = State(initialValue: board)
        _agents = State(initialValue: arguments.contains("--board-tokens") ? Agents(hosts: { [:] }, log: { _ in }) : nil)
        cards = arguments.contains("--board-cards")
        working = arguments.firstIndex(of: "--board-working").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        let open = arguments.firstIndex(of: "--board-open").flatMap { arguments.indices.contains($0 + 1) ? UInt32(arguments[$0 + 1]) : nil }
        _opening = State(initialValue: open.map { .boardTask($0) })
        let catchUp = arguments.firstIndex(of: "--board-catchup")
        catchUpFails = catchUp.map { arguments.indices.contains($0 + 1) && arguments[$0 + 1] == "fail" } ?? false
        if catchUp != nil {
            let (asked, fails) = (Asked(), catchUpFails)
            _catchUp = State(initialValue: CatchUpFeed { op in
                if case .list = op {
                    asked.lists += 1
                    if fails, asked.lists > 1 { throw CatchUpFeed.Offline() }
                }
                return try DebugReview.answer(op, from: replies)
            })
        }
    }

    var body: some View {
        if let catchUp {
            CatchUpView(feed: catchUp) { _ in }
                .task {
                    guard catchUpFails else { return }
                    try? await Task.sleep(for: .seconds(3))
                    await catchUp.refresh(force: true)
                }
        } else if cards {
            List {
                ForEach(board.forYou.filter(\.asks)) { task in
                    QuestionCard(task: task, answer: { _ = try? await board.ask($0) }, open: { _ in })
                }
            }
            .task { await board.refresh() }
        } else {
            BoardView(board: board, agents: agents, machines: { [] }, openSession: { _, _, _ in }, opening: $opening)

                .task {
                    guard let working else { return }
                    try? await Task.sleep(for: .seconds(1))
                    await board.busy(working) { try? await Task.sleep(for: .seconds(3600)) }
                }
        }
    }
}
#endif
