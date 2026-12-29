#if os(macOS)
import Foundation
import Testing
import ETOnboarding

/// The update of an etd outside the app, with shell scripts in place of etd.
@Suite struct EtdUpdateTests {
    private func folder(_ version: String) throws -> EtdCLI {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("etd-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in ["etd", "etd-ssh"] {
            let file = dir.appendingPathComponent(name)
            try "#!/bin/sh\necho '\(name) \(version)'\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        return EtdCLI(executable: dir.appendingPathComponent("etd"))
    }

    private func names(_ cli: EtdCLI) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: cli.executable.deletingLastPathComponent().path).sorted()
    }

    private func ssh(_ cli: EtdCLI) throws -> String { try EtdCLI(executable: cli.sshExecutable).version() }

    @Test func aNewerOneTakesItsPlace() throws {
        let (old, app) = (try folder("0.0.51"), try folder("0.0.52"))
        var starts: [String] = []
        let result = try EtdUpdate.run(old: old, bundled: app, start: { starts.append(try old.version()) }, isUp: { $0 == "0.0.52" })
        #expect(result == .updated(from: "0.0.51", to: "0.0.52"))
        #expect(starts == ["0.0.52"])
        #expect(try ssh(old) == "0.0.52")
        #expect(try names(old) == ["etd", "etd-ssh"]) // nothing left over
    }

    @Test func theOldOneComesBack() throws {
        for fails in [true, false] {
            let (old, app) = (try folder("0.0.51"), try folder("0.0.52"))
            var starts: [String] = []
            let result = try EtdUpdate.run(old: old, bundled: app, start: {
                starts.append(try old.version())
                if fails, starts.count == 1 { throw EtdCLI.Failure(command: "etd install", status: 1, output: "no") }
            }, isUp: { _ in false })
            #expect(result == .restored(fails ? "no" : "etd 0.0.52 didn't answer"))
            #expect(starts == ["0.0.52", "0.0.51"])
            #expect(try old.version() == "0.0.51")
            #expect(try ssh(old) == "0.0.51")
            #expect(try names(old) == ["etd", "etd-ssh"])
        }
    }

    @Test func sameNewerAndLinkedOnesStay() throws {
        let app = try folder("0.0.52")
        func result(_ old: EtdCLI) throws -> EtdUpdate.Result {
            try EtdUpdate.run(old: old, bundled: app, start: { Issue.record("started") }, isUp: { _ in true })
        }
        #expect(try result(folder("0.0.52")) == .current)
        #expect(try result(folder("0.0.100")) == .current)
        let linked = try folder("0.0.51")
        try FileManager.default.removeItem(at: linked.executable)
        try FileManager.default.createSymbolicLink(at: linked.executable, withDestinationURL: app.executable)
        guard case .skipped = try result(linked) else { Issue.record("a link was replaced"); return }
        #expect(try ssh(linked) == "0.0.51")
    }

    @Test func builds() {
        let new = EtdBuild(version: "0.0.52", revision: "b")
        #expect(new.differs(from: EtdBuild(version: "0.0.51", revision: "b")))
        #expect(new.differs(from: EtdBuild(version: "0.0.52", revision: "a")))
        #expect(!new.differs(from: new))
        // An etd before 0.0.52 says no revision: another build (Board #401).
        #expect(new.differs(from: EtdBuild(version: "0.0.52")))
        // A bundle built without one: versions only.
        #expect(!EtdBuild(version: "0.0.52").differs(from: new))
        #expect(new.isNewer(than: "0.0.9") && !new.isNewer(than: "0.1.0") && !new.isNewer(than: "0.0.52"))
        #expect(!new.isNewer(than: "?"))
    }

    @Test func settingsHooksAndLoginItem() throws {
        func plist(_ env: [String: String]) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: ["Label": "x", "EnvironmentVariables": env], format: .xml, options: 0)
        }
        #expect(EtdSetup.ownSettings(ofService: try plist(["ETD_PROXY": "a", "ETD_RELAYS": "b", "ETD_MANYMUX_HOSTS": "1"])) == ["ETD_PROXY", "ETD_RELAYS"])
        #expect(EtdSetup.ownSettings(ofService: try plist(["ETD_MANYMUX_HOSTS": "1"])).isEmpty)

        let ours = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"command -v etd >/dev/null 2>&1 && etd hook claude || true"}]}]}}"#
        #expect(EtdSetup.hasClaudeHooks(Data(ours.utf8)))
        #expect(!EtdSetup.hasClaudeHooks(Data(#"{"hooks":{"Stop":[{"hooks":[{"command":"say done"}]}]},"note":"etd hook claude"}"#.utf8)))
        #expect(!EtdSetup.hasClaudeHooks(Data()))

        #expect(EtdSetup.job("\truns = 30478\n\tlast exit code = 78: EX_CONFIG\n\tjob state = spawn failed\n") == .broken)
        #expect(EtdSetup.job("\tstate = running\n\tpid = 812\n\tlast exit code = (never exited)\n") == .starts)
        #expect(EtdSetup.job("\tstate = spawn scheduled\n\tlast exit code = 1\n") == .starts)
        #expect(EtdSetup.job("\tstate = not running\n\tlast exit code = (never exited)\n") == .untried)
    }
}
#endif
