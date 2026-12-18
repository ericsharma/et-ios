import Foundation
import Security

/// What the Board widget shows (PLAN-board T6): the app writes it each
/// time it reads the Board; the widget only reads it.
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
    /// Deliveries waiting on you; Autopilot agents running (PLAN-autopilot).
    /// Optional: snapshots written before them still decode.
    var review: Int?
    var running: Int?

    static let widgetKind = "BoardForYou"
    /// Opens the Board (`AppModel.receive`).
    static let openURL = URL(string: "et://board")!

    // The snapshot lives in the Keychain group the app shares with its
    // extensions (`ETKeychainGroup`), not the App Group: the widget's bundle
    // id cannot get the App Group without the developer website.
    private static let service = "xyz.ericsharma.et.board"
    private static let account = "snapshot"

    /// `<team>.xyz.ericsharma.et`; nil in unsigned builds (no team prefix).
    private static var accessGroup: String? {
        guard let group = Bundle.main.infoDictionary?["ETKeychainGroup"] as? String,
              !group.hasPrefix("xyz.") else { return nil }
        return group
    }

    private static var query: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    static func load() -> BoardSnapshot? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(BoardSnapshot.self, from: data)
    }

    /// Writes it; false if nothing changed (no widget reload needed).
    @discardableResult
    func save() -> Bool {
        if let old = Self.load(), old.forYou == forYou, old.unread == unread, old.working == working, old.review == review, old.running == running,
           updated.timeIntervalSince(old.updated) < 15 * 60 {
            return false
        }
        guard let data = try? JSONEncoder().encode(self) else { return false }
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(Self.query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = Self.query
        add[kSecValueData as String] = data
        // Readable while the phone is locked: Lock Screen widgets.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
