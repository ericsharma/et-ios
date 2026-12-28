import ETCore
import EtLink
import Foundation
import Observation

/// The agents on every machine (PLAN-agents): each machine's logins with
/// their usage limits (Claude's /status and /usage), and its running agent
/// processes. Each machine's etd answers (`AgentStatus`, et-ios 004 Phase B).
/// The login tokens stay on their machine: etd sends each to its agent's
/// API only.
@MainActor @Observable
final class Agents {
    /// A Claude login (`oauthAccount` in ~/.claude.json).
    struct Account: Equatable, Sendable {
        var uuid: String
        var email: String?
        var name: String?
        var org: String?
    }

    /// One usage limit: "five_hour", "seven_day", "seven_day_opus", …
    struct Limit: Equatable, Sendable, Identifiable {
        var name: String
        var percent: Double
        var resets: Date?

        var id: String { name }

        var label: String {
            switch name {
            case "five_hour": "5-hour"
            case "seven_day": "Weekly"
            case "seven_day_opus": "Weekly · Opus"
            case "seven_day_sonnet": "Weekly · Sonnet"
            case "seven_day_oauth_apps": "Weekly · apps"
            // Codex's windows, Antigravity CLI's quota groups, and Grok's one
            // weekly pool.
            case "codex-5h": "5-hour"
            case "codex-weekly", "grok-weekly": "Weekly"
            case "gemini-5h": "Gemini · 5-hour"
            case "gemini-weekly": "Gemini · Weekly"
            case "3p-5h": "Claude + GPT · 5-hour"
            case "3p-weekly": "Claude + GPT · Weekly"
            default: name.replacingOccurrences(of: "_", with: " ")
            }
        }

        /// For a meter in a row: "5h", "wk".
        var compactLabel: String {
            if name == "five_hour" || name.hasSuffix("-5h") { return "5h" }
            if name == "seven_day" || name.hasSuffix("-weekly") { return "wk" }
            return label
        }

        var isFiveHour: Bool { name == "five_hour" || name.hasSuffix("-5h") }

        /// The model group a limit is for, when a login has several
        /// (Antigravity CLI): "Gemini", "Claude + GPT".
        var group: String? {
            if name.hasPrefix("gemini-") { return "Gemini" }
            if name.hasPrefix("3p-") { return "Claude + GPT" }
            return nil
        }

        /// The window without the group: "5-hour", "Weekly", "Weekly · Opus".
        var windowLabel: String {
            guard group != nil else { return label }
            return isFiveHour ? "5-hour" : "Weekly"
        }
    }

    /// A login of an agent other than Claude (Codex, Gemini CLI, Grok Build,
    /// Antigravity CLI) and its limits.
    struct AgentLogin: Equatable, Sendable {
        /// The profile id: "codex", "antigravity", "grok".
        var agent: String
        var machine: String
        var email: String?
        var plan: String?
        var limits: [Limit] = []
        /// Where `limits` came from: "api", "transcript", "skipped", "none".
        var usage = ""
        var error: String?
        var rateLimited = false
        /// When `limits` were true (the API's answer, or Codex's transcript).
        var limitsFetched: Date?

        /// One card per login; a login with no email is one per machine.
        var key: String { agent + ":" + (email ?? "?@" + machine) }
    }

    /// A running agent process.
    struct Agent: Identifiable, Equatable, Sendable {
        var machine: String
        /// Its profile id (PLAN-multi-agent).
        var agent = "claude"
        var pid: Int
        var ppid: Int
        var sessionId: String
        var cwd: String
        /// "busy", "waiting" (for the owner's answer), "idle"; empty when
        /// its machine cannot tell.
        var status: String
        var version: String?
        var updated: Date?
        /// The manymux session it runs in; empty if none.
        var mmSession: String
        /// The model of its last reply.
        var model: String?
        /// Tokens in the context at the last reply.
        var context: Int

        var id: String { "\(machine)/\(pid)" }
        var profile: AgentProfile? { AgentProfile.profile(id: agent) }
        /// Its manymux session ended; it lives on with no terminal.
        var isOrphan: Bool { ppid == 1 || mmSession.isEmpty }

        /// "Opus 5.5" from "claude-opus-5-5".
        var modelName: String? {
            guard let model else { return nil }
            let parts = model.split(separator: "-")
            guard parts.count >= 3, parts[0] == "claude" else { return model }
            let numbers = parts.dropFirst(2).prefix { $0.count <= 2 && $0.allSatisfy(\.isNumber) }
            guard !numbers.isEmpty else { return model }
            return parts[1].capitalized + " " + numbers.joined(separator: ".")
        }

