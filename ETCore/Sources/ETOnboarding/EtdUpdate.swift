#if os(macOS)
import Foundation

/// `etd version --json`: which build an etd is.
public struct EtdBuild: Decodable, Sendable, Equatable {
    public var version: String
    /// The commit; nil from an etd before 0.0.52.
    public var revision: String?

    public init(version: String, revision: String? = nil) {
        self.version = version
        self.revision = revision
    }

    /// Of another commit, also under the same version. `self` is the new
    /// build: without a revision (built from a source archive) only versions
    /// count; an `other` without one is an older build (Board #401).
    public func differs(from other: EtdBuild) -> Bool {
        if version != other.version { return true }
        guard let revision else { return false }
        return other.revision != revision
    }

    /// A later release. Two builds of one version have no order.
    public func isNewer(than old: String) -> Bool {
        guard let new = Self.numbers(version), let old = Self.numbers(old) else { return false }
        for i in 0..<max(new.count, old.count) {
            let (a, b) = (i < new.count ? new[i] : 0, i < old.count ? old[i] : 0)
            if a != b { return a > b }
        }
        return false
    }

    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.contains(nil) ? nil : parts.compactMap { $0 }
    }
}

extension EtdCLI {
    public func build() throws -> EtdBuild {
        let output = try run(["version", "--json"], timeout: 15)
        guard let start = output.firstIndex(of: "{") else {
            throw Failure(command: "etd version --json", status: 0, output: output)
        }
        return try JSONDecoder().decode(EtdBuild.self, from: Data(output[start...].utf8))
    }

    /// "0.0.52", from `etd --version` ("etd 0.0.52"): an older etd has only that.
    public func version() throws -> String {
        let output = try run(["--version"], timeout: 15)
        guard let version = output.split(whereSeparator: \.isWhitespace).last else {
            throw Failure(command: "etd --version", status: 0, output: output)
        }
        return String(version)
    }

    /// `etd install`: its service on this etd, with the settings it has. The
    /// manymux node goes on.
    public func install() throws -> String { try run(["install"], timeout: 300) }
}

/// An etd outside the app (`~/.local/bin`, from install.sh) gets the app's,
/// when that is newer (docs/PLAN-macos.md §4.4). Its service and settings stay.
public enum EtdUpdate {
    public enum Result: Equatable, Sendable {
        /// As new as the app's, or newer.
        case current
        case updated(from: String, to: String)
        /// Not a program of the owner's that this may replace; why.
        case skipped(String)
        /// The new one did not start; the old one is back.
        case restored(String)
    }

    /// `old`: the etd to replace, with `etd-ssh` next to it. `start` restarts
    /// its service on the program there now; `isUp`: that version answers.
    public static func run(old: EtdCLI, bundled: EtdCLI, start: () throws -> Void, isUp: (String) -> Bool) throws -> Result {
        let files = FileManager.default
        let folder = old.executable.deletingLastPathComponent()
        for file in [old.executable, old.sshExecutable] {
            // A link is another installer's (Homebrew, Nix).
            guard (try? files.attributesOfItem(atPath: file.path)[.type]) as? FileAttributeType == .typeRegular,
                  files.isWritableFile(atPath: folder.path) else { return .skipped("\(file.path) is not a file that E.T. may replace") }
        }
        let new = try bundled.version()
        let before = try old.version()
        guard EtdBuild(version: new).isNewer(than: before) else { return .current }

        // Beside the old files, then renamed over them: a running etd keeps
        // its own file, and nobody starts half a program.
        let work = folder.appendingPathComponent(".etd-update-\(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: work) }
        let names = ["etd-ssh", "etd"]
        for name in names {
            // The bytes only: a copy would keep the download's quarantine.
            let copy = work.appendingPathComponent(name)
            try Data(contentsOf: bundled.executable.deletingLastPathComponent().appendingPathComponent(name)).write(to: copy)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path)
            try files.linkItem(at: folder.appendingPathComponent(name), to: work.appendingPathComponent(name + ".old"))
        }
        let runs = try EtdCLI(executable: work.appendingPathComponent("etd"), environment: old.environment).version()
        guard runs == new else { throw EtdCLI.Failure(command: "etd --version", status: 0, output: "the copy says \(runs), not \(new)") }

        func put(_ suffix: String) throws {
            for name in names {
                let from = work.appendingPathComponent(name + suffix).path
                guard rename(from, folder.appendingPathComponent(name).path) == 0 else {
                    throw EtdCLI.Failure(command: "rename \(from)", status: errno, output: String(cString: strerror(errno)))
                }
            }
        }
        var why = "etd \(new) didn't answer"
        do {
            try put("")
            try start()
            if isUp(new) { return .updated(from: before, to: new) }
        } catch {
            why = "\(error)"
        }
        try put(".old")
        try start()
        return .restored(why)
    }
}

/// The parts of a Mac's setup that the app reads before it changes them.
public enum EtdSetup {
    /// The settings of an `etd install` service (its plist) that E.T.'s own
    /// login item does not have: its plist is fixed.
    public static func ownSettings(ofService plist: Data) -> [String] {
        let all = (try? PropertyListSerialization.propertyList(from: plist, format: nil)) as? [String: Any]
        let env = all?["EnvironmentVariables"] as? [String: Any] ?? [:]
        return env.keys.filter { $0 != "ETD_MANYMUX_HOSTS" && $0 != "ETD_LOG_FILE" }.sorted()
    }

    /// The owner added etd's hooks to Claude Code: only then an update adds
    /// the new ones.
    public static func hasClaudeHooks(_ settings: Data) -> Bool {
        let all = (try? JSONSerialization.jsonObject(with: settings)) as? [String: Any]
        let groups = (all?["hooks"] as? [String: Any] ?? [:]).values.flatMap { $0 as? [[String: Any]] ?? [] }
        let commands = groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.compactMap { $0["command"] as? String }
        return commands.contains { $0.contains("etd hook claude") }
    }

    public enum Job: Equatable, Sendable {
        /// launchd found the program and started it, also if it ended at once
        /// because another etd runs.
        case starts
        /// It cannot find the program (Board #104).
        case broken
        /// It has not tried yet.
        case untried
    }

    /// `launchctl print` of a login item.
    public static func job(_ print: String) -> Job {
        let lines = print.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.contains(where: { $0 == "job state = spawn failed" || $0.hasPrefix("last exit code = 78") }) { return .broken }
        let ran = lines.contains { $0.hasPrefix("pid = ") || ($0.hasPrefix("last exit code = ") && !$0.hasSuffix("(never exited)")) }
        return ran ? .starts : .untried
    }
}
#endif
