#if os(macOS)
import Foundation

/// E.T.'s own login item after an app update (Board #401; Vendor/etd's
/// docs/ARCHITECTURE.md, "Build identity"). The running etd and the bundled
/// one are compared by build: two commits of one version are two builds. The
/// restart waits while managed sessions run (they end with the daemon), and
/// its result is checked: a build that did not come up is not tried again.
/// An etd of Nix, `etd install`, another copy of E.T. or a person is never
/// restarted. Nothing here says what an etd can do: features stay
/// capability-based.
public enum EtdRestart {
    /// What to do about the running etd.
    public enum Plan: Equatable, Sendable {
        /// The bundled build runs.
        case current
        /// Another build runs: restart the login item.
        case restart
        /// Another build runs, and a restart would end something now; why.
        case wait(String)
        /// Not E.T.'s own login item's etd; why.
        case leave(String)
        /// The restart to this very build failed before; what was seen then.
        case failedBefore(String)
    }

    public enum Result: Equatable, Sendable {
        case current
        case restarted(from: String, to: String)
        case waiting(String)
        case leftAlone(String)
        /// The bundled build did not come up. Keep `mark(bundled)`: no second
        /// try of this build until the owner asks.
        case failed(String)
    }

    /// The running etd is E.T.'s own: the login item is on, etd says the app
    /// manages it, and its program is in this bundle, or is gone (the login
    /// item then starts this bundle's).
    public static func isOwn(_ running: EtdStatus, loginItemOn: Bool, bundlePath: String,
                             exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        guard loginItemOn, running.running, running.resolvedManager == .app else { return false }
        guard let exe = running.exe else { return true }
        return exe.hasPrefix(bundlePath.hasSuffix("/") ? bundlePath : bundlePath + "/") || !exists(exe)
    }

    /// `managed`: managed sessions that run now; nil: etd could not be asked.
    /// `failed`: `mark` of a build whose restart failed before.
    public static func plan(running: EtdStatus, bundled: EtdBuild, own: Bool, managed: Int?, failed: String?) -> Plan {
        guard running.running else { return .leave("etd does not run") }
        guard bundled.differs(from: build(of: running)) else { return .current }
        guard own else { return .leave("etd \(describe(build(of: running))) is not E.T.'s own login item's (\(running.exe ?? "no program path"))") }
        if failed == mark(bundled) { return .failedBefore("etd \(describe(bundled)) did not come up before") }
        guard let managed else { return .wait("E.T. could not ask etd for its managed sessions") }
        if managed > 0 { return .wait(managed == 1 ? "1 managed session runs" : "\(managed) managed sessions run") }
        return .restart
    }

    /// Restarts the login item when `plan` says so, or with `force` (the
    /// owner's Restart Now: managed sessions and an earlier failure don't
    /// hold it; another etd still does). `managed` is asked only when a
    /// restart is due; `starting` runs just before it. Then it waits for the
    /// bundled build: a new pid with its version and revision.
    public static func run(running: EtdStatus, bundled: EtdBuild, own: Bool, force: Bool = false, failed: String?,
                           managed: @Sendable () async -> Int?, starting: @Sendable () async -> Void = {},
                           kickstart: @Sendable () async throws -> Void, status: @Sendable () async throws -> EtdStatus,
                           tries: Int = 60,
                           pause: @Sendable () async -> Void = { try? await Task.sleep(for: .milliseconds(500)) }) async -> Result {
        let before = plan(running: running, bundled: bundled, own: own, managed: 0, failed: force ? nil : failed)
        switch before {
        case .current: return .current
        case .leave(let why): return .leftAlone(why)
        case .failedBefore(let why): return .failed(why)
        case .wait(let why): return .waiting(why)
        case .restart: break
        }
        if !force, case .wait(let why) = plan(running: running, bundled: bundled, own: own, managed: await managed(), failed: failed) {
            return .waiting(why)
        }
        await starting()
        do {
            try await kickstart()
        } catch {
            return .failed("launchctl kickstart: \(error)")
        }
        var seen = "no answer"
        for _ in 0..<tries {
            if let now = try? await status(), now.running {
                if now.pid != running.pid, !bundled.differs(from: build(of: now)) {
                    return .restarted(from: describe(build(of: running)), to: describe(bundled))
                }
                seen = "etd \(describe(build(of: now))), pid \(now.pid.map(String.init) ?? "?")"
            }
            await pause()
        }
        return .failed("etd \(describe(bundled)) did not come up (last seen: \(seen))")
    }

    public static func build(of status: EtdStatus) -> EtdBuild {
        EtdBuild(version: status.version ?? "?", revision: status.revision)
    }

    /// "0.0.52 (afacc6a)", "0.0.52 (afacc6a-dirty)", "0.0.51 (no revision)".
    public static func describe(_ build: EtdBuild) -> String {
        guard let revision = build.revision else { return "\(build.version) (no revision)" }
        return "\(build.version) (\(revision.prefix(7))\(revision.hasSuffix("-dirty") ? "-dirty" : ""))"
    }

    /// What is kept of a failed build, to not try it again.
    public static func mark(_ build: EtdBuild) -> String { "\(build.version) \(build.revision ?? "")" }
}
#endif
