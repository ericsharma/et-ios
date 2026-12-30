import ETCore
import SwiftUI

// Friction marks (PLAN-logbook-v2 B5): on cards, on turns, and in a strip
// beside the transcript's scroll bar.

/// How a §4.3 signal kind looks.
struct LogbookSignalKind {
    let name: String
    let symbol: String
    let color: Color

    init(_ kind: String) {
        (name, symbol, color) = switch kind {
        case "interrupt": ("Interrupted", "bolt.fill", .orange)
        case "denied": ("Tool denied", "hand.raised.fill", .orange)
        case "correction": ("Corrected", "arrow.uturn.backward", .orange)
        case "tool-error": ("Tool failed", "xmark.octagon", .red)
        case "repeat-error": ("Failed again and again", "arrow.triangle.2.circlepath", .red)
        case "asked-needlessly": ("Asked instead of doing", "questionmark.bubble", .yellow)
        case "compact": ("Compacted", "rectangle.compress.vertical", .secondary)
        default: (kind, "exclamationmark.circle", .secondary)
        }
    }

    /// The owner's own friction first, then tool failures, then the rest.
    static let order = ["interrupt", "denied", "correction", "asked-needlessly", "repeat-error", "tool-error", "compact"]
}

/// A symbol and count per kind ("⚡2 ✋1 ⊗5"); nothing without friction.
/// A Board task to make from the Logbook's friction (plans/009 step 5):
/// what the sheet starts with.
struct LogbookTaskDraft: Identifiable {
    let id = UUID()
    var title: String
    var body: String
    var project: String

    /// A finding of the meta run, with its evidence.
    @MainActor init(finding: MetaRun.Finding, logbook: Logbook) {
        let sessions = finding.evidence.map { LogbookKey(id: $0.key).flatMap(logbook.session) }
        let evidence = zip(finding.evidence, sessions).map { item, session in
            FrictionTask.Evidence(machine: session?.key.machine ?? String(item.key.prefix { $0 != "/" }),
                                  session: session.flatMap { $0.mmSession.isEmpty ? nil : $0.mmSession }, excerpt: item.excerpt)
        }
        let kind = LogbookSignalKind(finding.kind).name
        title = finding.title
        body = FrictionTask.body(summary: "\(kind), \(finding.count) time\(finding.count == 1 ? "" : "s") in \(finding.sessions) session\(finding.sessions == 1 ? "" : "s")",
                                 evidence: evidence)
        project = Self.mostCommon(sessions.compactMap { FrictionTask.project(repo: $0?.repo) }) ?? ""
    }

    /// A turn with friction marks.
    @MainActor init(signals: [LogbookSignal], session: LogbookSession?, key: LogbookKey) {
        let kinds = LogbookSignalKind.order.filter { kind in signals.contains { $0.kind == kind } }.map { LogbookSignalKind($0).name }
        let names = kinds.isEmpty ? "Friction" : kinds.joined(separator: ", ")
        let mm = session.flatMap { $0.mmSession.isEmpty ? nil : $0.mmSession }
        title = FrictionTask.oneLine("\(names): \(signals.first?.excerpt ?? "")", max: 90)
        body = FrictionTask.body(summary: "\(names) in one turn of \(session?.label ?? key.id)",
                                 evidence: signals.map { FrictionTask.Evidence(machine: key.machine, session: mm, excerpt: $0.excerpt) })
        project = FrictionTask.project(repo: session?.repo) ?? ""
    }

    private static func mostCommon(_ names: [String]) -> String? {
        Dictionary(grouping: names, by: { $0 }).max { $0.value.count < $1.value.count }?.key
    }
}

/// Create Board Task…: the draft to edit, added through the Board's
/// machine; then the task's page opens (et://board/task/N, plans/003).
struct LogbookTaskSheet: View {
    @State var draft: LogbookTaskDraft
    let logbook: Logbook
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var adding = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $draft.title)
                Section("Details") {
                    TextEditor(text: $draft.body)
                        .font(.callout)
                        .frame(minHeight: 160)
                }
                TextField("Project (a repository's folder name)", text: $draft.project)
                    .autocorrectionDisabled()
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New Board Task")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(adding ? "Adding…" : "Add") { Task { await add() } }
                        .disabled(adding || ReplyDraft.outgoing(draft.title).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 420)
        #endif
    }

    private func add() async {
        adding = true
        defer { adding = false }
        do {
            let project = ReplyDraft.outgoing(draft.project)
            let id = try await logbook.addTask(title: ReplyDraft.outgoing(draft.title), body: draft.body,
                                               project: project.isEmpty ? nil : project)
            dismiss()
            if let id { openURL(AppRoute.boardTask(id).url) } else { logbook.notice = "Added to the Board" }
        } catch {
            self.error = Logbook.describe(error)
        }
    }
}

struct LogbookFrictionMarks: View {
    let friction: [String: Int]

    var body: some View {
        let kinds = friction.filter { $0.value > 0 }.sorted {
            (LogbookSignalKind.order.firstIndex(of: $0.key) ?? 99, $0.key) < (LogbookSignalKind.order.firstIndex(of: $1.key) ?? 99, $1.key)
        }
        if !kinds.isEmpty {
            HStack(spacing: 6) {
                ForEach(kinds, id: \.key) { kind, count in
                    let look = LogbookSignalKind(kind)
                    HStack(spacing: 1) {
                        Image(systemName: look.symbol)
                        Text("\(count)").monospacedDigit()
                    }
                    .foregroundStyle(look.color)
                    .help("\(count) × \(look.name.lowercased())")
                }
            }
        }
    }
}

/// Beside the scroll bar: a tick per loaded turn with friction, at its
/// place among the turns. A click jumps to the turn.
struct LogbookFrictionStrip: View {
    let turns: [String]
    let signals: [LogbookSignal]
    let jump: (String) -> Void

    var body: some View {
        let index = Dictionary(turns.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let marked = Dictionary(grouping: signals.filter { index[$0.turn] != nil }, by: \.turn)
        if !marked.isEmpty {
            GeometryReader { geo in
                ForEach(Array(marked.keys), id: \.self) { turn in
                    let list = marked[turn] ?? []
                    let first = LogbookSignalKind.order.first { kind in list.contains { $0.kind == kind } } ?? list[0].kind
                    let y = turns.count > 1 ? CGFloat(index[turn]!) / CGFloat(turns.count - 1) : 0
                    Capsule()
                        .fill(LogbookSignalKind(first).color)
                        .frame(width: 6, height: 10)
                        .frame(width: 14, height: 16)
                        .contentShape(Rectangle())
                        .position(x: 7, y: 8 + y * max(geo.size.height - 16, 0))
                        .onTapGesture { jump(turn) }
                        .help(list.map { LogbookSignalKind($0.kind).name + ": " + $0.excerpt }.joined(separator: "\n"))
                }
            }
            .frame(width: 14)
            .padding(.vertical, 4)
            .padding(.trailing, 12)
        }
    }
}
