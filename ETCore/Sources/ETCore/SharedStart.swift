import Foundation

/// A start that all its callers share: the app's one iroh endpoint
/// (IrohLink). One run at a time, and a run that worked is kept. A run that
/// failed is forgotten by the caller that sees it fail, so the next caller
/// starts again (Board #185). Else a failed start at launch gave its old
/// error to the first connect, and only the connect after that started the
/// endpoint again.
public final class SharedStart<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Value, any Error>?
    private let run: @Sendable () async throws -> Value

    public init(_ run: @escaping @Sendable () async throws -> Value) {
        self.run = run
    }

    /// The value of the run that works or runs now; a new run if there is none.
    public func value() async throws -> Value {
        let current = lock.withLock {
            if let task { return task }
            let task = Task { [run] in try await run() }
            self.task = task
            return task
        }
        do {
            return try await current.value
        } catch {
            // Not a newer run that started meanwhile.
            lock.withLock { if task == current { task = nil } }
            throw error
        }
    }
}