        /// "181k tokens"
        var contextText: String? {
            guard context > 0 else { return nil }
            return context >= 1000 ? "\(context / 1000)k tokens" : "\(context) tokens"
        }
    }

    /// One machine's answer.
    struct Machine: Identifiable, Equatable, Sendable {
        var name: String
        var account: Account?
        /// "Pro", "Max 20x", …
        var plan: String?
        var limits: [Limit] = []
        var usageError: String?
        /// The usage API said "rate limited".
        var rateLimited = false
        /// When `limits` came from the usage API; older limits are kept
        /// when a later ask fails or is skipped.
        var limitsFetched: Date?
        /// The other agents' logins.
        var logins: [AgentLogin] = []
        var agents: [Agent] = []
        /// The machine did not answer, or its etd is too old.
        var error: String?
        /// No Claude login: Claude Code is not installed or never used here.
        var noClaude = false
        var fetched: Date?

        var id: String { name }
        var claudeKey: String? { account.map { "claude:" + $0.uuid } }
    }

    /// An account with its limits and the machines logged in with it.
    struct AccountUsage: Identifiable, Equatable, Sendable {
        var account: Account
        var plan: String?
        var limits: [Limit]
        var usageError: String?
        var machines: [String]
        /// When the limits came from the API.
        var fetched: Date?
        /// The profile id: "claude", "codex", "antigravity", …
        var agent = "claude"

        var id: String { account.uuid }
        /// Older than 3 minutes: shown with "as of".
        var isStale: Bool { fetched.map { Date().timeIntervalSince($0) > 180 } ?? false }
    }

    /// By name.
    private(set) var machines: [Machine] = []
    /// The built-in agents on each machine, by machine name (PLAN-multi-agent).
    private(set) var installed: [String: [AgentOnMachine]] = [:]
    private(set) var refreshing = false
    private(set) var refreshed: Date?

