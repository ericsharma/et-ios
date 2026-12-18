import Foundation

/// What the Board widget shows (PLAN-board T6): the app writes it to the
/// App Group each time it reads the Board; the widget only reads it.
struct BoardSnapshot: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable, Identifiable {
        var id: UInt32
        var title: String
        var project: String
    }

    var updated: Date
    /// Open tasks for you, as the Board lists them.
    var forYou: [Item]
    var unread: Int
    /// Agents in the `working` state.
    var working: Int

    static let widgetKind = "BoardForYou"
    /// Opens the Board (`AppModel.receive`).
    static let openURL = URL(string: "et://board")!

    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.xyz.ericsharma.et")?
            .appendingPathComponent("board/snapshot.json")
    }

    static func load() -> BoardSnapshot? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(BoardSnapshot.self, from: data)
    }

    /// Writes it; false if nothing changed (no widget reload needed).
    @discardableResult
    func save() -> Bool {
        guard let file = Self.file else { return false }
        if let old = Self.load(), old.forYou == forYou, old.unread == unread, old.working == working,
           updated.timeIntervalSince(old.updated) < 15 * 60 {
            return false
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(self) else { return false }
        return (try? data.write(to: file, options: .atomic)) != nil
    }
}
