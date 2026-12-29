import ETCore
@preconcurrency import SwiftTerm
import SwiftUI

/// Find (⌘F, plans/008) in what a window shows. The menu, a key or a button
/// asks; the view on top (select mode, Copilot, the page or the terminal)
/// gets it in its environment and shows the bar. The others get nil.
@MainActor @Observable
final class FindCommand {
    enum Ask { case open, next, previous }

    private(set) var isOpen = false
    /// Changes with each ask, also the same one again.
    private(set) var asks = 0
    private(set) var lastAsk = Ask.open

    /// Next and previous open the bar too.
    func ask(_ ask: Ask) {
        lastAsk = isOpen ? ask : .open
        isOpen = true
        asks += 1
    }

    func close() {
        isOpen = false
    }
}

extension EnvironmentValues {
    @Entry var findCommand: FindCommand? = nil
    /// The words a page marks (`ReadView`), with the block that has the
    /// current match.
    @Entry var findWords: FindWords? = nil
}

/// Find's words on a page, and which block has the current match.
struct FindWords: Equatable {
    var query: String
    /// The id of the block or turn with the current match.
    var current: String?
    /// The view this is for has it.
    var here = false

    /// For the block or turn `id`.
    func at(_ id: String) -> FindWords {
        var words = self
        words.here = current == id
        return words
    }

    /// The text with each match marked: brighter in the block of the
    /// current one.
    func mark(_ words: AttributedString) -> AttributedString {
        guard !query.isEmpty else { return words }
        var words = words
        var from = words.startIndex
        while from < words.endIndex,
              let range = words[from...].range(of: query, options: [.caseInsensitive, .diacriticInsensitive]), !range.isEmpty {
            words[range].backgroundColor = here ? Color.orange.opacity(0.8) : Color.yellow.opacity(0.35)
            from = range.upperBound
        }
        return words
    }

    func mark(_ text: String) -> AttributedString { mark(AttributedString(text)) }
}

/// The bar: the words, where the current match is ("3 of 12"), previous,
/// next and Done. Return goes to the next match, Esc closes it.
struct FindBar: View {
    let command: FindCommand
    @Binding var query: String
    let position: String
    let hasMatches: Bool
    /// true: the next match; false: the one before.
    let move: (Bool) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            field
            Text(position).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                .fixedSize()
            Button { move(false) } label: { Image(systemName: "chevron.up").frame(width: 28, height: 28) }
                .disabled(!hasMatches)
                .accessibilityLabel("Previous match")
            Button { move(true) } label: { Image(systemName: "chevron.down").frame(width: 28, height: 28) }
                .disabled(!hasMatches)
                .accessibilityLabel("Next match")
            Button("Done") { command.close() }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Theme.surface)
        .onChange(of: command.asks, initial: true) {
            switch command.lastAsk {
            case .open: focused = true
            case .next: move(true)
            case .previous: move(false)
            }
        }
    }

    private var field: some View {
        let field = TextField("Find", text: $query)
            .textFieldStyle(.plain)
            .autocorrectionDisabled()
            .focused($focused)
            .onSubmit {
                move(true)
                focused = true
            }
            .onKeyPress(.escape) {
                command.close()
                return .handled
            }
        #if os(iOS)
        return field
            .textInputAutocapitalization(.never)
            .submitLabel(.search)
        #else
        return field
        #endif
    }
}

/// Find in a terminal: SwiftTerm's own search of its scrollback and screen.
/// The match is selected and scrolled to; it starts at the newest.
struct TerminalFind: View {
    let command: FindCommand
    let view: TerminalView
    @State private var query = ""
    @State private var position = ""
    @State private var total = 0
    /// SwiftTerm counts this many at most.
    private static let limit = 1000

    var body: some View {
        FindBar(command: command, query: $query, position: position, hasMatches: total > 0, move: move)
            .task(id: query) {
                // Each letter typed: a search of the whole scrollback.
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                view.clearSearch()
                guard !query.isEmpty else {
                    position = ""
                    total = 0
                    return
                }
                view.findPrevious(query)
                count()
            }
            .onDisappear { view.clearSearch() }
    }

    private func move(_ next: Bool) {
        guard !query.isEmpty else { return }
        if next { view.findNext(query) } else { view.findPrevious(query) }
        count()
    }

    private func count() {
        let (index, all) = view.searchMatchSummary(query, limit: Self.limit)
        total = all
        position = all == 0 ? "No matches" : "\(max(index, 1)) of \(all)\(all >= Self.limit ? "+" : "")"
    }
}