    @ObservationIgnored private let hosts: @MainActor () -> [String: IrohHost]
    @ObservationIgnored private let log: @MainActor (String) -> Void
    /// Logins the user hid (old ones), by AccountUsage id. On this device
    /// only, like nicknames. A hidden login's usage is not asked.
    private(set) var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: Agents.hiddenKey) ?? [])
    private static let hiddenKey = "agents.hiddenAccounts"
    /// An account the usage API rate-limited is not asked until then.
    @ObservationIgnored private var backoff: [String: Date] = [:]
    /// The usage API is asked at most this often.
    private static let interval: Duration = .seconds(60)
    private static let rateLimitWait: TimeInterval = 300

    init(hosts: @escaping @MainActor () -> [String: IrohHost], log: @escaping @MainActor (String) -> Void) {
        self.hosts = hosts
        self.log = log
    }

    // MARK: - Lookups

    /// The logins shown: all but the hidden ones.
    var accounts: [AccountUsage] {
        allAccounts.filter { !hidden.contains($0.id) }
    }

    var hiddenAccounts: [AccountUsage] {
        allAccounts.filter { hidden.contains($0.id) }
    }

    func setHidden(_ usage: AccountUsage, _ hide: Bool) {
        if hide { hidden.insert(usage.id) } else { hidden.remove(usage.id) }
        UserDefaults.standard.set(hidden.sorted(), forKey: Self.hiddenKey)
        log("Agents: \(hide ? "hid" : "showed") \(usage.account.email ?? usage.id)")
        if !hide { refreshed = nil }
    }

    /// Claude logins, then the other agents' logins, each once with the
    /// machines that use it.
    private var allAccounts: [AccountUsage] {
        var byId: [String: AccountUsage] = [:]
        var order: [String] = []
        func add(_ usage: AccountUsage, machine: String) {
            guard var known = byId[usage.id] else {
                order.append(usage.id)
                byId[usage.id] = usage
                return
            }
            known.machines.append(machine)
            // The newest limits win, with that answer's error (if any). An
            // error from another machine shows only when no machine has limits.
            if !usage.limits.isEmpty, (usage.fetched ?? .distantPast) > (known.fetched ?? .distantPast) {
                known.limits = usage.limits
                known.fetched = usage.fetched
                known.usageError = usage.usageError
            } else if known.limits.isEmpty {
                known.usageError = known.usageError ?? usage.usageError
            }
            known.plan = known.plan ?? usage.plan
            byId[usage.id] = known
        }
        for machine in machines {
            guard let account = machine.account else { continue }
            add(AccountUsage(account: account, plan: machine.plan, limits: machine.limits, usageError: machine.usageError,
                             machines: [machine.name], fetched: machine.limitsFetched), machine: machine.name)
        }
        for agent in agentProfiles().map(\.id) where agent != "claude" {
            for machine in machines {
                guard let login = machine.logins.first(where: { $0.agent == agent }) else { continue }
                add(AccountUsage(account: Account(uuid: login.key, email: login.email, name: nil,
                                                  org: AgentProfile.profile(id: agent)?.name),
                                 plan: login.plan, limits: login.limits, usageError: login.error, machines: [machine.name],
                                 fetched: login.limitsFetched, agent: agent), machine: machine.name)
            }
        }
        return order.compactMap { byId[$0] }
    }

    /// The limits of the login an agent on this machine uses (the
    /// account's newest, also when another machine asked for them).
    func limits(machine name: String, agent: String = "claude") -> [Limit] {
        guard let machine = machine(name) else { return [] }
        let key = agent == "claude" ? machine.account?.uuid : machine.logins.first { $0.agent == agent }?.key
        guard let key else { return [] }
        return accounts.first { $0.id == key }?.limits ?? []
    }

    func machine(_ name: String) -> Machine? {
        machines.first { $0.name == name }
    }

    /// The agent in a manymux session, if one runs there.
    func agent(machine: String, mmSession: String) -> Agent? {
        self.machine(machine)?.agents
            .filter { !$0.isOrphan && $0.mmSession == mmSession }
            .max { ($0.updated ?? .distantPast) < ($1.updated ?? .distantPast) }
    }

    // MARK: - Refresh

    /// Refreshes now, then every minute until the caller's task ends
    /// (a view's `.task`). Several watchers share the refreshes.
    func watch() async {
        while !Task.isCancelled {
            if refreshed.map({ Date().timeIntervalSince($0) > 50 }) ?? true { await refresh() }
            try? await Task.sleep(for: Self.interval)
        }
    }

    /// The agents installed on one machine, asked now; nil when it can't
    /// be asked (not a direct host, or no answer).
    func loadInstalled(on machine: String) async -> [AgentOnMachine]? {
        guard let host = hosts()[machine] else { return nil }
        do {
            let found = try await Self.withTimeout(.seconds(30)) { try await host.agents() }
            installed[machine] = found
            return found
        } catch {
            log("Agents: installed agents on \(machine): \(Self.describe(error))")
            return installed[machine]
        }
    }

    /// Asks every connected machine; each answer shows as it comes.
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer {
            refreshing = false
            refreshed = Date()
        }
        let hosts = hosts()
        // Machines that left the network go.
        machines.removeAll { hosts[$0.name] == nil }
        installed = installed.filter { hosts[$0.key] != nil }
        let skips = usageSkips(hosts: hosts)
        let installedTask = Task {
            await withTaskGroup(of: Void.self) { group in
                for name in hosts.keys {
                    group.addTask { _ = await self.loadInstalled(on: name) }
                }
            }
        }
        await withTaskGroup(of: (String, Result<AgentStatus?, any Error>).self) { group in
            for (name, host) in hosts {
                let skip = skips[name] ?? []
                group.addTask {
                    do {
                        return (name, .success(try await Self.withTimeout(.seconds(30)) { try await host.agentStatus(skipUsage: skip) }))
                    } catch {
                        return (name, .failure(error))
                    }
                }
            }
            for await (name, result) in group {
                let old = machine(name)
                var machine = old ?? Machine(name: name)
                switch result {
                case .success(let status?):
                    machine = Self.read(status, machine: name)
                    keepLimits(&machine, from: old)
                case .success(nil):
                    machine.error = "etd here is older than 0.0.49: update etd here to see its agents"
                case .failure(let error):
                    machine.error = Self.describe(error)
                }
                machine.fetched = Date()
                if let i = machines.firstIndex(where: { $0.name == name }) {
                    machines[i] = machine
                } else {
                    machines.append(machine)
                    machines.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                }
            }
        }
        await installedTask.value
    }

    /// Each login's usage is asked from one machine only, and not while
    /// the API rate-limits it: the first by name whose last answer for that
    /// login had no error (an expired token on one machine must not stop
    /// the others). Returns, by machine, the agents (profile ids) whose usage
    /// it must not ask.
    private func usageSkips(hosts: [String: IrohHost]) -> [String: [String]] {
        var asker: [String: String] = [:]
        for failedLast in [false, true] {
            for machine in machines where hosts[machine.name] != nil {
                var keys: [(String, Bool)] = machine.claudeKey.map { [($0, machine.usageError != nil)] } ?? []
                keys += machine.logins.map { ($0.key, $0.error != nil) }
                for (key, failed) in keys where failed == failedLast && asker[key] == nil {
                    asker[key] = machine.name
                }
            }
        }
        func skip(_ key: String?, _ name: String) -> Bool {
            guard let key else { return false }
            let id = key.hasPrefix("claude:") ? String(key.dropFirst(7)) : key
            return hidden.contains(id) || asker[key] != name || (backoff[key] ?? .distantPast) > Date()
        }
        var skips: [String: [String]] = [:]
        for machine in machines {
            var agents: [String] = []
            if skip(machine.claudeKey, machine.name) { agents.append("claude") }
            // Codex's limits are in each machine's own transcripts: no API
            // call to spare, and the newest wins.
            for login in machine.logins where login.usage != "transcript" && skip(login.key, machine.name) {
                agents.append(login.agent)
            }
            skips[machine.name] = agents
        }
        return skips
    }

    /// A failed or skipped ask keeps the limits from before (shown "as
    /// of"); a rate limit waits 5 minutes before the next ask.
    private func keepLimits(_ machine: inout Machine, from old: Machine?) {
        if machine.rateLimited, let key = machine.claudeKey {
            backoff[key] = Date().addingTimeInterval(Self.rateLimitWait)
            log("Agents: \(machine.name): Claude usage rate-limited; next ask in 5 min")
        }
        for login in machine.logins where login.rateLimited {
            backoff[login.key] = Date().addingTimeInterval(Self.rateLimitWait)
            log("Agents: \(machine.name): \(login.agent) usage rate-limited; next ask in 5 min")
        }
        guard let old else { return }
        if machine.limits.isEmpty, old.account?.uuid == machine.account?.uuid {
            machine.limits = old.limits
            machine.limitsFetched = old.limitsFetched
        }
        for i in machine.logins.indices {
            let login = machine.logins[i]
            guard let previous = old.logins.first(where: { $0.agent == login.agent && $0.email == login.email }) else { continue }
            if login.limits.isEmpty {
                machine.logins[i].limits = previous.limits
                machine.logins[i].limitsFetched = previous.limitsFetched
            }
            // Grok's plan comes with its usage, which a skipped ask leaves out.
            if login.plan == nil { machine.logins[i].plan = previous.plan }
        }
    }

    // MARK: - etd's answer

    /// One machine's `AgentStatus`. Claude's login is the machine's account;
    /// the others are `logins`.
    nonisolated static func read(_ status: AgentStatus, machine name: String) -> Machine {
        var machine = Machine(name: name)
        machine.noClaude = !status.logins.contains { $0.agent == "claude" }
        for login in status.logins {
            var limits = login.limits.map { Limit(name: $0.name, percent: $0.percent, resets: $0.resets.map(date)) }
            let fetched: Date? = limits.isEmpty ? nil : login.asOf.map(date) ?? Date()
            // "none": no usage report, never an estimate.
            let error = login.usage == "none" ? login.error ?? "No usage report" : login.error
            if login.agent == "claude" {
                machine.account = login.account.map { Account(uuid: $0, email: login.email, name: login.name, org: login.org) }
                machine.plan = login.plan
                machine.limits = limits
                machine.limitsFetched = fetched
                machine.usageError = error
                machine.rateLimited = login.rateLimited
                continue
            }
            // Gemini's first, and 5-hour before weekly in each group, as for Claude.
            limits = limits.enumerated().sorted { a, b in
                let ga = a.element.name.hasPrefix("gemini") ? 0 : 1, gb = b.element.name.hasPrefix("gemini") ? 0 : 1
                if ga != gb { return ga < gb }
                if a.element.isFiveHour != b.element.isFiveHour { return a.element.isFiveHour }
                return a.offset < b.offset
            }
            .map(\.element)
            machine.logins.append(AgentLogin(agent: login.agent, machine: name, email: login.email, plan: login.plan, limits: limits,
                                             usage: login.usage, error: error, rateLimited: login.rateLimited, limitsFetched: fetched))
        }
        machine.agents = status.processes.map {
            Agent(machine: name, agent: $0.agent, pid: Int($0.pid), ppid: Int($0.ppid), sessionId: $0.sessionId, cwd: $0.cwd,
                  status: $0.state, version: $0.version, updated: $0.updated.map(date), mmSession: $0.mmSession,
                  model: $0.model, context: Int(clamping: $0.context))
        }
        .sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
        return machine
    }

    /// etd's times are Unix seconds.
    nonisolated static func date(_ seconds: UInt64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    nonisolated static func describe(_ error: any Error) -> String {
        guard let error = error as? HostError else { return String(describing: error) }
        return switch error {
        case .notPaired: "not paired"
        case .unreachable(let text), .closed(let text), .other(let text): text
        }
    }

    private struct Timeout: Error, CustomStringConvertible {
        var description: String { "No answer in 30 s" }
    }

    nonisolated static func withTimeout<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw Timeout()
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }
}
