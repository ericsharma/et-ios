import ETCore
import AppKit
import ETOnboarding
import Foundation
import Observation
import ServiceManagement

/// First start and every start after (docs/PLAN-macos.md §4.2): this Mac as
/// a machine (etd + manymux), its network, and the app paired with its own
/// etd. Each step is idempotent.
@MainActor @Observable
final class Setup {
    enum Stage: Equatable {
        /// Running `etd status`.
        case looking
        /// The login item waits for the user in System Settings → Login Items.
        case needsApproval
        /// Registering the login item, installing manymux, pairing…
        case working(String)
        /// This Mac's network has only itself: Start a new network / Join (§4.3).
        case chooseNetwork
        /// After Start a new network: the QR code for the phone, or Skip.
        case addPhone
        /// The Machines screen.
        case done
        case failed(String)
    }

    private(set) var stage: Stage = .looking
    /// Who runs etd here (D4), for the onboarding and Settings.
    private(set) var manager: EtdStatus.Manager?
    private(set) var status: EtdStatus?
    /// Steps already done, with a check mark on the onboarding screen.
    private(set) var steps: [String] = []
    /// An etd from `etd install` runs: offer "Let E.T. manage etd".
    private(set) var canTakeOver = false
    /// Join a network: filled by an opened `et://pair` link.
    var joinLink = ""
    var joinName = ""
    private(set) var joinError: String?
    private(set) var isJoining = false
    private(set) var phoneInvite: String?

    @ObservationIgnored private let fleet: Fleet
    @ObservationIgnored private var approvalTask: Task<Void, Never>?
    /// "Let E.T. manage etd" waits for the login item's approval.
    @ObservationIgnored private var takingOver = false

    /// The login item, and a second one that names etd by its full path in
    /// /Applications. macOS 26 sometimes registers the first without its app
    /// (after a move from Downloads): the status is "enabled", but launchd
    /// cannot find `Contents/MacOS/etd` (exit 78) until the Mac restarts, also
    /// when it is registered again. Only one is registered at a time (Board #104).
    nonisolated private static let bundleLabel = "xyz.ericsharma.et.etd"
    nonisolated private static let pathLabel = "xyz.ericsharma.et.etd.path"
    /// The path in the second login item's plist.
    private static let pathAgentApp = "/Applications/E.T..app"

    private static func agent(_ label: String) -> SMAppService {
        SMAppService.agent(plistName: "\(label).plist")
    }

    /// The label in use: the second login item only while it is registered.
    private static var agentLabel: String {
        switch agent(pathLabel).status {
        case .enabled, .requiresApproval: pathLabel
        default: bundleLabel
        }
    }

    static var agent: SMAppService { agent(agentLabel) }

    /// The bundled CLI; nil in a build without it.
    let cli: EtdCLI? = Bundle.main.url(forAuxiliaryExecutable: "etd").map { EtdCLI(executable: $0) }

    /// The bundled etd's version, written by scripts/bundle-etd-mac.sh.
    static let bundledEtdVersion: String? = resource("etd-version")
    /// The Vendor/etd commit this app was built with (scripts/bundle-etd-mac.sh).
    static let pinnedEtd: String? = resource("etd-pin")

    private static func resource(_ name: String) -> String? {
        Bundle.main.url(forResource: name, withExtension: nil)
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The bundled etd's build (`etd version --json`).
    private(set) var bundledBuild: EtdBuild?
    /// Why E.T.'s login item does not run the bundled build yet: managed
    /// sessions run, or its restart failed. Settings shows it, with Restart Now.
    private(set) var etdPending: String?
    @ObservationIgnored private var restartRetry: Task<Void, Never>?
    /// A bundled build whose restart failed: not tried again until another
    /// build, or the owner's Restart Now (Board #401).
    private static let failedRestartKey = "etd.restartFailed"

    /// A development build whose etd is not the pinned one: from a local
    /// Vendor/etd, kept in sight (Board #401).
    var etdOverride: String? {
        guard let pin = Self.pinnedEtd, let revision = bundledBuild?.revision, revision != pin else { return nil }
        return "a local etd, not the pin \(pin.prefix(7))"
    }

    /// The app at its place, not a build in Xcode's folder or one that macOS
    /// runs from a copy: only this one changes the etd outside it.
    private static let isInstalled = ["/Applications/", NSHomeDirectory() + "/Applications/"]
        .contains { Bundle.main.bundlePath.hasPrefix($0) }

    init(fleet: Fleet) {
        self.fleet = fleet
        joinName = Onboarding.machineName(fromHost: Host.current().localizedName ?? ProcessInfo.processInfo.hostName)
    }

    // MARK: - The steps

    func start() {
        #if DEBUG
        // --stage <name>: show one onboarding screen, run nothing (layout checks).
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--stage"), args.indices.contains(i + 1) {
            steps = ["etd runs as E.T.'s login item", "manymux is set up"]
            switch args[i + 1] {
            case "approval": stage = .needsApproval
            case "join": joinLink = "et://pair?t=EXAMPLE"; stage = .chooseNetwork
            case "phone": phoneInvite = "et://pair?t=EXAMPLE-QR"; stage = .addPhone
            case "takeover": canTakeOver = true; stage = .working("Connecting…")
            // The windows as when set up, for snapshots with a copied hub.
            case "done": stage = .done
            default: stage = .chooseNetwork
            }
            return
        }
        #endif
        Task { await look() }
    }

