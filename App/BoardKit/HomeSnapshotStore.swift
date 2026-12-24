import ETCore
import Foundation
import Security
import WidgetKit

/// Where the app leaves the `HomeSnapshot` for the widget.
extension HomeSnapshot {
    /// The name of the first widget, which had only the Board's tasks: a
    /// widget that is on a Home Screen already must keep it.
    static let widgetKind = "BoardForYou"

    // The snapshot lives in the Keychain group the app shares with its
    // extensions (`ETKeychainGroup`), not the App Group: the widget's bundle
    // id cannot get the App Group without the developer website.
    private static let service = "xyz.ericsharma.et.home"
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

    static func load() -> HomeSnapshot? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(HomeSnapshot.self, from: data)
    }

    /// What the widget has now.
    @MainActor private static var shown: HomeSnapshot?

    /// Gives it to the widget if it is news; when the owner leaves the app,
    /// also for its time alone.
    @MainActor func publish(leaving: Bool) {
        if let old = Self.shown ?? Self.load(), !(leaving ? updated > old.updated : isNews(after: old)) {
            Self.shown = old
            return
        }
        guard write() else { return }
        Self.shown = self
        WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
    }

    private func write() -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        let status = SecItemUpdate(Self.query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        // The first widget's: only the Board's tasks.
        var old = Self.query
        old[kSecAttrService as String] = "xyz.ericsharma.et.board"
        SecItemDelete(old as CFDictionary)
        var add = Self.query
        add[kSecValueData as String] = data
        // Readable while the phone is locked: Lock Screen widgets.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
