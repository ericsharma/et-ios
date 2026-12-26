/// What became of a composed message (Board #343).
public enum SendResult: Equatable, Sendable {
    /// The terminal's stream took it.
    case sent
    /// Not a byte of it was written.
    case notSent
    /// Its write broke off: the session can have it, or not.
    case unsure
}

/// What goes to one attachment of a session, in order: keys, and composed
/// messages whose sender waits for the result. It is there before the
/// attachment, so what comes meanwhile waits in it.
@MainActor
public final class SessionInput {
    private struct Item {
        let bytes: [UInt8]
        /// nil: keys.
        let done: CheckedContinuation<SendResult, Never>?
    }

    private var waiting: [Item] = []
    private var isClosed = false
    /// `run` waits for the next item.
    private var wake: CheckedContinuation<Void, Never>?

    public init() {}

    /// Keys. After `close` they go nowhere.
    public func type(_ keys: [UInt8]) {
        add(Item(bytes: keys, done: nil))
    }

    /// Returns when the message is written, or will not be.
    public func send(_ message: [UInt8]) async -> SendResult {
        await withCheckedContinuation { add(Item(bytes: message, done: $0)) }
    }

    /// Writes one item after the other, until `close` or a write that fails.
    public func run(_ write: ([UInt8]) async throws -> Void) async {
        while !isClosed {
            guard !waiting.isEmpty else {
                await withCheckedContinuation { wake = $0 }
                continue
            }
            let item = waiting.removeFirst()
            do {
                try await write(item.bytes)
                item.done?.resume(returning: .sent)
            } catch {
                item.done?.resume(returning: .unsure)
                close()
            }
        }
    }

    /// The attach failed, the session was left, or its stream ended. Nothing
    /// more is written. A write that runs now still says how it went.
    public func close() {
        isClosed = true
        for item in waiting { item.done?.resume(returning: .notSent) }
        waiting = []
        wakeUp()
    }

    private func add(_ item: Item) {
        guard !isClosed else {
            item.done?.resume(returning: .notSent)
            return
        }
        waiting.append(item)
        wakeUp()
    }

    private func wakeUp() {
        wake?.resume()
        wake = nil
    }
}
