import Foundation

/// A paired etd (SPEC.md §8), stored as JSON by the app.
public struct ServerConfig: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    /// Shown in the UI. Empty means "use the host".
    public var name: String
    /// The machine's name.
    public var host: String
    /// The machine's etd `EndpointId` (hex). nil only in an SSH server
    /// saved by an older E.T.; the app drops those.
    public var irohEndpointId: String?
    /// The relay from the pairing ticket, if any.
    public var irohRelayURL: String?

    public init(id: UUID = UUID(), name: String = "", host: String,
                irohEndpointId: String? = nil, irohRelayURL: String? = nil) {
        self.id = id
        self.name = name
        self.host = host
        self.irohEndpointId = irohEndpointId
        self.irohRelayURL = irohRelayURL
    }

    public var displayName: String { name.isEmpty ? host : name }

    public var isIroh: Bool { irohEndpointId != nil }

    /// One line for the server list: `etd · <id>`.
    public var addressLabel: String { "etd · \((irohEndpointId ?? "").prefix(8))" }
}

/// Errors from etd over iroh, mapped so the views do not depend on
/// EtLink's types.
public enum HostError: Error, Sendable, Equatable {
    /// This device is not paired with the machine, or it was revoked.
    case notPaired
    case unreachable(String)
    case closed(String)
    case other(String)
}

/// Readable text for `localizedDescription` (else "HostError error 2").
extension HostError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notPaired: "This device is not paired with the machine, or it was revoked."
        case .unreachable(let detail), .closed(let detail), .other(let detail): detail
        }
    }
}
