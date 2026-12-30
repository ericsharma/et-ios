import Foundation

/// An agent's link to its own machine (Board #452): "running at
/// http://localhost:5173". On the phone that address is the phone itself, so
/// E.T. asks once to open that port of the session's machine, and shows the
/// page through a port of the device's own loopback.
public enum LocalLink {
    /// Only these open from a terminal or a page, as on the Mac.
    public static let schemes: Set<String> = ["http", "https"]

    /// Whether a tapped link opens at all: http and https only.
    public static func opens(_ url: URL) -> Bool {
        schemes.contains(url.scheme?.lowercased() ?? "")
    }

    /// The port of a link to the machine's loopback (`localhost`,
    /// `127.0.0.1`, `[::1]`, `0.0.0.0`): its own, else 80 or 443. Nil: any
    /// other link.
    public static func port(_ url: URL) -> UInt16? {
        guard opens(url), let host = url.host(percentEncoded: false)?.lowercased() else { return nil }
        guard ["localhost", "127.0.0.1", "::1", "[::1]", "0.0.0.0"].contains(host) else { return nil }
        if let port = url.port { return UInt16(exactly: port) }
        return url.scheme?.lowercased() == "https" ? 443 : 80
    }

    /// "Open port 5173 of mac-mini on this iPhone?"
    public static func question(port: UInt16, machine: String, device: String) -> String {
        "Open port \(port) of \(machine) on this \(device)?"
    }

    /// What the question says below it.
    public static let detail = "Only this device, only that port, while the session runs and for an hour at most."

    /// A machine whose etd does not know `LocalPort` refuses it.
    public static func error(_ text: String, machine: String) -> String {
        text.contains("does not know") || text.contains("unknown variant")
            ? "A localhost link needs etd 0.0.53 or newer on \(machine)" : text
    }

    /// The link on this device: its loopback at `local`, the same path,
    /// query and fragment. `localhost`, so a server that checks the name it
    /// is called by (Vite) takes it.
    public static func onDevice(_ url: URL, local: UInt16) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.host = "localhost"
        parts.port = Int(local)
        return parts.url
    }
}
