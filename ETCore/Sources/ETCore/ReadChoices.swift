import Foundation

/// A page or the terminal (docs/PLAN-focus.md D3): what the owner chose for a
/// session, else what the device opens first.
public struct ReadChoices: Equatable, Sendable {
    /// "machine/session" → as a page.
    public private(set) var chosen: [String: Bool]
    /// An agent opens as a page.
    private let first: Bool

    public init(_ chosen: [String: Bool] = [:], first: Bool) {
        self.chosen = chosen
        self.first = first
    }

    public func reads(_ id: String) -> Bool { chosen[id] ?? first }

    public mutating func choose(_ id: String, reads: Bool) { chosen[id] = reads }

    public mutating func rename(_ id: String, to new: String) { chosen[new] = chosen.removeValue(forKey: id) }

    /// `machine` has these sessions now. A choice ends with its session: the
    /// next one can have the same name.
    public mutating func keep(_ names: [String], on machine: String) {
        let place = machine + "/"
        chosen = chosen.filter { id, _ in !id.hasPrefix(place) || names.contains(String(id.dropFirst(place.count))) }
    }
}
