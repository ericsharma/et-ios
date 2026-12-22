import Foundation
import Testing
@testable import ETCore

@Suite struct MarkdownTests {
    /// "depth marker kind: text", one string per block.
    private func outline(_ text: String) -> [String] {
        Markdown.blocks(text).map { block in
            let kind = switch block.kind {
            case .text(let words): "text: " + String(words.characters)
            case .heading(let level, let words): "h\(level): " + String(words.characters)
            case .code(let code, let language): "code(\(language ?? "-")): " + code
            case .table(let rows): "table: " + rows.map { $0.map { String($0.characters) }.joined(separator: "|") }.joined(separator: " / ")
            case .rule: "rule"
            }
            return "\(block.depth)\(block.marker ?? "")\(block.quoted ? ">" : "") " + kind
        }
    }

    @Test func headingsAndLines() {
        #expect(outline("## Result\n**State:** done\n**Next:** run it\n\nA second part.") == [
            "0 h2: Result", "0 text: State: done\nNext: run it", "0 text: A second part.",
        ])
        #expect(outline("One\n\n---\n\nTwo") == ["0 text: One", "0 rule", "0 text: Two"])
    }

    @Test func listsWithCodeInside() {
        let text = """
        1. Open the file.
        2. Run this:

           ```sh
           cd ~/etd
             make
           ```

           Then wait.
        3. Look:
           - it is green
           - or not
        """
        #expect(outline(text) == [
            "11. text: Open the file.", "12. text: Run this:", "1 code(sh): cd ~/etd\n  make", "1 text: Then wait.",
            "13. text: Look:", "2• text: it is green", "2• text: or not",
        ])
        #expect(outline("5. five\n6. six") == ["15. text: five", "16. text: six"])
    }

    @Test func tables() {
        #expect(outline("| Where | State |\n|---|---|\n| trigkey | **0.0.37** |\n| | waits |") == [
            "0 table: Where|State / trigkey|0.0.37 / |waits",
        ])
    }

    @Test func plainThingsSurvive() {
        #expect(outline("Use `etd send <path> <machine>` or a<b.") == ["0 text: Use etd send <path> <machine> or a<b."])
        #expect(outline("Type <name> here.") == ["0 text: Type <name> here."])
        #expect(outline("> quoted\n\nafter") == ["0> text: quoted", "0 text: after"])
        #expect(outline("```\nnot closed\n") == ["0 code(-): not closed"])
        #expect(outline("") == [])
        #expect(outline("2 * 3 * 4 = 24, snake_case_name") == ["0 text: 2 * 3 * 4 = 24, snake_case_name"])
    }

    @Test func addressesOpen() {
        guard case .text(let words) = Markdown.blocks("See https://example.com/a?b=c, then [this](https://x.y).")[0].kind else { return #expect(Bool(false)) }
        #expect(words.runs.compactMap(\.link).map(\.absoluteString) == ["https://example.com/a?b=c", "https://x.y"])
    }
}

@Suite struct AgentScreenTests {
    @Test func menus() {
        let ask = [" Do you want to proceed?", " ❯ 1. Yes", "   2. Yes, and don't ask again", "   3. No", "", " Esc to cancel"]
        #expect(AgentScreen.showsMenu(ask))
        #expect(AgentScreen.showsMenu(["│ Do you want to make this edit?  │", "│ ❯ 1. Yes │", "│   2. No │"]))
        #expect(AgentScreen.showsMenu([" ❯ 3. No", "   2. Yes"]))
        // The owner's own prompt, and an agent's list.
        #expect(!AgentScreen.showsMenu(["❯ 1. do this", "  2. then that", "", "● Done."]))
        #expect(!AgentScreen.showsMenu(["● Steps:", "  1. Open it", "  2. Run it", "────────────", "❯ ", "────────────"]))
        #expect(!AgentScreen.showsMenu([]))
    }
}

@Suite struct PromptTextTests {
    @Test func whoWroteIt() {
        #expect(PromptText("fix it\n") == .owner("fix it"))
        #expect(PromptText("<system-reminder>\nx\n</system-reminder>\nfix it") == .owner("fix it"))
        #expect(PromptText("Read this <pasted_content id=\"a1\">\nlog\n</pasted_content id=\"a1\">") == .owner("Read this \nlog"))
        #expect(PromptText("<task-notification>\n<task-id>b1</task-id>\n<summary>Background command \"Build\" completed</summary>\n</task-notification>")
            == .note("Background command \"Build\" completed"))
        #expect(PromptText("<system-reminder>only</system-reminder>") == .note("A message from the system"))
    }
}
