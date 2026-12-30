import Foundation

/// The device file that et-notify reads on the hub
/// (~/.config/et/devices/<id>.json): where to push, and the device's name.
/// Built as JSON and written with a single-quoted shell word, so a quote,
/// backslash or `$(…)` in the device's name stays text (plans/007).
/// `endpoint_id`, the device's iroh id: a file for this device (etd 0.0.53,
/// `NotifyFile`) is pushed to the record that has it, and to no other.
public enum DeviceRecord {
    public static func json(token: String, environment: String, bundle: String, server: String,
                            name: String, activityToken: String?, endpointId: String? = nil) -> String {
        var record: [String: String] = ["token": token, "environment": environment, "bundle": bundle,
                                        "server": server, "name": name]
        if let activityToken { record["activity_token"] = activityToken }
        if let endpointId { record["endpoint_id"] = endpointId }
        // Strings only: this cannot fail.
        let data = (try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// The command that writes `json` as the file of device `id`.
    public static func command(id: String, json: String) -> String {
        let file = id.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "-" } ? id : "unknown"
        return "mkdir -p ~/.config/et/devices && printf '%s\\n' \(Shell.quote(json)) > ~/.config/et/devices/\(file).json"
    }
}
