import Foundation

/// How a member of the etd network is reached, in a line (plans/007):
/// the path of this device's connection to it, and the relays it named.
public enum NetworkPath {
    /// `path`: "direct", "relay" or nil (no connection of this device's);
    /// `relays`: the member's own relays, empty for n0's.
    public static func line(path: String?, relays: [String], machine: Bool) -> String {
        let reached: String? = switch path {
        case "direct": "direct"
        case "relay": "through a relay"
        case nil: machine ? "not connected" : nil
        case let other?: other
        }
        let relay = relays.isEmpty ? "n0's relays" : relays.map(host).joined(separator: ", ")
        return [reached, relay].compactMap { $0 }.joined(separator: " · ")
    }

    /// "relay.example.com" of "https://relay.example.com./"; the text when
    /// it is no URL.
    static func host(_ relay: String) -> String {
        guard let host = URL(string: relay)?.host(), !host.isEmpty else { return relay }
        return host.hasSuffix(".") ? String(host.dropLast()) : host
    }
}
