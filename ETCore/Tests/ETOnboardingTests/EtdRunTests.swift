#if os(macOS)
import Foundation
import Testing
import ETOnboarding

/// `EtdCLI.run` with a shell script in place of etd.
@Suite struct EtdRunTests {
    /// A script `etd` in a new folder.
    private func fakeEtd(_ body: String) throws -> EtdCLI {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("etd-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("etd")
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return EtdCLI(executable: url)
    }

    @Test func output() throws {
        let cli = try fakeEtd("echo \"etd $1\"; echo oops >&2")
        #expect(try cli.run(["status"]) == "etd status\noops\n")
    }

    @Test func failureHasEtdsWords() throws {
        let cli = try fakeEtd("echo 'Error: no'; exit 3")
        #expect {
            try cli.run(["join", "x"])
        } throws: { error in
            let failure = error as? EtdCLI.Failure
            return failure?.command == "etd join x" && failure?.status == 3 && failure?.output == "Error: no\n"
        }
    }

    @Test func limitEndsAnEtdThatIgnoresSIGTERM() throws {
        // Its sleep holds the pipe open too, after the kill. 3 s: on a busy
        // Mac the script took over 1 s to say "started" (Board #398).
        let cli = try fakeEtd("trap '' TERM; echo started; sleep 20")
        let start = Date()
        #expect {
            try cli.run(["install"], timeout: 3)
        } throws: { error in
            let failure = error as? EtdCLI.Failure
            return failure?.output.hasPrefix("started\n") == true && failure?.output.contains("3 s") == true
        }
        // The limit, killWait and readWait: 7 s, far from the sleep's 20.
        #expect(Date().timeIntervalSince(start) < 12)
    }


    @Test func childHoldingThePipeDoesNotHoldTheResult() throws {
        let cli = try fakeEtd("sleep 20 & echo done")
        let start = Date()
        #expect(try cli.run(["install"], timeout: 30) == "done\n")
        #expect(Date().timeIntervalSince(start) < 8)
    }
}
#endif
