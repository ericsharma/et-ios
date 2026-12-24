import Foundation

/// A page or the terminal (docs/PLAN-focus.md D3): an agent opens as a page,
/// until the owner chooses its terminal.
public struct ReadChoices: Equatable, Sendable {
    /// "machine/session" → as a page.
    public private(set) var chosen: [String: Bool]

    public init(_ chosen: [String: Bool] = [:]) { self.chosen = chosen }

    public func reads(_ id: String) -> Bool { chosen[id] ?? true }

    public mutating func choose(_ id: String, reads: Bool) { chosen[id] = reads }

    public mutating func rename(_ id: String, to new: String) { chosen[new] = chosen.removeValue(forKey: id) }

    /// `machine` has these sessions now. A choice ends with its session: the
    /// next one can have the same name.
    public mutating func keep(_ names: [String], on machine: String) {
        let place = machine + "/"
        chosen = chosen.filter { id, _ in !id.hasPrefix(place) || names.contains(String(id.dropFirst(place.count))) }
    }
}
