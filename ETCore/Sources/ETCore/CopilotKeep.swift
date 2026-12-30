import Foundation

/// The Copilot's words for each session, kept on the device (plans/007,
/// plans/002): the instruction in its box, and a draft that did not reach the
/// session yet. A dropped connection, a relaunch or another session in
/// between loses neither.
public struct CopilotKeep: Codable, Equatable, Sendable {
    public struct Words: Codable, Equatable, Sendable {
        public var instruction = ""
        /// The drafted message, until the session has it or it is discarded.
        public var draft: String?

        public init(instruction: String = "", draft: String? = nil) {
            self.instruction = instruction
            self.draft = draft
        }

        var isEmpty: Bool { instruction.isEmpty && draft == nil }
    }

    /// By session ("machine/session").
    private var words: [String: Words] = [:]
    /// The sessions, the last changed last: over `limit`, the first go.
    private var order: [String] = []

    public static let limit = 50

    public init() {}

    public func words(of session: String) -> Words {
        words[session] ?? Words()
    }

    public mutating func setInstruction(_ text: String, of session: String) {
        change(session) { $0.instruction = text }
    }

    /// nil or only spaces: no draft.
    public mutating func setDraft(_ text: String?, of session: String) {
        change(session) { $0.draft = text.flatMap { ReplyDraft.outgoing($0).isEmpty ? nil : $0 } }
    }

    /// A send of `sent` ended: the draft goes when the session took it and
    /// the owner did not change it meanwhile (ReplyDraft.after).
    public mutating func sent(_ sent: String, ok: Bool, of session: String) {
        guard let now = words[session]?.draft else { return }
        setDraft(ReplyDraft.after(sending: sent, ok: ok, now: now), of: session)
    }

    private mutating func change(_ session: String, _ body: (inout Words) -> Void) {
        var entry = words(of: session)
        body(&entry)
        guard entry != words[session] ?? Words() else { return }
        order.removeAll { $0 == session }
        if entry.isEmpty {
            words[session] = nil
            return
        }
        words[session] = entry
        order.append(session)
        while order.count > Self.limit { words[order.removeFirst()] = nil }
    }
}
