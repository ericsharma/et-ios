#if os(macOS)
import Foundation
import Testing
@testable import ETCore

/// A summary key file as the owner types it (Board #189), read as
/// complete() reads it.
@Suite struct ShellTests {
    private let home: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ShellTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("my keys"), withIntermediateDirectories: true)
        try? Data("LLM_API_KEY=secret\n".utf8).write(to: dir.appendingPathComponent("my keys/it's.env"))
        return dir
    }()

    /// What `f=<path>; sed … "$f"` finds, with HOME at `home`.
    private func key(_ quoted: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "f=\(quoted); sed -n 's/^[A-Za-z_]*KEY=//p' \"$f\" 2>/dev/null | head -1"]
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": home.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    @Test func aPathInTheHomeFolder() throws {
        // As complete() quoted it before: the key stays empty.
        #expect(try key(Shell.quote("~/my keys/it's.env")) == "")
        #expect(try key(Shell.quotePath("~/my keys/it's.env")) == "secret")
    }

    @Test func aFullPathStaysAsItIs() throws {
        let path = home.appendingPathComponent("my keys/it's.env").path
        #expect(Shell.quotePath(path) == Shell.quote(path))
        #expect(try key(Shell.quotePath(path)) == "secret")
    }

    @Test func onlyALeadingTildeIsHome() {
        #expect(Shell.quotePath("~") == "\"$HOME\"")
        #expect(Shell.quotePath("keys/~/k") == "'keys/~/k'")
        #expect(Shell.quotePath("~other/k") == "'~other/k'")
        #expect(Shell.quotePath("~/$(reboot)") == "\"$HOME\"/'$(reboot)'")
    }
}
#endif
