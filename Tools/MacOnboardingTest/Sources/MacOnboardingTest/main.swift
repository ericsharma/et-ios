// docs/PLAN-macos.md §6: onboarding (§4.2) without the UI, against
// temporary etds. scripts/mac-onboarding-test makes the directories and the
// wrappers, and passes them in the environment:
//   T          the temporary root
//   ETD_BIN    the directory with the freshly built etd and etd-ssh
//   LOGIN_SH   a login shell whose PATH starts with the wrapper `mm`
//              (`mm … --socket $T/mm.sock`): no etd here reaches the real node
//   REAL_MM    the real `mm`
//   ETD_VERSION  the version in Vendor/etd, as the app's bundle says it
//   OLD_ETD_BIN  optional: a directory with an older etd (section 12)
//   OTHER_REV_ETD_BIN  optional: the same etd built under another revision
//              (section 13)
import ETOnboarding
import EtLink
import Foundation

let env = ProcessInfo.processInfo.environment
let root = URL(fileURLWithPath: env["T"]!)
let etdBin = URL(fileURLWithPath: env["ETD_BIN"]!)
let loginShell = env["LOGIN_SH"]!
let etd = etdBin.appendingPathComponent("etd")
let etdVersion = env["ETD_VERSION"]!

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
    if !ok { failures += 1 }
}

/// One temporary etd: its ETD_HOME, socket, HOME and log.
struct Place {
    let name: String
    var program = etd
    var dir: URL { root.appendingPathComponent(name) }
    var environment: [String: String] {
        [
            "ETD_HOME": dir.appendingPathComponent("etd").path,
            "ETD_SOCKET": root.appendingPathComponent("\(name).sock").path,
            // etd asks the node itself too, not only by `mm`.
            "ETD_MM_SOCKET": root.appendingPathComponent("mm.sock").path,
            "HOME": dir.appendingPathComponent("home").path,
            "SHELL": loginShell,
            "MM_CONFIG_DIR": dir.appendingPathComponent("mm-config").path,
            "ETD_LOG_FILE": dir.appendingPathComponent("etd.log").path,
        ]
    }
    var cli: EtdCLI { EtdCLI(executable: program, environment: environment) }
}

/// etds this test started; the shell kills them too if the test dies.
var started: [Process] = []
func startEtd(_ place: Place) throws {
    for sub in ["etd", "home"] {
        try FileManager.default.createDirectory(at: place.dir.appendingPathComponent(sub), withIntermediateDirectories: true)
    }
    let process = Process()
    process.executableURL = place.program
    var e = ProcessInfo.processInfo.environment
    e["TMUX"] = nil
    e["TMUX_PANE"] = nil
    e.merge(place.environment) { _, new in new }
    process.environment = e
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    started.append(process)
    try "\(process.processIdentifier)\n".appendLine(to: root.appendingPathComponent("pids"))
    for _ in 0..<100 {
        if (try? place.cli.status())?.running == true { return }
        Thread.sleep(forTimeInterval: 0.2)
    }
    throw EtdCLI.Failure(command: "start etd (\(place.name))", status: -1, output: "not running after 20 s; see \(place.dir.path)/etd.log")
}

func stopEtd(_ place: Place) {
    for p in started where p.isRunning && p.environment?["ETD_HOME"] == place.environment["ETD_HOME"] {
        p.terminate()
        p.waitUntilExit()
    }
}