    private func look() async {
        guard let cli else {
            stage = .failed("This build of E.T. has no etd inside it.")
            return
        }
        stage = .looking
        if bundledBuild == nil { bundledBuild = try? await Self.offMain { try cli.build() } }
        do {
            let status = try await Self.offMain { try cli.status() }
            self.status = status
            manager = status.running ? status.resolvedManager : nil
            fleet.log.add("etd: \(status.running ? "runs, managed by \(status.resolvedManager.rawValue), version \(status.version ?? "?")" : "not running")")
            switch Onboarding.plan(for: status) {
            case .install:
                await install(cli)
            case .ownEtd:
                await ensureAgent()
                await restartIfOld(cli, running: status)
                await updateCommand(cli)
                await setUpManymux(cli)
                await refreshHooks(cli)
                await afterEtd(cli)
            case .useExisting(let manager, let takeOver):
                let settings = takeOver ? Self.serviceSettings() : []
                canTakeOver = takeOver && settings.isEmpty
                if !settings.isEmpty { fleet.log.add("etd keeps its own service, for its settings: \(settings.joined(separator: ", "))") }
                if manager == .cli {
                    steps.append("etd runs here, from \(manager.label). E.T. uses it and keeps it up to date.")
                    await updateInstalled(cli, status: status)
                } else {
                    steps.append("etd runs here, managed by \(manager.label). E.T. uses it and installs nothing.")
                }
                await afterEtd(cli)
            }
        } catch {
            stage = .failed("Couldn't ask etd: \(error)")
        }
    }

    /// No etd: the login item, then manymux.
    private func install(_ cli: EtdCLI) async {
        stage = .working("Making this Mac a machine…")
        await ensureAgent()
        guard Self.agent.status == .enabled else {
            // needsApproval: waitForApproval goes on. Else registering failed.
            if stage != .needsApproval {
                stage = .failed("macOS didn't turn on E.T.'s login item (\(Self.describe(Self.agent.status))). Open System Settings → General → Login Items, turn E.T. on, then Try Again.")
            }
            return
        }
        guard await startEtd(cli) else {
            // needsApproval: the other login item asked; waitForApproval goes on.
            if stage != .needsApproval {
                stage = .failed("etd didn't start. Restart this Mac, then open E.T. again.")
            }
            return
        }
        steps.append("etd runs as E.T.'s login item")
        await setUpManymux(cli)
        await afterEtd(cli)
    }

    /// Waits for etd; when launchd cannot find it, once more with the other
    /// login item.
    private func startEtd(_ cli: EtdCLI) async -> Bool {
        let label = Self.agentLabel
        if await waitForEtd(cli, stopIfBroken: label) { return true }
        guard await Self.isBroken(label), await useOtherAgent(than: label) else { return false }
        return await waitForEtd(cli, stopIfBroken: Self.agentLabel)
    }

    /// Registers the other login item in place of `label`, which launchd
    /// cannot start. False: it is not on (yet).
    private func useOtherAgent(than label: String) async -> Bool {
        let other = label == Self.bundleLabel ? Self.pathLabel : Self.bundleLabel
        guard other == Self.bundleLabel || Bundle.main.bundlePath == Self.pathAgentApp else { return false }
        fleet.log.add("launchd cannot find etd (\(label)): using \(other)")
        do {
            try await Self.agent(label).unregister()
            try Self.agent(other).register()
        } catch {
            fleet.log.add("Login item \(other): \(error)")
        }
        await ensureAgent()
        return Self.agent.status == .enabled
    }

