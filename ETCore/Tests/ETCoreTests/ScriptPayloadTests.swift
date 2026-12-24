#if os(macOS)
import Foundation
import Testing
@testable import ETCore

/// The request from Board #188, run as etd runs a script: one `sh -c`
/// argument, which Linux takes up to 128 KiB.
@Suite struct ScriptPayloadTests {
    /// sh, and dash (Debian's and Ubuntu's sh) where there is one.
    static let shells = ["/bin/sh", "/bin/dash"].filter { FileManager.default.isExecutableFile(atPath: $0) }

    private let dir: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ScriptPayloadTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private func sh(_ script: String, _ shell: String) throws -> (output: String, code: Int32) {
        #expect(script.utf8.count < ScriptPayload.argumentLimit)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-c", "exec 2>&1\n\(script)"]
        process.environment = ["PATH": "/usr/bin:/bin", "TMPDIR": dir.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), process.terminationStatus)
    }

    private func leftFiles() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    }

    /// A Copilot request at Grok's budget: a transcript of 120,000
    /// characters, as JSON in base64.
    private static let request: String = {
        let line = "⏺ Bash(swift test) — 102 tests passed, \"ok\"\n"
        let transcript = String(repeating: line, count: 120_000 / line.count + 1).prefix(120_000)
        let body: [String: Any] = ["messages": [["role": "user", "content": String(transcript)]], "max_tokens": 4000]
        return String(decoding: try! JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    }()

    @Test func aLongRequestDoesNotFitInOneArgument() {
        let base64 = Data(Self.request.utf8).base64EncodedString()
        // As complete() sent it before: inline, in the one script.
        let inline = "printf %s \(Shell.quote(base64)) | base64 -d"
        #expect(inline.utf8.count > ScriptPayload.argumentLimit)
        let payload = ScriptPayload(base64: base64)
        #expect(payload.writes.count > 1)
        #expect(payload.writes.allSatisfy { $0.utf8.count < ScriptPayload.argumentLimit })
    }

    @Test(arguments: shells) func piecesGiveTheRequestBack(shell: String) throws {
        let payload = ScriptPayload(base64: Data(Self.request.utf8).base64EncodedString())
        for write in payload.writes {
            #expect(try sh(write, shell).code == 0)
        }
        let file = try #require(leftFiles().first)
        let mode = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(file).path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let (output, code) = try sh(payload.setup + payload.feed, shell)
        #expect(code == 0)
        #expect(output == Self.request)
        #expect(leftFiles().isEmpty)
    }

    @Test(arguments: shells) func theFileGoesOnAnEarlyExit(shell: String) throws {
        let payload = ScriptPayload(base64: Data(Self.request.utf8).base64EncodedString())
        for write in payload.writes { _ = try sh(write, shell) }
        #expect(!leftFiles().isEmpty)
        // ET_NO_SUMMARY_CONFIG and the like.
        #expect(try sh(payload.setup + "exit 3", shell).code == 3)
        #expect(leftFiles().isEmpty)
    }

    @Test(arguments: shells) func discardAfterAFailedWrite(shell: String) throws {
        let payload = ScriptPayload(base64: Data(Self.request.utf8).base64EncodedString())
        _ = try sh(payload.writes[0], shell)
        _ = try sh(try #require(payload.discard), shell)
        #expect(leftFiles().isEmpty)
    }

    @Test(arguments: shells) func theFirstWriteDeletesOldFiles(shell: String) throws {
        // Left by a script that was stopped (etd kills it on a cancel).
        let old = dir.appendingPathComponent("et-payload-old")
        try Data("old".utf8).write(to: old)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-2 * 3600)], ofItemAtPath: old.path)
        let recent = dir.appendingPathComponent("et-payload-recent")
        try Data("recent".utf8).write(to: recent)
        let payload = ScriptPayload(base64: Data(Self.request.utf8).base64EncodedString(), id: "new")
        #expect(try sh(payload.writes[0], shell).code == 0)
        #expect(Set(leftFiles()) == ["et-payload-recent", "et-payload-new"])
    }

    @Test func theFirstWriteNeverReusesAFile() throws {
        let payload = ScriptPayload(base64: Data(Self.request.utf8).base64EncodedString(), id: "fixed")
        let file = dir.appendingPathComponent("et-payload-fixed")
        try Data("there".utf8).write(to: file)
        #expect(try sh(payload.writes[0], "/bin/sh").code != 0)
        #expect(try String(contentsOf: file, encoding: .utf8) == "there")
    }

    @Test(arguments: shells) func shortDataStaysInline(shell: String) throws {
        let payload = ScriptPayload(base64: Data("{\"a\":1}".utf8).base64EncodedString())
        #expect(payload.writes.isEmpty && payload.setup.isEmpty && payload.discard == nil)
        #expect(try sh(payload.feed, shell).output == "{\"a\":1}")
    }
}
#endif
