import Foundation

/// The key row the owner chose for a session (KeyRow): two machines can each
/// have a session of one name, and each keeps its own (Board #197).
public struct PresetChoices<Preset> {
    /// "machine/session" → its preset. Choices saved before #197 are by the
    /// session's name alone (a name has no "/"): they stay, for that name on
    /// every machine, until the owner chooses again there.
    public private(set) var chosen: [String: Preset]

    public init(_ chosen: [String: Preset] = [:]) { self.chosen = chosen }

    public func preset(machine: String, name: String) -> Preset? {
        chosen[machine + "/" + name] ?? chosen[name]
    }

    public mutating func choose(_ preset: Preset, machine: String, name: String) {
        chosen[machine + "/" + name] = preset
    }

    /// The session keeps the row it had, also one chosen by its old name alone.
    public mutating func rename(machine: String, from name: String, to new: String) {
        chosen[machine + "/" + new] = preset(machine: machine, name: name)
        chosen[machine + "/" + name] = nil
    }
}
