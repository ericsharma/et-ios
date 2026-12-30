import Foundation

/// How to take back one applied change of a meta run on one machine
/// (plans/009 step 4): etd lists it in that run only, so the app keeps it,
/// and Undo still works after a newer run replaced that one.
public struct AppliedUndo: Codable, Equatable, Sendable, Identifiable {
    public var runId: String
    public var finding: String
    public var proposal: String
    /// The finding's title.
    public var title: String
    public var machine: String
    public var path: String
    /// The file now, with the change.
    public var base: String
    /// The file without the change.
    public var content: String
    public var appliedAt: Date

    public init(runId: String, finding: String, proposal: String, title: String, machine: String, path: String,
                base: String, content: String, appliedAt: Date) {
        self.runId = runId
        self.finding = finding
        self.proposal = proposal
        self.title = title
        self.machine = machine
        self.path = path
        self.base = base
        self.content = content
        self.appliedAt = appliedAt
    }

    public var id: String { [runId, change].joined(separator: "|") }
    /// The same change in any run.
    public var change: String { [finding, proposal, machine, path].joined(separator: "|") }
}

/// The newest `limit` undo records, oldest first.
public struct AppliedUndos: Codable, Equatable, Sendable {
    public private(set) var items: [AppliedUndo] = []
    public static let limit = 50

    public init(_ items: [AppliedUndo] = []) {
        for item in items { keep(item) }
    }

    /// Keeps it, in place of an older record of the same change (the newer
    /// run's base is the file as it is now).
    public mutating func keep(_ undo: AppliedUndo) {
        if let old = items.firstIndex(where: { $0.change == undo.change }) {
            guard items[old] != undo else { return }
            items.remove(at: old)
        }
        items.append(undo)
        if items.count > Self.limit { items.removeFirst(items.count - Self.limit) }
    }

    /// Undone, or no longer to offer.
    public mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
    }

    /// The records of runs before `run`, newest first, except changes the
    /// current run can undo itself (`current`: their `change` keys).
    public func earlier(than run: String?, current: Set<String>) -> [AppliedUndo] {
        items.filter { $0.runId != run && !current.contains($0.change) }.reversed()
    }
}
