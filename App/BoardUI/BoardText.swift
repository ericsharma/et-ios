import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A Board text (task body, note, message, delivery): Markdown inline
/// (`code`, **bold**, links), and each fenced ``` block as its own box
/// with a Copy button, so steps for the owner paste as written.
struct BoardText: View {
    let text: String

    var body: some View {
        let blocks = BoardBlock.parse(text)
        if blocks.count == 1, case .prose(let prose) = blocks[0] {
            Text(Self.markdown(prose)).textSelection(.enabled)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .prose(let prose): Text(Self.markdown(prose)).textSelection(.enabled)
                    case .code(let code): CodeBox(code: code)
                    }
                }
            }
        }
    }

    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// The whole text of a change that waits for Confirm (`BoardConfirm.text`),
/// to read before Confirm. Plain, not Markdown: a link shows where it goes,
/// and nothing hides. A long one opens with "Show all".
struct ConfirmText: View {
    let text: String
    @State private var all = false

    private var long: Bool { text.count > 400 || text.split(separator: "\n", omittingEmptySubsequences: false).count > 8 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: text).font(.callout).lineLimit(all || !long ? nil : 8)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            if long {
                // Borderless: in a List row it takes only its own taps.
                Button(all ? "Show less" : "Show all \(text.count) characters") { all.toggle() }
                    .font(.caption).buttonStyle(.borderless)
            }
        }
    }
}

enum BoardBlock: Equatable {
    case prose(String)
    case code(String)

    /// Splits at ``` fences; a fence may be indented (inside a numbered
    /// step) and its block loses that indent. An unclosed fence runs to
    /// the end.
    static func parse(_ text: String) -> [BoardBlock] {
        var blocks: [BoardBlock] = []
        var prose: [Substring] = []
        var code: [Substring]?
        var indent = 0
        func flushProse() {
            let joined = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty { blocks.append(.prose(joined)) }
            prose = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    flushProse()
                    indent = line.count - trimmed.count
                    code = []
                }
            } else if code != nil {
                let lead = line.prefix(indent).allSatisfy { $0 == " " || $0 == "\t" } ? indent : 0
                code?.append(line.dropFirst(lead))
            } else {
                prose.append(line)
            }
        }
        if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) }
        flushProse()
        return blocks
    }
}

/// A command block: monospaced, selectable, one tap copies it whole.
struct CodeBox: View {
    let code: String
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(code)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Clipboard.copy(code)
                copied = true
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Copy")
        }
        .padding(8)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 8))
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

enum Clipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

extension View {
    /// Long-press (right-click on the Mac) → Copy, for rows that open
    /// something on tap.
    func copyMenu(_ text: @autoclosure @escaping () -> String) -> some View {
        contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { Clipboard.copy(text()) }
        }
    }
}
