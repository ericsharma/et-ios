import ETCore
import Foundation
import Testing

/// The Read page over a transcript that changes under it (Board #345).
@MainActor @Suite struct ReadPageTests {
    private static let prompt = #"{"id":"u","prompt":"Name the file"}"#

    /// A message, which the agent can write again under its id.
    private static func answer(_ text: String, id: String = "r", after parent: String = "u") -> String {
        #"{"id":"\#(id)","parent":"\#(parent)","text":"\#(text)"}"#
    }

    private func page(_ archive: SimulatedArchive, agent: String) async -> ReadPage {
        let page = ReadPage(LogbookTranscript(key: LogbookKey(machine: "m", sessionId: "s"), agent: agent, tail: 512 * 1024, wantsPrompt: false,
                                              readers: TestReaders.make, archive: { archive }, log: { _ in }))
        page.transcript.start(size: await archive.size)
        return page
    }

    /// As `.task(id: read.version)` does: builds when the version changes,
    /// and only then. How often it built.
    private func draw(_ page: ReadPage, drawn: inout [Int]?, until done: (ReadPage) -> Bool) async throws -> Int {
        let deadline = Date.now.addingTimeInterval(10)
        var builds = 0
        while Date.now < deadline {
            if page.version != drawn {
                drawn = page.version
                await page.build()
                builds += 1
            } else if done(page) {
                break
            }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(done(page), "the page did not follow")
        return builds
    }

    private func shown(_ page: ReadPage) -> [[MarkdownBlock]] {
        (page.turns.last?.items ?? []).compactMap { if case .text(let blocks) = $0.kind { blocks } else { nil } }
    }

    private func expect(_ page: ReadPage, says text: String) {
        #expect(shown(page) == [Markdown.blocks(text)])
        #expect(page.turns.last?.last == text)
        #expect(page.lastReply == text)
    }

    @Test(arguments: ["final", "revised, and **longer** than it was"])
    func anAnswerWrittenAnewIsDrawnAnew(_ revised: String) async throws {
        let archive = SimulatedArchive([Self.prompt, Self.answer("draft")])
        let page = await page(archive, agent: "tree")
        var drawn: [Int]?
        _ = try await draw(page, drawn: &drawn) { $0.lastReply != nil }
        expect(page, says: "draft")
        await archive.append(Self.answer(revised))
        _ = try await draw(page, drawn: &drawn) { $0.lastReply == revised }
        expect(page, says: revised)
        #expect(page.turns.count == 1)
    }

    /// The answer before it, and a text whose id comes back later.
    @Test func onlyTheTextThatChangedIsNew() async throws {
        let archive = SimulatedArchive([Self.prompt, Self.answer("One", id: "a"), Self.answer("draft", after: "a")])
        let page = await page(archive, agent: "tree")
        var drawn: [Int]?
        _ = try await draw(page, drawn: &drawn) { $0.lastReply != nil }
        await archive.append(Self.answer("final", after: "a"))
        _ = try await draw(page, drawn: &drawn) { $0.turns.last?.last == "final" }
        #expect(shown(page) == [Markdown.blocks("One"), Markdown.blocks("final")])
        #expect(page.lastReply == "One\n\nfinal")
    }

    /// The same message again, and a line that says nothing.
    @Test func anUnchangedTranscriptIsNotDrawnAgain() async throws {
        let archive = SimulatedArchive([Self.prompt, Self.answer("draft")])
        let page = await page(archive, agent: "tree")
        var drawn: [Int]?
        _ = try await draw(page, drawn: &drawn) { $0.lastReply != nil }
        let before = page.turns, version = page.version
        await archive.append(Self.answer("draft"))
        await archive.append(#"{"type":"info","content":"nothing"}"#)
        try await Task.sleep(for: .milliseconds(100))
        #expect(page.version == version)
        #expect(try await draw(page, drawn: &drawn) { _ in true } == 0)
        #expect(page.turns == before)
        // It still follows.
        await archive.append(Self.answer("final"))
        _ = try await draw(page, drawn: &drawn) { $0.lastReply == "final" }
        expect(page, says: "final")
    }

    /// A call right after a finished one only makes the last tools part
    /// longer (Board #190).
    @Test func aToolThatStartsOrEndsIsDrawn() async throws {
        func line(_ type: String, _ content: String) -> String {
            #"{"type":"\#(type)","uuid":"\#(UUID().uuidString)","message":{"content":\#(content)}}"#
        }
        func use(_ id: String) -> String { line("assistant", #"[{"type":"tool_use","id":"\#(id)","name":"Bash","input":{"command":"ls"}}]"#) }
        func result(_ id: String) -> String { line("user", #"[{"type":"tool_result","tool_use_id":"\#(id)","content":"ok"}]"#) }
        func outputs(_ page: ReadPage) -> [String?] {
            guard case .tools(let tools) = page.turns.last?.items.last?.kind else { return [] }
            return tools.map(\.output)
        }
        let archive = SimulatedArchive([line("user", #""build it""#), use("x"), result("x")])
        let page = await page(archive, agent: "claude")
        var drawn: [Int]?
        _ = try await draw(page, drawn: &drawn) { outputs($0) == ["ok"] }
        await archive.append(use("y"))
        _ = try await draw(page, drawn: &drawn) { outputs($0) == ["ok", nil] }
        await archive.append(result("y"))
        _ = try await draw(page, drawn: &drawn) { outputs($0) == ["ok", "ok"] }
    }
}
