#if os(macOS)
import Foundation
import Testing
@testable import ETCore

/// The summary and voice keys as complete() and speech() give them to curl
/// (Board #207), with a curl that writes down what ps shows of it and the
/// header file it read.
@Suite struct BearerFileTests {
    private let dir: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BearerFileTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("tmp"), withIntermediateDirectories: true)
        let curl = dir.appendingPathComponent("bin/curl")
        try? Data("""
            #!/bin/sh
            ps -o args= -p $$
            for a; do case $a in @-) ;; @*) ls -l "${a#@}" | cut -c1-10; cat "${a#@}" ;; esac; done
            exit 7

            """.utf8).write(to: curl)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: curl.path)
        return dir
    }()

    private func sh(_ script: String) throws -> (output: String, code: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = ["PATH": dir.appendingPathComponent("bin").path + ":/usr/bin:/bin",
                               "TMPDIR": dir.appendingPathComponent("tmp").path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), process.terminationStatus)
    }

    private func curl(key: String) throws -> (output: String, code: Int32) {
        try sh("k=\(Shell.quote(key)); " + Shell.bearerFile +
            "echo '{}' | curl -sS -H \"@$h\" -d @- http://hub; c=$?; rm -f \"$h\"; exit $c")
    }

    private func leftFiles() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("tmp").path)) ?? []
    }

    @Test func psDoesNotShowTheKey() throws {
        // As complete() sent it before: in curl's arguments.
        let before = try sh("k=secret-key; set -- -H \"Authorization: Bearer $k\"; echo '{}' | curl -sS \"$@\" -d @- http://hub")
        #expect(before.output.split(separator: "\n").first?.contains("secret-key") == true)

        let (output, code) = try curl(key: "secret-key")
        let lines = output.split(separator: "\n").map(String.init)
        #expect(lines.count == 3)
        #expect(lines.first?.contains("curl") == true)
        #expect(lines.first?.contains("secret-key") == false)
        #expect(Array(lines.dropFirst()) == ["-rw-------", "Authorization: Bearer secret-key"])
        // curl's exit code, and no file left.
        #expect(code == 7)
        #expect(leftFiles().isEmpty)
    }

    @Test func noKeyNoHeader() throws {
        let (output, code) = try curl(key: "")
        let lines = output.split(separator: "\n").map(String.init)
        #expect(Array(lines.dropFirst()) == ["-rw-------"])
        #expect(code == 7)
        #expect(leftFiles().isEmpty)
    }
}
#endif
