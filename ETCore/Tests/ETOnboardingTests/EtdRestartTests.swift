#if os(macOS)
import Foundation
import Testing
import ETOnboarding

/// E.T.'s own login item after an update (Board #401), with closures in
/// place of launchctl and etd: no login item, no daemon.
@Suite struct EtdRestartTests {
    static let app = "/Applications/E.T..app"

    /// `etd status --json` of a running etd; `revision: nil` leaves the key
    /// out, as an etd before 0.0.52 does.
    static func status(_ version: String, _ revision: String?, pid: Int = 100, exe: String = app + "/Contents/MacOS/etd",
                       manager: String = "app") throws -> EtdStatus {
        var json: [String: Any] = ["running": true, "pid": pid, "version": version, "exe": exe, "manager": manager]
        if let revision { json["revision"] = revision }
        return try JSONDecoder().decode(EtdStatus.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// A restart, with what it asked: kickstarts, managed sessions, and the
    /// statuses it got. One test at a time uses one.
    final class Mac: @unchecked Sendable {
        var kickstarts = 0
        var asked = 0
        var askedManaged = 0
        var after: [EtdStatus]
        var fails: Error?
        init(after: [EtdStatus]) { self.after = after }

        func run(_ running: EtdStatus, _ bundled: EtdBuild, own: Bool = true, force: Bool = false, failed: String? = nil,
                 managed: Int? = 0) async -> EtdRestart.Result {
            await EtdRestart.run(running: running, bundled: bundled, own: own, force: force, failed: failed,
                                 managed: {
                                     self.askedManaged += 1
                                     return managed
                                 }, kickstart: {
                                     self.kickstarts += 1
                                     if let fails = self.fails { throw fails }
                                 }, status: {
                                     self.asked += 1
                                     return self.after.count > 1 ? self.after.removeFirst() : self.after[0]
                                 }, tries: 5, pause: {})
        }
    }

    let new = EtdBuild(version: "0.0.52", revision: "4e5f61d0aaaa")

    @Test func equalVersionsDifferentRevisions() async throws {
        let running = try Self.status("0.0.52", "880204c0bbbb")
        #expect(EtdRestart.plan(running: running, bundled: new, own: true, managed: 0, failed: nil) == .restart)
        // The old pid first (launchd is still stopping it), then the new build.
        let mac = Mac(after: [running, try Self.status("0.0.52", "4e5f61d0aaaa", pid: 200)])
        #expect(await mac.run(running, new) == .restarted(from: "0.0.52 (880204c)", to: "0.0.52 (4e5f61d)"))
        #expect(mac.kickstarts == 1 && mac.asked == 2)
    }

    @Test func anUnchangedBuildStays() async throws {
        let running = try Self.status("0.0.52", "4e5f61d0aaaa")
        let mac = Mac(after: [running])
        #expect(await mac.run(running, new) == .current)
        // Nothing to restart: etd is not even asked for its sessions.
        #expect(mac.kickstarts == 0 && mac.askedManaged == 0)
        // A bundle without a revision (built from a source archive): versions only.
        #expect(await mac.run(try Self.status("0.0.52", "880204c0bbbb"), EtdBuild(version: "0.0.52")) == .current)
        #expect(mac.kickstarts == 0)
    }

    /// An etd before 0.0.52 has no revision in its status: another build, also
    /// under the same version.
    @Test func anOlderStatus() async throws {
        for running in [try Self.status("0.0.52", nil), try Self.status("0.0.51", nil)] {
            #expect(EtdRestart.plan(running: running, bundled: new, own: true, managed: 0, failed: nil) == .restart)
            let mac = Mac(after: [try Self.status("0.0.52", "4e5f61d0aaaa", pid: 300)])
            #expect(await mac.run(running, new) == .restarted(from: "\(running.version!) (no revision)", to: "0.0.52 (4e5f61d)"))
        }
    }

    @Test func managedSessionsHoldIt() async throws {
        let running = try Self.status("0.0.52", "880204c0bbbb")
        let mac = Mac(after: [try Self.status("0.0.52", "4e5f61d0aaaa", pid: 200)])
        #expect(await mac.run(running, new, managed: 2) == .waiting("2 managed sessions run"))
        #expect(await mac.run(running, new, managed: 1) == .waiting("1 managed session runs"))
        #expect(await mac.run(running, new, managed: nil) == .waiting("E.T. could not ask etd for its managed sessions"))
        #expect(mac.kickstarts == 0)
        // The owner's Restart now.
        #expect(await mac.run(running, new, force: true, managed: 2) == .restarted(from: "0.0.52 (880204c)", to: "0.0.52 (4e5f61d)"))
        #expect(mac.kickstarts == 1)
    }

    @Test func aFailedRestartIsNotTriedAgain() async throws {
        let running = try Self.status("0.0.52", "880204c0bbbb")
        // launchd brings the old program back.
        let mac = Mac(after: [try Self.status("0.0.52", "880204c0bbbb", pid: 201)])
        let result = await mac.run(running, new)
        #expect(result == .failed("etd 0.0.52 (4e5f61d) did not come up (last seen: etd 0.0.52 (880204c), pid 201)"))
        #expect(mac.kickstarts == 1 && mac.asked == 5)
        // The next start: the same bundled build is not tried again…
        #expect(await mac.run(running, new, failed: EtdRestart.mark(new)) == .failed("etd 0.0.52 (4e5f61d) did not come up before"))
        #expect(mac.kickstarts == 1)
        // …another one is, and the owner's Restart now is.
        mac.after = [try Self.status("0.0.53", "5a5a5a5a", pid: 202)]
        #expect(await mac.run(running, EtdBuild(version: "0.0.53", revision: "5a5a5a5a"), failed: EtdRestart.mark(new))
            == .restarted(from: "0.0.52 (880204c)", to: "0.0.53 (5a5a5a5)"))
        mac.after = [try Self.status("0.0.52", "4e5f61d0aaaa", pid: 203)]
        #expect(await mac.run(running, new, force: true, failed: EtdRestart.mark(new)) == .restarted(from: "0.0.52 (880204c)", to: "0.0.52 (4e5f61d)"))
        #expect(mac.kickstarts == 3)
    }

    @Test func noDaemonAndAFailedKickstart() async throws {
        let running = try Self.status("0.0.52", "880204c0bbbb")
        let mac = Mac(after: [try JSONDecoder().decode(EtdStatus.self, from: Data(#"{"running":false}"#.utf8))])

        #expect(await mac.run(running, new) == .failed("etd 0.0.52 (4e5f61d) did not come up (last seen: no answer)"))
        mac.fails = EtdCLI.Failure(command: "launchctl kickstart", status: 113, output: "Could not find service")
        #expect(await mac.run(running, new) == .failed("launchctl kickstart: Could not find service"))
    }

    /// Nix's, `etd install`'s, a person's or another copy of E.T.'s etd stays.
    @Test func otherEtdsAreLeftAlone() async throws {
        let mac = Mac(after: [try Self.status("0.0.52", "4e5f61d0aaaa", pid: 200)])
        let other = try Self.status("0.0.52", "880204c0bbbb", exe: "/Users/me/Downloads/E.T..app/Contents/MacOS/etd")
        let exists: (String) -> Bool = { _ in true }
        #expect(!EtdRestart.isOwn(other, loginItemOn: true, bundlePath: Self.app, exists: exists))
        guard case .leftAlone = await mac.run(other, new, own: false) else { Issue.record("restarted"); return }
        #expect(mac.kickstarts == 0)

        let ours = try Self.status("0.0.52", "880204c0bbbb")
        #expect(EtdRestart.isOwn(ours, loginItemOn: true, bundlePath: Self.app, exists: exists))
        #expect(!EtdRestart.isOwn(ours, loginItemOn: false, bundlePath: Self.app, exists: exists))
        #expect(!EtdRestart.isOwn(try Self.status("0.0.52", "x", exe: "/nix/store/abc-etd/bin/etd", manager: "nix"), loginItemOn: true, bundlePath: Self.app, exists: exists))
        #expect(!EtdRestart.isOwn(try Self.status("0.0.52", "x", exe: "/Users/me/.local/bin/etd", manager: "cli"), loginItemOn: true, bundlePath: Self.app, exists: exists))
        // Its app was moved away: the login item starts this bundle's etd.
        #expect(EtdRestart.isOwn(other, loginItemOn: true, bundlePath: Self.app, exists: { _ in false }))
        // A prefix of another path is not this bundle.
        #expect(!EtdRestart.isOwn(try Self.status("0.0.52", "x", exe: "/Applications/E.T..app2/Contents/MacOS/etd"), loginItemOn: true, bundlePath: Self.app, exists: exists))
    }

    @Test func describedForTheLog() {
        #expect(EtdRestart.describe(EtdBuild(version: "0.0.52", revision: "4e5f61d0aaaa-dirty")) == "0.0.52 (4e5f61d-dirty)")
        #expect(EtdRestart.describe(EtdBuild(version: "0.0.51")) == "0.0.51 (no revision)")
        #expect(EtdRestart.mark(new) == "0.0.52 4e5f61d0aaaa")
    }
}
#endif