extension String {
    func appendLine(to url: URL) throws {
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(utf8))
        } else {
            try write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

func run() async throws {
    let hub = Place(name: "hub")
    let mac = Place(name: "mac")
    let hostName = ProcessInfo.processInfo.hostName

    print("1. The hub (an existing network)")
    try startEtd(hub)
    let hubStatus = try hub.cli.status()
    check(hubStatus.running && hubStatus.id != nil, "hub etd runs, id \(hubStatus.id?.prefix(8) ?? "?")")

    print("2. Look (§4.2 step 1): no etd on the new Mac")
    let before = try mac.cli.status()
    check(!before.running, "status says not running")
    check(Onboarding.plan(for: before) == .install, "plan: install")

    print("3. Make this Mac a machine (step 2): etd, then `etd install --no-service`")
    // The app registers its SMAppService agent here; the test starts etd itself.
    try startEtd(mac)
    let running = try mac.cli.status()
    check(running.running, "etd runs (pid \(running.pid ?? 0))")
    check(running.version == etdVersion, "a new install runs the bundled etd \(etdVersion): \(running.version ?? "?")")
    check(running.isAlone, "its network has only itself")
    // For section 10: etd looks for the archives once a minute.
    _ = try mac.cli.run(["logbook", "archive", "on"])
    // etd picks the startup file from $SHELL (zsh: ~/.zshenv, in the temporary HOME).
    var installEnv = mac.environment
    installEnv["SHELL"] = "/bin/zsh"
    // It must see the Mac's own node: with none, it loads one into launchd.
    installEnv["ETD_MM_SOCKET"] = nil
    let install = try EtdCLI(executable: etd, environment: installEnv).installManymux()
    let zshenv = (try? String(contentsOf: mac.dir.appendingPathComponent("home/.zshenv"), encoding: .utf8)) ?? ""
    check(zshenv.contains("MM_SSH='\(etdBin.appendingPathComponent("etd-ssh").path)'"), "MM_SSH points at the bundled etd-ssh")
    check(install.contains("--no-service"), "install --no-service: \(install.split(separator: "\n").last ?? "")")
    let plists = (try? FileManager.default.contentsOfDirectory(atPath: mac.dir.appendingPathComponent("home/Library/LaunchAgents").path)) ?? []
    check(plists.isEmpty, "no LaunchAgent written: the app's agent runs etd, and the Mac has its node \(plists)")

    print("4. Join a network (§4.3) with a phone link: refused with a reason")
    let phoneLink = try hub.cli.invite(machine: false)
    do {
        _ = try mac.cli.join(phoneLink, name: "test-mac")
        check(false, "joining with a phone link fails")
    } catch let error as EtdCLI.Failure {
        let words = Onboarding.explainJoinFailure(error.output)
        check(words.contains("for a phone"), "explained: \(words)")
    }

    print("5. Join a network with a machine link")
    let machineLink = try hub.cli.invite(machine: true)
    let joined = try mac.cli.join(machineLink, name: "test-mac")
    check(joined.contains("joined the network"), joined.split(separator: "\n").first.map(String.init) ?? "")
    var afterJoin = try mac.cli.status()
    for _ in 0..<50 where afterJoin.isAlone {
        try await Task.sleep(for: .milliseconds(200))
        afterJoin = try mac.cli.status()
    }
    check(!afterJoin.isAlone, "the new Mac's network has the hub")
    check(afterJoin.machineName == "test-mac", "this machine's name: \(afterJoin.machineName ?? "?")")

    print("6. Pair the app (step 4)")
    let link = try await Link.start(secretKey: generateSecretKey(), relays: [])
    let deviceLink = try mac.cli.invite(machine: false)
    let deviceName = Onboarding.deviceName(machine: afterJoin.machineName ?? "test-mac")
    let paired = try await link.pair(url: deviceLink, deviceName: deviceName)
    check(paired.endpointId == afterJoin.id, "paired with the new Mac's etd as \"\(deviceName)\"")
    let own = try await link.connect(endpointId: paired.endpointId, relayUrl: paired.relayUrl)
    var names: [String] = []
    for _ in 0..<50 {
        names = try await own.network().members.map(\.name).sorted()
        if names.contains(deviceName) && names.count >= 3 { break }
        try await Task.sleep(for: .milliseconds(200))
    }
    let hubName = hubStatus.machineName ?? hostName
    check(names.contains(hubName) && names.contains("test-mac") && names.contains(deviceName),
          "Link.network(): \(names.joined(separator: ", "))")

    print("7. ExecOn from the hub to the new Mac")
    // The new member reaches the hub when the two machines sync the network.
    let began = Date()
    var hubKnows = false
    for _ in 0..<150 {
        if let members = try? hub.cli.status().network?.members.map(\.name), members.contains(deviceName) {
            hubKnows = true
            break
        }
        try await Task.sleep(for: .milliseconds(200))
    }
    check(hubKnows, String(format: "the hub lists \"\(deviceName)\" (after %.1f s)", Date().timeIntervalSince(began)))
    let hubHost = try await link.connect(endpointId: hubStatus.id!, relayUrl: nil)
    var output = ""
    var lastError = ""
    for _ in 0..<20 {
        do {
            let result = try await hubHost.execOn(machine: "test-mac", script: "hostname")
            output = String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            lastError = "exit \(result.exitCode.map(String.init) ?? "?")"
            if !output.isEmpty { break }
        } catch {
            lastError = "\(error)"
        }
        try await Task.sleep(for: .milliseconds(500))
    }
    if output.isEmpty { print("        last: \(lastError)") }
    check(!output.isEmpty, "hostname on test-mac: \(output)")
    hubHost.close()
    own.close()

    print("8. A CLI-style setup (`etd install`): detected, then taken over")
    let cliPlace = Place(name: "cli")
    try startEtd(cliPlace)
    let agents = cliPlace.dir.appendingPathComponent("home/Library/LaunchAgents")
    try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
    // The plist `etd install` writes, by its marker and program path.
    try """
    <?xml version="1.0" encoding="UTF-8"?>
    <!-- Installed by etd install -->
    <plist version="1.0"><dict><key>Label</key><string>xyz.ericsharma.etd</string>
    <key>ProgramArguments</key><array><string>\(etd.resolvingSymlinksInPath().path)</string></array></dict></plist>
    """.write(to: agents.appendingPathComponent("xyz.ericsharma.etd.plist"), atomically: true, encoding: .utf8)
    let cliStatus = try cliPlace.cli.status()
    check(Onboarding.plan(for: cliStatus) == .useExisting(.cli, canTakeOver: true), "plan: use it, offer the takeover (manager \(cliStatus.resolvedManager.rawValue))")
    // Takeover: the app runs `etd uninstall` (launchctl, so not here: stop it
    // and remove its plist), then starts etd as its own agent, same ETD_HOME.
    stopEtd(cliPlace)
    try FileManager.default.removeItem(at: agents.appendingPathComponent("xyz.ericsharma.etd.plist"))
    try startEtd(cliPlace)
    let taken = try cliPlace.cli.status()
    check(taken.id == cliStatus.id, "same id after the takeover")
    check(taken.network?.name == cliStatus.network?.name, "same network (\(taken.network?.name ?? "?"))")

    print("9. The machine name rules")
    check(Onboarding.machineName(fromHost: "Eric's MacBook Air.local") == "Erics-MacBook-Air", "host name → Erics-MacBook-Air")
    check(!Onboarding.isValidMachineName("m1 air") && Onboarding.isValidMachineName("m1-air"), "names with spaces are refused")

    try await logbook(of: mac, as: "test-mac", link: link, id: paired.endpointId, relay: paired.relayUrl)
    try await twoPages(link: link)
    if let old = env["OLD_ETD_BIN"], !old.isEmpty {
        try await olderEtd(URL(fileURLWithPath: old).appendingPathComponent("etd"), link: link)
    } else {
        print("12. An older etd: not checked (no OLD_ETD_BIN)")
    }
    if let other = env["OTHER_REV_ETD_BIN"], !other.isEmpty {
        try await loginItemRestart(URL(fileURLWithPath: other).appendingPathComponent("etd"), link: link)
    } else {
        print("13. E.T.'s login item, by build: not checked (no OTHER_REV_ETD_BIN)")
    }
}

// MARK: - The login item's restart (Board #401)

/// An etd of the app's version but of another commit runs, as after an app
/// update between two commits of one release. The app's restart (EtdRestart,
/// with stop and start here in place of launchctl) puts the bundled build in
/// its place and checks it; a build that does not come up is a failure.
func loginItemRestart(_ program: URL, link: Link) async throws {
    let old = Place(name: "rev", program: program)
    let new = Place(name: "rev")
    try startEtd(old)
    let before = try old.cli.status()
    let bundled = try EtdCLI(executable: etd).build()
    print("13. E.T.'s login item, by build: etd \(EtdRestart.describe(EtdRestart.build(of: before))) runs, the app has \(EtdRestart.describe(bundled))")
    check(before.version == bundled.version && before.revision != nil && before.revision != bundled.revision,
          "the same version, another revision")
    // What the app asks before a restart: managed sessions that run.
    let host = try await link.pair(url: try old.cli.invite(machine: false), deviceName: "test-app").connect(link)
    let managed = try await host.liveManaged()
    host.close()
    let running = managed?.sessions.filter { $0.state == "running" }.count ?? 0
    check(running == 0, "managed sessions that run: \(running) (\(managed == nil ? "no live.managed" : "asked over the link"))")
    let cli = old.cli
    let restarted = await EtdRestart.run(running: before, bundled: bundled, own: true, failed: nil, managed: { running },
                                         kickstart: { stopEtd(old); try startEtd(new) }, status: { try cli.status() })
    check(restarted == .restarted(from: EtdRestart.describe(EtdRestart.build(of: before)), to: EtdRestart.describe(bundled)),
          "restarted: \(restarted)")
    let after = try cli.status()
    check(after.revision == bundled.revision && after.id == before.id && after.pid != before.pid,
          "it runs the bundled revision, same id, another pid")
    let again = await EtdRestart.run(running: after, bundled: bundled, own: true, failed: nil, managed: { 0 },
                                     kickstart: { throw EtdCLI.Failure(command: "kickstart", status: 1, output: "not expected") },
                                     status: { try cli.status() })
    check(again == .current, "the same build again: nothing to do (\(again))")
    // The app's bundle says the other build, but launchd starts this one again.
    let otherBuild = EtdRestart.build(of: before)
    let failed = await EtdRestart.run(running: after, bundled: otherBuild, own: true, failed: nil, managed: { 0 },
                                      kickstart: { stopEtd(new); try startEtd(new) }, status: { try cli.status() }, tries: 10)
    if case .failed(let why) = failed {
        check(why.contains("did not come up"), "a build that does not come up is a failure: \(why)")
    } else {
        check(false, "a build that does not come up is a failure: \(failed)")
    }
    stopEtd(new)
}


// MARK: - The Logbook (Board #346)

typealias Session = (id: String, agent: String, last: Int)

/// The overview JSON's sessions, as the app's Logbook gets them.
func overview(_ host: RemoteHost) async throws -> [Session] {
    let json = try await host.logbookOverview(since: 0)
    let all = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
    return (all?["sessions"] as? [[String: Any]] ?? []).map {
        (($0["key"] as? String ?? "").split(separator: "/").last.map(String.init) ?? "", $0["agent"] as? String ?? "", $0["last"] as? Int ?? 0)
    }
}

/// A session of Gemini CLI, as etd finds one: a process of that name in a
/// manymux session, and its transcript in the project's folder.
func logbook(of mac: Place, as machine: String, link: Link, id: String, relay: String?) async throws {
    print("10. The Logbook of a new Mac: a session of an agent that is not Claude")
    let files = FileManager.default
    let project = mac.dir.appendingPathComponent("home/project")
    try files.createDirectory(at: project, withIntermediateDirectories: true)
    // The process's folder has no symlink in it (/tmp is one).
    let real = realpath(project.path, nil)!
    defer { free(real) }
    let gemini = Process()
    gemini.executableURL = URL(fileURLWithPath: env["REAL_MM"]!)
    gemini.arguments = ["new", "--socket", root.appendingPathComponent("mm.sock").path, "-d", "-n", "gemini",
                        "/bin/zsh", "-fc", "exec -a gemini /bin/sleep 120"]
    gemini.currentDirectoryURL = project
    var e = ProcessInfo.processInfo.environment
    e.merge(mac.environment) { _, new in new }
    gemini.environment = e
    gemini.standardOutput = FileHandle.nullDevice
    try gemini.run()
    gemini.waitUntilExit()
    check(gemini.terminationStatus == 0, "a manymux session runs `gemini`")

    let session = "0b2f6c1e-7a57-4a11-9f0e-346346346346"
    let chats = mac.dir.appendingPathComponent("home/.gemini/tmp/project/chats")
    try files.createDirectory(at: chats, withIntermediateDirectories: true)
    try String(cString: real).write(to: chats.deletingLastPathComponent().appendingPathComponent(".project_root"), atomically: true, encoding: .utf8)
    let lines = [
        #"{"sessionId":"\#(session)","projectHash":"p","startTime":"2026-12-26T10:00:00.000Z","kind":"main"}"#,
        #"{"id":"u","timestamp":"2026-12-26T10:00:01.000Z","type":"user","content":[{"text":"Name the file"}]}"#,
        #"{"id":"r","timestamp":"2026-12-26T10:00:02.000Z","type":"gemini","content":"notes.md"}"#,
    ]
    // Not older than the process, in whole seconds.
    try await Task.sleep(for: .seconds(1))
    try (lines.joined(separator: "\n") + "\n")
        .write(to: chats.appendingPathComponent("session-2026-12-26T10-00-0b2f6c1e.jsonl"), atomically: true, encoding: .utf8)

    let host = try await link.connect(endpointId: id, relayUrl: relay)
    defer { host.close() }
    var found: LogEntry?
    let began = Date()
    while found == nil, Date().timeIntervalSince(began) < 90 {
        found = try? await host.logbookSessions(since: 0).first { $0.key.sessionId == session && $0.bytes > 0 }
        if found == nil { try await Task.sleep(for: .milliseconds(500)) }
    }
    check(found != nil, String(format: "its transcript is in the archive (after %.0f s)", Date().timeIntervalSince(began)))
    guard let found else { return }
    check(found.key.machine == machine && found.mmSession == "gemini", "from \(found.key.machine)/\(found.mmSession)")
    let listed = try await overview(host).first { $0.id == session }
    check(listed?.agent == "gemini", "the overview says whose it is: \(listed?.agent ?? "not there")")
    let chunk = try await host.logbookFollow(key: found.key, from: 0).next()
    check(chunk.lines == lines, "\(chunk.lines.count) lines come back as they were written")
}

/// An archive with these transcripts, before its etd starts; the first is
/// the oldest.
func seed(_ place: Place, machine: String, ids: [String]) throws {
    let folder = place.dir.appendingPathComponent("etd/logbook/\(machine)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var entries: [String: Any] = [:]
    for (i, id) in ids.enumerated() {
        let line = #"{"type":"user","uuid":"u\#(i)","timestamp":"2026-12-26T10:00:00.000Z","message":{"role":"user","content":"Prompt \#(i)"}}"# + "\n"
        try Data(line.utf8).write(to: folder.appendingPathComponent("\(id).jsonl"))
        let time = 1_766_000_000 + i
        entries["\(machine)/\(id)"] = [
            "machine": machine, "session_id": id, "offset": line.utf8.count, "bytes": line.utf8.count,
            "first": time, "last": time, "changed": time,
            "meta": ["agent": "claude", "mm_session": "s\(i)", "cwd": "/src", "status": "gone"] as [String: Any],
        ] as [String: Any]
    }
    try JSONSerialization.data(withJSONObject: ["entries": entries])
        .write(to: folder.deletingLastPathComponent().appendingPathComponent("index.json"))
    try Data(#"{"archive":true}"#.utf8).write(to: place.dir.appendingPathComponent("etd/logbook.json"))
}

func twoPages(link: Link) async throws {
    print("11. An archive with more than one page (etd sends 5000 in one)")
    let place = Place(name: "pages")
    // The pages go by the id: the oldest is the last one of the second page.
    let ids = (0..<5003).map { String(format: "s%05d", 5002 - $0) }
    try seed(place, machine: "laptop", ids: ids)
    try startEtd(place)
    let host = try await link.pair(url: try place.cli.invite(machine: false), deviceName: "test-app").connect(link)
    defer { host.close() }
    let began = Date()
    let sessions = try await host.logbookSessions(since: 0)
    check(sessions.count == ids.count && Set(sessions.map(\.key.sessionId)).count == ids.count, "all \(sessions.count) sessions, each once")
    check(sessions.min { $0.last < $1.last }?.key.sessionId == ids[0], "the oldest one is there")
    let all = try await overview(host)
    check(all.count == ids.count && all.last?.id == ids[0] && all.first?.id == ids.last, "the overview too, the newest first")
    print(String(format: "        both lists in %.1f s", Date().timeIntervalSince(began)))
}

func olderEtd(_ program: URL, link: Link) async throws {
    // As install.sh puts it there: etd and etd-ssh in the owner's folder.
    let bin = root.appendingPathComponent("old/bin")
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    for name in ["etd", "etd-ssh"] {
        try FileManager.default.copyItem(at: program.deletingLastPathComponent().appendingPathComponent(name), to: bin.appendingPathComponent(name))
    }
    let place = Place(name: "old", program: bin.appendingPathComponent("etd"))
    let ids = ["a1", "a2", "a3"]
    try seed(place, machine: "laptop", ids: ids)
    try startEtd(place)
    let before = try place.cli.status()
    print("12. An older etd (\(before.version ?? "?")): the app reads it, then it is updated")
    check(before.version != nil && before.version != etdVersion, "it is not etd \(etdVersion)")
    let paired = try await link.pair(url: try place.cli.invite(machine: false), deviceName: "test-app")
    let host = try await paired.connect(link)
    try await reads(host, ids: ids)
    host.close()

    // As the app does after its own update: its etd in place of the old one.
    let (cli, now) = (place.cli, place)
    let result = try EtdUpdate.run(old: cli, bundled: EtdCLI(executable: etd, environment: place.environment), start: {
        stopEtd(now)
        try startEtd(now)
    }, isUp: { version in (try? cli.status())?.version == version })
    check(result == .updated(from: before.version ?? "?", to: etdVersion), "the installed etd is replaced: \(result)")
    let signed = Process()
    signed.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    signed.arguments = ["--verify", "--strict", cli.executable.path]
    try signed.run()
    signed.waitUntilExit()
    check(signed.terminationStatus == 0, "its signature is whole")
    let after = try place.cli.status()
    check(after.version == etdVersion, "after the update it runs \(after.version ?? "?")")
    check(after.id == before.id && after.network?.name == before.network?.name, "same id, same network")
    let again = try await paired.connect(link)
    defer { again.close() }
    try await reads(again, ids: ids)
}

func reads(_ host: RemoteHost, ids: [String]) async throws {
    let sessions = try await host.logbookSessions(since: 0)
    check(sessions.map(\.key.sessionId).sorted() == ids, "sessions: \(sessions.count)")
    let all = try await overview(host)
    check(all.map(\.id) == ids.reversed(), "overview: \(all.count), the newest first")
    let signals = try await host.logbookSignals(since: 0)
    check(signals.contains("signals"), "signals")
    let chunk = try await host.logbookFollow(key: sessions[0].key, from: 0).next()
    check(chunk.lines.count == 1 && chunk.lines[0].contains("Prompt"), "a transcript")
    let board = try await host.board(json: #"{"by":{"kind":"you"},"op":{"op":"overview"}}"#)
    check(board.contains(#""reply":"overview""#), "the Board answers: \(board.prefix(40))…")
}

extension Paired {
    /// The machine restarts, or its invite is just used: a few tries.
    func connect(_ link: Link) async throws -> RemoteHost {
        for _ in 0..<20 {
            if let host = try? await link.connect(endpointId: endpointId, relayUrl: relayUrl) { return host }
            try await Task.sleep(for: .milliseconds(500))
        }
        return try await link.connect(endpointId: endpointId, relayUrl: relayUrl)
    }
}

do {
    try await run()
} catch {
    print("  FAIL  \(error)")
    failures += 1
}
for p in started where p.isRunning {
    p.terminate()
    p.waitUntilExit()
}
print(failures == 0 ? "PASS" : "FAILED: \(failures)")
exit(failures == 0 ? 0 : 1)