    /// launchd's last try found no program for this login item (EX_CONFIG).
    private static func isBroken(_ label: String) async -> Bool { await job(label) == .broken }

    private static func job(_ label: String) async -> EtdSetup.Job {
        let output = try? await offMain {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["print", "gui/\(getuid())/\(label)"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        return output.map(EtdSetup.job) ?? .untried
    }

    /// Registers the login item; asks for approval when macOS wants it.
    private func ensureAgent() async {
        let agent = Self.agent
        if agent.status != .enabled {
            do {
                try agent.register()
                fleet.log.add("Login item registered: \(Self.describe(agent.status))")
            } catch {
                fleet.log.add("Login item: \(error) (\(Self.describe(agent.status)))")
            }
        }
        if agent.status == .requiresApproval {
            stage = .needsApproval
            waitForApproval()
        }
    }

    /// After an app update the login item still runs the etd it started
    /// with; launchd restarts it on the new binary (KeepAlive). By build, not
    /// only by version: two commits of one version are two etds (Board #401).
    /// Only E.T.'s own login item with its program in this bundle: an etd
    /// from Nix, brew, the CLI or another copy of E.T. is left alone. It waits
    /// while managed sessions run (a restart ends them), and a build that did
    /// not come up is not tried again. `force`: the owner's Restart Now.
    private func restartIfOld(_ cli: EtdCLI, running status: EtdStatus, force: Bool = false) async {
        guard let build = try? await Self.offMain({ try cli.build() }) else { return }
        bundledBuild = build
        let own = EtdRestart.isOwn(status, loginItemOn: Self.agent.status == .enabled, bundlePath: Bundle.main.bundlePath)
        let label = Self.agentLabel
        let result = await EtdRestart.run(
            running: status, bundled: build, own: own, force: force,
            failed: UserDefaults.standard.string(forKey: Self.failedRestartKey),
            managed: { [fleet] in await fleet.runningManagedSessions() },
            starting: { [weak self] in await self?.updating() },
            kickstart: { try await Self.offMain { try Self.kickstartAgent(label) } },
            status: { try await Self.offMain { try cli.status() } })
        etdPending = nil
        switch result {
        case .current: break
        case .leftAlone(let why): fleet.log.add("etd not restarted: \(why)")
        case .restarted(let from, let to):
            UserDefaults.standard.removeObject(forKey: Self.failedRestartKey)
            fleet.log.add("etd restarted: \(from) -> \(to)")
            if let now = try? await Self.offMain({ try cli.status() }) {
                self.status = now
                manager = now.resolvedManager
            }
        case .waiting(let why):
            etdPending = "etd \(EtdRestart.describe(build)) takes over when nothing holds it: \(why)."
            fleet.log.add("etd restart waits: \(why)")
            retryRestart(cli)
            return
        case .failed(let why):
            UserDefaults.standard.set(EtdRestart.mark(build), forKey: Self.failedRestartKey)
            etdPending = "etd \(EtdRestart.describe(build)) didn't take over: \(why). See ~/Library/Logs/etd.log."
            fleet.log.add("etd restart failed: \(why)")
        }
        // After the run: cancelling the retry that called this ends nothing.
        restartRetry?.cancel()
        restartRetry = nil
    }

    /// While the restart waits: again every 2 minutes.
    private func retryRestart(_ cli: EtdCLI) {
        restartRetry?.cancel()
        restartRetry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, let status = try? await Self.offMain({ try cli.status() }) else { return }
            await self?.restartIfOld(cli, running: status)
        }
    }

    /// Settings' Restart Now: also while managed sessions run, and after a
    /// failed try. Never an etd that is not E.T.'s own.
    func restartEtdNow() {
        guard let cli else { return }
        restartRetry?.cancel()
        restartRetry = nil
        Task {
            guard let status = try? await Self.offMain({ try cli.status() }) else { return }
            await restartIfOld(cli, running: status, force: true)
        }
    }

    /// The onboarding screen says so; Settings' Restart Now leaves the
    /// Machines screen as it is.
    private func updating() {
        if stage != .done { stage = .working("Updating etd…") }
    }

    // MARK: - An etd outside the app (docs/PLAN-macos.md §4.4)

    /// An etd from `etd install` gets the app's, when that is newer. Its
    /// service, settings, key and network stay; the old one is back if the
    /// new one does not start.
    private func updateInstalled(_ cli: EtdCLI, status: EtdStatus) async {
        guard Self.isInstalled, let exe = status.exe else { return }
        // The app's own login item can only wait next to this etd, and
        // `etd install` would leave etd to it.
        if Self.agent.status == .enabled {
            do {
                try await Self.agent.unregister()
                fleet.log.add("E.T.'s login item is off: etd runs from `etd install`")
            } catch {
                fleet.log.add("Login item: \(error)")
                return
            }
        }
        let old = EtdCLI(executable: URL(fileURLWithPath: exe))
        if let new = Self.bundledEtdVersion, let running = status.version, EtdBuild(version: new).isNewer(than: running) {
            stage = .working("Updating etd…")
            await update(old, from: cli, start: { _ = try old.install() }, isUp: { version in
                for _ in 0..<60 {
                    if let now = try? cli.status(), now.running, now.version == version { return true }
                    Thread.sleep(forTimeInterval: 0.5)
                }
                return false
            })
            if let now = try? await Self.offMain({ try cli.status() }) { self.status = now }
        }
        await refreshHooks(old)
    }

    /// The app runs etd, and the `etd` command is still install.sh's: the
    /// Terminal and Claude Code's hooks use that one.
    private func updateCommand(_ cli: EtdCLI) async {
        let command = URL(fileURLWithPath: NSHomeDirectory() + "/.local/bin/etd")
        guard Self.isInstalled, FileManager.default.fileExists(atPath: command.path) else { return }
        await update(EtdCLI(executable: command), from: cli, start: {}, isUp: { _ in true })
    }

    private func update(_ old: EtdCLI, from cli: EtdCLI, start: @escaping @Sendable () throws -> Void,
                        isUp: @escaping @Sendable (String) -> Bool) async {
        let path = old.executable.path
        do {
            switch try await Self.offMain({ try EtdUpdate.run(old: old, bundled: cli, start: start, isUp: isUp) }) {
            case .current: break
            case .updated(let from, let to):
                fleet.log.add("\(path): etd \(from) -> \(to)")
                steps.append("etd is updated to \(to)")
            case .skipped(let why): fleet.log.add("etd not updated: \(why)")
            case .restored(let why):
                fleet.log.add("\(path): the new etd did not start, the old one is back: \(why)")
                steps.append("etd could not be updated; the one before runs")
            }
        } catch {
            fleet.log.add("\(path): etd not updated: \(error)")
        }
    }

    /// A new etd can have new hooks for Claude Code: they are added once for
    /// each build, and only where the owner has etd's hooks.
    private func refreshHooks(_ etd: EtdCLI) async {
        let folder = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? NSHomeDirectory() + "/.claude"
        guard Self.isInstalled, let settings = FileManager.default.contents(atPath: folder + "/settings.json"),
              EtdSetup.hasClaudeHooks(settings), let build = try? await Self.offMain({ try etd.build() }) else { return }
        let key = "etd.hooks", mark = "\(build.version) \(build.revision ?? "")"
        guard UserDefaults.standard.string(forKey: key) != mark else { return }
        do {
            let output = try await Self.offMain { try etd.run(["hook", "install"]) }
            fleet.log.add("etd hook install: \(output.split(separator: "\n").joined(separator: " | "))")
            UserDefaults.standard.set(mark, forKey: key)
        } catch {
            fleet.log.add("etd hook install failed: \(error)")
        }
    }

    /// `launchctl kickstart -k gui/<uid>/<label>`.
    nonisolated private static func kickstartAgent(_ label: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["kickstart", "-k", "gui/\(getuid())/\(label)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw EtdCLI.Failure(command: "launchctl kickstart", status: process.terminationStatus, output: output)
        }
    }

    /// Polls until the user turns E.T. on in Login Items.
    private func waitForApproval() {
        approvalTask?.cancel()
        approvalTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if Self.agent.status == .enabled {
                    fleet.log.add("Login item approved")
                    if takingOver { await moveEtd() } else { await look() }
                    return
                }
            }
        }
    }

    func openLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// `version`: also until that etd answers, not the one before it (`not`:
    /// its pid, as the version can be the same).
    /// `stopIfBroken`: give up at once when launchd cannot find that login item's etd.
    private func waitForEtd(_ cli: EtdCLI, version: String? = nil, not oldPid: Int? = nil,
                            stopIfBroken label: String? = nil) async -> Bool {
        for _ in 0..<60 {
            if let status = try? await Self.offMain({ try cli.status() }), status.running,
               version == nil || status.version == version, oldPid == nil || status.pid != oldPid {
                self.status = status
                manager = status.resolvedManager
                return true
            }
            if let label, await Self.isBroken(label) { return false }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return false
    }

    /// mm, the node's LaunchAgent and MM_SSH (`etd install --no-service`).
    /// Again at each start: an app that moved needs a new MM_SSH path.
    private func setUpManymux(_ cli: EtdCLI) async {
        stage = .working("Setting up manymux…")
        do {
            let output = try await Self.offMain { try cli.installManymux() }
            fleet.log.add("etd install --no-service: \(output.split(separator: "\n").joined(separator: " | "))")
            steps.append("manymux is set up")
        } catch {
            fleet.log.add("etd install --no-service failed: \(error)")
            steps.append("manymux: \(error)")
        }
    }

    /// The network, then the app's own pairing.
    private func afterEtd(_ cli: EtdCLI) async {
        let status: EtdStatus
        do {
            status = try await Self.offMain { try cli.status() }
        } catch {
            stage = .failed("Couldn't ask etd: \(error)")
            return
        }
        self.status = status
        if status.isAlone && manager == .app {
            stage = .chooseNetwork
            return
        }
        await pairApp(cli, status: status)
        if stage != .addPhone, case .working = stage { stage = .done }
    }

    /// `etd invite --url` → `Link.pair(url, "<machine> app")`. Skipped when
    /// the app is already paired with this Mac's etd.
    private func pairApp(_ cli: EtdCLI, status: EtdStatus) async {
        guard let id = status.id else { return }
        if fleet.hub?.irohEndpointId == id {
            if fleet.phase == .unpaired { fleet.connect() }
            if case .working = stage {} else { stage = .working("Connecting…") }
            return
        }
        stage = .working("Pairing E.T. with this Mac…")
        let machine = status.machineName ?? Onboarding.machineName(fromHost: status.host ?? "mac")
        do {
            let url = try await Self.offMain { try cli.invite(machine: false) }
            let paired = try await IrohLink.shared.pair(url: url, deviceName: Onboarding.deviceName(machine: machine))
            fleet.log.add("Paired with \(machine) (\(paired.endpointId.prefix(8)))")
            fleet.adopt(name: machine, endpointId: paired.endpointId, relayURL: paired.relayURL)
            steps.append("E.T. is paired with \(machine)")
        } catch {
            stage = .failed("Pairing E.T. with this Mac failed: \(Fleet.describe(error))")
        }
    }

    // MARK: - Network choice (§4.3)

    /// Start a new network: this Mac's etd made one at its first start.
    func startNewNetwork() {
        guard let cli else { return }
        Task {
            stage = .working("Creating the network…")
            let status: EtdStatus
            do {
                status = try await Self.offMain { try cli.status() }
            } catch {
                stage = .failed("Couldn't ask etd: \(error)")
                return
            }
            await pairApp(cli, status: status)
            if case .failed = stage { return }
            phoneInvite = try? await Self.offMain { try cli.invite(machine: false) }
            stage = .addPhone
        }
    }

    /// A new phone link (they last 10 minutes).
    func refreshPhoneInvite() {
        guard let cli else { return }
        Task { phoneInvite = try? await Self.offMain { try cli.invite(machine: false) } }
    }

    func finishAddPhone() {
        stage = .done
    }

    /// An `et://pair` link opened from elsewhere: the Join field.
    func receive(link: String) {
        joinLink = link.trimmingCharacters(in: .whitespacesAndNewlines)
        joinError = nil
    }

    /// The clipboard holds an `et://pair` link: offer Paste.
    var clipboardLink: String? {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              text.hasPrefix("et://pair") else { return nil }
        return text
    }

    func join() {
        guard let cli, !isJoining else { return }
        let link = joinLink.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = joinName.trimmingCharacters(in: .whitespaces)
        guard Onboarding.isValidMachineName(name) else {
            joinError = "A machine name has only letters, digits, “.”, “_” and “-”."
            return
        }
        isJoining = true
        joinError = nil
        Task {
            defer { isJoining = false }
            do {
                let output = try await Self.offMain { try cli.join(link, name: name) }
                fleet.log.add("etd join: \(output.split(separator: "\n").joined(separator: " | "))")
                steps.append(output.split(separator: "\n").first.map(String.init) ?? "Joined")
                // etd takes the new network; wait until its status shows it.
                var status = try await Self.offMain { try cli.status() }
                for _ in 0..<50 where status.isAlone {
                    try? await Task.sleep(for: .milliseconds(200))
                    status = try await Self.offMain { try cli.status() }
                }
                self.status = status
                await pairApp(cli, status: status)
                if case .working = stage { stage = .done }
            } catch let error as EtdCLI.Failure {
                joinError = Onboarding.explainJoinFailure(error.output)
            } catch {
                joinError = "\(error)"
            }
        }
    }

    // MARK: - Let E.T. manage etd (D4, an `etd install` setup)

    private static let servicePlists = ["xyz.ericsharma.etd", "xyz.ericsharma.etd.manymux"]
        .map { URL(fileURLWithPath: NSHomeDirectory() + "/Library/LaunchAgents/\($0).plist") }

    /// What the service of `etd install` sets and E.T.'s login item cannot
    /// (own relays, a proxy): that etd stays where it is.
    private static func serviceSettings() -> [String] {
        FileManager.default.contents(atPath: servicePlists[0].path).map(EtdSetup.ownSettings) ?? []
    }

    /// Stops the CLI's etd (`etd uninstall`: its LaunchAgents, not the node)
    /// and runs the same etd home as E.T.'s login item: same key, same network.
    func takeOver() {
        guard canTakeOver, !takingOver else { return }
        takingOver = true
        Task { await moveEtd() }
    }

    /// The old etd stops only when launchd can start E.T.'s, and is back when
    /// E.T.'s does not come up.
    private func moveEtd() async {
        guard let cli, let exe = status?.exe else { return takingOver = false }
        stage = .working("Moving etd to E.T.…")
        await ensureAgent()
        // waitForApproval goes on.
        if stage == .needsApproval { return }
        takingOver = false
        guard await agentStarts() else {
            // The other login item can ask for its approval.
            if stage == .needsApproval { return takingOver = true }
            try? await Self.agent.unregister()
            stage = .failed("macOS can't start E.T.'s login item, so etd stays as it was. Restart this Mac, then try again.")
            return
        }
        let plists = Self.servicePlists.map { ($0, FileManager.default.contents(atPath: $0.path)) }
        do {
            let output = try await Self.offMain { try cli.uninstall() }
            fleet.log.add("etd uninstall: \(output.split(separator: "\n").joined(separator: " | "))")
            let label = Self.agentLabel
            try await Self.offMain { try Self.kickstartAgent(label) }
        } catch {
            fleet.log.add("Moving etd: \(error)")
        }
        if await waitForEtd(cli, stopIfBroken: Self.agentLabel), manager == .app {
            canTakeOver = false
            steps = []
            await look()
            return
        }
        try? await Self.agent.unregister()
        do {
            // The old service with its settings, then its etd again.
            for (file, data) in plists { try data?.write(to: file) }
            let output = try await Self.offMain { try EtdCLI(executable: URL(fileURLWithPath: exe)).install() }
            fleet.log.add("etd install: \(output.split(separator: "\n").joined(separator: " | "))")
            stage = .failed("E.T.'s etd didn't start, so the one before runs again.")
        } catch {
            stage = .failed("E.T.'s etd didn't start, and the one before neither: \(error). In Terminal, run: \(exe) install")
        }
    }

    /// launchd can start E.T.'s login item, or the other one. Next to an etd
    /// that runs it ends at once: that is a start too.
    private func agentStarts() async -> Bool {
        for again in [true, false] {
            let label = Self.agentLabel
            var job = EtdSetup.Job.untried
            for _ in 0..<30 where job == .untried {
                job = await Self.job(label)
                if job == .untried { try? await Task.sleep(for: .milliseconds(500)) }
            }
            if job == .starts { return true }
            guard again, job == .broken, await useOtherAgent(than: label) else { return false }
        }
        return false
    }

    // MARK: - Helpers

    nonisolated private static func offMain<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) { try body() }.value
    }

    static func describe(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered: "not registered"
        case .enabled: "enabled"
        case .requiresApproval: "waiting for approval in Login Items"
        case .notFound: "not found"
        @unknown default: "unknown"
        }
    }
}
