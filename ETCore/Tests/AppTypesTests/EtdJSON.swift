import Foundation
import Testing

/// etd's examples of the JSON it sends to the app, with every field
/// (`Vendor/etd/crates/et-link/tests/fixtures`, etd 00217ed). etd's own types
/// are tested against the same files. agents.json, agent-profiles.json and
/// ticket.json are not here: EtLink reads those, and the app gets Swift values.
enum EtdJSON {
    static func text(_ name: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("Vendor/etd/crates/et-link/tests/fixtures/\(name).json")
        try #require(FileManager.default.fileExists(atPath: file.path),
                     "No \(file.path). Run: git submodule update --init Vendor/etd")
        return try String(contentsOf: file, encoding: .utf8)
    }
}
