import Testing
@testable import ETCore

/// A composed message through the writer of an attachment, as the compose
/// sheet, an agent's page and the Copilot send it (Board #343).
@MainActor @Suite struct ComposedSendTests {
    struct Broken: Error {}

    /// The terminal's side: what it took, and a write that fails or waits.
    @MainActor final class Terminal {
        var took: [String] = []
        var failsAt: Int?
        private var writes = 0
        private var gate: CheckedContinuation<Void, Never>?
        var holds = false
        var isWriting: Bool { gate != nil }

        func write(_ bytes: [UInt8]) async throws {
            writes += 1
            let number = writes
            if holds { await withCheckedContinuation { gate = $0 } }
            if number == failsAt { throw Broken() }
            took.append(String(decoding: bytes, as: UTF8.self))
        }

        func letGo() {
            holds = false
            gate?.resume()
            gate = nil
        }
    }

    /// One field over one attachment.
    @MainActor final class Composer {
        var field = MessageField()
        private(set) var sends = 0

        func send(over input: SessionInput) -> Task<Void, Never>? {
            field.begin().map { deliver($0 + "\r", over: input) }
        }

        func sendAgain(over input: SessionInput) -> Task<Void, Never>? {
            field.beginAgain().map { deliver($0.text + ($0.unsure ? "" : "\r"), over: input) }
        }

        private func deliver(_ text: String, over input: SessionInput) -> Task<Void, Never> {
            sends += 1
            return Task { field.end(await input.send(Array(text.utf8))) }
        }
    }

    private func until(_ done: () -> Bool) async {
        for _ in 0..<10_000 where !done() { await Task.yield() }
        #expect(done())
    }

    @Test func aDelayedAttachThatFailsKeepsTheText() async {
        // The input is there at once; the attach takes a while and fails.
        let input = SessionInput(), composer = Composer(), terminal = Terminal()
        composer.field.text = "A long message"
        let send = composer.send(over: input)
        await until { composer.field.sending != nil }
        for _ in 0..<50 { await Task.yield() }
        #expect(composer.field.text == "A long message")
        #expect(composer.field.unsent == nil)

        input.close()
        await send?.value
        #expect(composer.field == { var field = MessageField(); field.keep(.init(text: "A long message", unsure: false)); return field }())
        // A writer that comes too late writes nothing.
        await input.run(terminal.write)
        #expect(terminal.took.isEmpty)

        // The owner tries again over the next attachment: all of it, with Enter.
        let next = SessionInput()
        let again = composer.sendAgain(over: next)
        let writer = Task { await next.run(terminal.write) }
        await again?.value
        #expect(terminal.took == ["A long message\r"])
        #expect(composer.field == MessageField())
        next.close()
        await writer.value
    }

    @Test func aWriteThatThrowsIsUnsureAndNothingGoesByItself() async {
        let input = SessionInput(), composer = Composer(), terminal = Terminal()
        terminal.failsAt = 2
        input.type(Array("k".utf8))
        composer.field.text = "Deploy it"
        let send = composer.send(over: input)
        let writer = Task { await input.run(terminal.write) }
        await send?.value
        await writer.value
        #expect(composer.field.text == "Deploy it")
        #expect(composer.field.unsent == .init(text: "Deploy it", unsure: true))
        #expect(terminal.took == ["k"])
        #expect(composer.sends == 1)

        // Not attached: still nobody knows if the first one arrived.
        await composer.sendAgain(over: input)?.value
        #expect(composer.field.unsent == .init(text: "Deploy it", unsure: true))

        // Again, over the next attachment: no Enter.
        let next = SessionInput()
        let again = composer.sendAgain(over: next)
        let nextWriter = Task { await next.run(terminal.write) }
        await again?.value
        #expect(terminal.took == ["k", "Deploy it"])
        #expect(composer.field == MessageField())
        next.close()
        await nextWriter.value
    }

    @Test func newerTypingStaysAfterASuccessfulWrite() async {
        let input = SessionInput(), composer = Composer(), terminal = Terminal()
        terminal.holds = true
        let writer = Task { await input.run(terminal.write) }
        composer.field.text = "First"
        let send = composer.send(over: input)
        await until { terminal.isWriting }
        composer.field.text = "First, and a second thought"
        // A second tap meanwhile sends nothing.
        #expect(composer.send(over: input) == nil)
        terminal.letGo()
        await send?.value
        #expect(terminal.took == ["First\r"])
        #expect(composer.field == MessageField("First, and a second thought"))
        input.close()
        await writer.value
    }

    @Test func typingDuringASendThatFailsKeepsBoth() async {
        let input = SessionInput(), composer = Composer()
        composer.field.text = "First"
        let send = composer.send(over: input)
        composer.field.text = "Something else"
        input.close()
        await send?.value
        #expect(composer.field.text == "Something else")
        #expect(composer.field.unsent == .init(text: "First", unsure: false))
        // The other text stays when the first one goes.
        let next = SessionInput(), terminal = Terminal()
        let writer = Task { await next.run(terminal.write) }
        await composer.sendAgain(over: next)?.value
        #expect(terminal.took == ["First\r"])
        #expect(composer.field == MessageField("Something else"))
        next.close()
        await writer.value
    }

    @Test func aDetachDuringTheWriteWaitsForItsResult() async {
        // Left the session: what is being written still says how it went;
        // what waits behind it is not written.
        for fails in [false, true] {
            let input = SessionInput(), composer = Composer(), behind = Composer(), terminal = Terminal()
            terminal.holds = true
            terminal.failsAt = fails ? 1 : nil
            let writer = Task { await input.run(terminal.write) }
            composer.field.text = "One"
            let send = composer.send(over: input)
            await until { terminal.isWriting }
            behind.field.text = "Two"
            let second = behind.send(over: input)
            for _ in 0..<50 { await Task.yield() }
            input.close()
            await second?.value
            #expect(behind.field.unsent == .init(text: "Two", unsure: false))
            #expect(composer.field.sending == "One")
            terminal.letGo()
            await send?.value
            await writer.value
            #expect(composer.field.unsent == (fails ? .init(text: "One", unsure: true) : nil))
            #expect(terminal.took == (fails ? [] : ["One\r"]))
        }
    }

    @Test func keysAndMessagesStayInOrder() async {
        let input = SessionInput(), terminal = Terminal()
        input.type(Array("a".utf8))
        async let sent = input.send(Array("message\r".utf8))
        await Task.yield()
        input.type(Array("b".utf8))
        let writer = Task { await input.run(terminal.write) }
        #expect(await sent == .sent)
        await until { terminal.took.count == 3 }
        #expect(terminal.took == ["a", "message\r", "b"])
        input.close()
        await writer.value
        #expect(await input.send([1]) == .notSent)
    }

    @Test func aMessageOfAClosedFieldGoesToThePage() {
        var page = MessageField()
        page.keep(.init(text: "From the sheet", unsure: false))
        #expect(page.text == "From the sheet")
        var other = MessageField("Mine")
        other.keep(.init(text: "From the sheet", unsure: true))
        #expect(other.text == "Mine")
        #expect(other.unsent?.text == "From the sheet")
        other.forget()
        #expect(other == MessageField("Mine"))
        #expect(MessageField().begin == nil)
    }
}

private extension MessageField {
    /// What a send of an untouched copy would take.
    var begin: String? {
        var copy = self
        return copy.begin()
    }
}
