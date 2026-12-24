import EtLink
import SwiftUI

// Agents views for the Mac and iOS (PLAN-agents).

/// A usage limit: its name, a bar, the percent and when it resets.
struct UsageMeter: View {
    let limit: Agents.Limit
    var compact = false

    var body: some View {
        if compact {
            HStack(spacing: 4) {
                Text(limit.compactLabel)
                    .foregroundStyle(.secondary)
                UsageBar(percent: limit.percent).frame(width: 36, height: 5)
                Text("\(Int(limit.percent.rounded()))%").monospacedDigit()
            }
            .font(.caption2)
            .help(helpText)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(limit.label).font(.caption.weight(.semibold))
                    Spacer()
                    Text("\(Int(limit.percent.rounded()))%").font(.caption.monospacedDigit())
                }
                UsageBar(percent: limit.percent).frame(height: 6)
                if let resets = limit.resets {
                    Text("Resets \(Self.resetText(resets))").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var helpText: String {
        "\(limit.label): \(Int(limit.percent.rounded()))% used" + (limit.resets.map { ", resets \(Self.resetText($0))" } ?? "")
    }

    /// "7:00 PM" today, else "Thu 11:00 PM".
    static func resetText(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

struct UsageBar: View {
    let percent: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(color).frame(width: geo.size.width * min(max(percent, 0), 100) / 100)
            }
        }
    }

    private var color: Color {
        percent >= 90 ? .red : percent >= 70 ? .orange : .green
    }
}

// MARK: - Page parts

/// One look for every block of the Usage page.
private extension View {
    func agentsCard() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A titled block: the same header for every section of the page.
struct AgentsBlock<Accessory: View, Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.title3.weight(.semibold))
                if let subtitle {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                accessory
            }
            content
        }
    }
}

extension AgentsBlock where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, accessory: { EmptyView() }, content: content)
    }
}

/// A problem with what to do about it, in one style everywhere.
struct AgentsNotice: View {
    let text: String
    var systemImage = "exclamationmark.triangle.fill"
    var tint: Color = .orange

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(tint)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// A Claude, Antigravity CLI or Grok login: who, the plan, its limits in
/// pairs (5-hour beside weekly), and the machines that use it.
struct AccountCard: View {
    let usage: Agents.AccountUsage
    /// Hides the login from this page (an old one).
    var hide: (() -> Void)?

    private var profile: AgentProfile? { AgentProfile.profile(id: usage.agent) }

    /// The organization, else the agent; "login not readable" when E.T.
    /// has no email for it.
    private var subtitle: String {
        if let org = usage.account.org, !org.hasSuffix("'s Organization"), org != profile?.name { return org }
        return profile?.name ?? ""
    }

    /// The limits by model group, in their order.
    private var groups: [(name: String?, limits: [Agents.Limit])] {
        var result: [(name: String?, limits: [Agents.Limit])] = []
        for limit in usage.limits {
            if let i = result.firstIndex(where: { $0.name == limit.group }) {
                result[i].limits.append(limit)
            } else {
                result.append((limit.group, [limit]))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                if let profile { AgentMark(profile: profile, size: 22) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(usage.account.email ?? usage.account.name ?? "\(profile?.name ?? "Claude") account")
                        .font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let plan = usage.plan {
                    Text(plan).font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background((profile?.accentColor ?? .accentColor).opacity(0.22), in: Capsule())
                }
                if let hide {
                    Menu {
                        Button("Hide Account", systemImage: "eye.slash", action: hide)
                    } label: {
                        Image(systemName: "ellipsis").font(.callout).foregroundStyle(.secondary)
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Hide this login (an old one) from the Board")
                }
            }
            if usage.limits.isEmpty {
                AgentsNotice(text: usage.usageError ?? "No usage yet")
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(groups, id: \.name) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            if let name = group.name {
                                Text(name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                                ForEach(Array(stride(from: 0, to: group.limits.count, by: 2)), id: \.self) { i in
                                    GridRow {
                                        if i + 1 < group.limits.count {
                                            LimitGauge(limit: group.limits[i])
                                            LimitGauge(limit: group.limits[i + 1])
                                        } else {
                                            LimitGauge(limit: group.limits[i]).gridCellColumns(2)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                if usage.isStale, let fetched = usage.fetched {
                    AgentsNotice(text: "As of \(UsageMeter.resetText(fetched))" + (usage.usageError.map { " · \($0)" } ?? ""),
                                 systemImage: "clock.arrow.circlepath", tint: .secondary)
                }
            }
            Spacer(minLength: 0)
            Divider()
            Label(usage.machines.map(Nicknames.shared.machine).joined(separator: ", "), systemImage: "desktopcomputer")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .agentsCard()
        .contextMenu {
            if let hide { Button("Hide Account", systemImage: "eye.slash", action: hide) }
        }
    }
}

/// One limit in a card: window, percent, bar, reset.
struct LimitGauge: View {
    let limit: Agents.Limit

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(limit.windowLabel).font(.caption)
                Spacer(minLength: 4)
                Text("\(Int(limit.percent.rounded()))%").font(.caption.weight(.semibold).monospacedDigit())
            }
            UsageBar(percent: limit.percent).frame(height: 6)
            Text(limit.resets.map { "Resets \(UsageMeter.resetText($0))" } ?? " ")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A running agent: state, mark, title, where it runs and what it uses,
/// and its login's meters in one column on the right.
struct AgentRow: View {
    let agent: Agents.Agent
    var title: String?
    var limits: [Agents.Limit] = []
    var opens = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                lead
                Spacer(minLength: 8)
                meters.frame(width: 190, alignment: .trailing)
                chevron
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) { lead; Spacer(minLength: 0); chevron }
                if !limits.isEmpty { meters.padding(.leading, 46) }
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private var lead: some View {
        HStack(spacing: 10) {
            LogbookStatusDot(status: agent.status)
            if let profile = agent.profile { AgentMark(profile: profile, size: 20) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? agent.profile?.name ?? agent.agent).font(.callout).lineLimit(1)
                Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .help(agent.version.map { "\(agent.profile?.name ?? agent.agent) v\($0)" } ?? "")
    }

    @ViewBuilder private var meters: some View {
        HStack(spacing: 12) { ForEach(limits.prefix(2)) { UsageMeter(limit: $0, compact: true) } }
    }

    @ViewBuilder private var chevron: some View {
        if opens {
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
    }

    private var details: String {
        var parts = [agent.mmSession.isEmpty ? "pid \(agent.pid)" : agent.mmSession]
        if !agent.status.isEmpty { parts.append(agent.status) }
        if let model = agent.modelName { parts.append(model) }
        if let context = agent.contextText { parts.append(context) }
        parts.append(LogbookSession.tilde(agent.cwd))
        return parts.joined(separator: " · ")
    }
}

/// A login in one row of the Board: who, and its first two meters
/// (5-hour and weekly). Two lines when one is too narrow.
struct LoginRow: View {
    let usage: Agents.AccountUsage

    private var profile: AgentProfile? { AgentProfile.profile(id: usage.agent) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { who; Spacer(minLength: 8); meters }
            VStack(alignment: .leading, spacing: 4) { who; meters.padding(.leading, 28) }
        }
    }

    private var who: some View {
        HStack(spacing: 10) {
            if let profile { AgentMark(profile: profile, size: 18) }
            Text(usage.account.email ?? usage.machines.map(Nicknames.shared.machine).joined(separator: ", "))
                .lineLimit(1).truncationMode(.middle)
        }
    }

    @ViewBuilder private var meters: some View {
        if usage.limits.isEmpty {
            Text(usage.usageError ?? "No usage yet").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        } else {
            HStack(spacing: 12) { ForEach(usage.limits.prefix(2)) { UsageMeter(limit: $0, compact: true) } }
        }
    }
}

/// Board → Usage (PLAN-ui-cleanup U8): each login with every limit and
/// when it resets, the machines that did not answer, and what works where.
struct UsagePage: View {
    let agents: Agents

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                if agents.machines.isEmpty {
                    if agents.refreshing {
                        ProgressView("Asking the machines…").frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        ContentUnavailableView("No machines", systemImage: "desktopcomputer",
                                               description: Text("No machine of the network is connected."))
                    }
                } else {
                    usage
                    machines
                    if !agents.installed.isEmpty {
                        AgentsBlock(title: "What works", subtitle: "per machine") {
                            WhatWorks(installed: agents.installed)
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Usage")
        .boardInlineTitle()
        .task { await agents.watch() }
    }

    private var header: some View {
        HStack {
            if let refreshed = agents.refreshed {
                Text("Updated \(refreshed.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { await agents.refresh() }
            } label: {
                if agents.refreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
            .disabled(agents.refreshing)
        }
    }

    // MARK: Machines

    /// Machines that did not answer, and agents whose session ended.
    @ViewBuilder private var machines: some View {
        let failed = agents.machines.filter { $0.error != nil }
        let orphaned = agents.machines.filter { $0.agents.contains(where: \.isOrphan) }
        if !failed.isEmpty || !orphaned.isEmpty {
            AgentsBlock(title: "Machines") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(failed) { machine in
                        AgentsNotice(text: "\(Nicknames.shared.machine(machine.name)): \(machine.error ?? "")" + Self.fix(for: machine.error))
                    }
                    ForEach(orphaned) { machine in
                        let count = machine.agents.filter(\.isOrphan).count
                        AgentsNotice(text: "\(Nicknames.shared.machine(machine.name)): \(count) agent process\(count == 1 ? "" : "es") with no session",
                                     systemImage: "moon.zzz", tint: .secondary)
                    }
                }
                .agentsCard()
            }
        }
    }

    /// What to do about a machine's error, when there is a clear step.
    private static func fix(for error: String?) -> String {
        guard let error else { return "" }
        if error.contains("jq is not installed") { return ". Install jq there to see its agents." }
        return ""
    }

    // MARK: Usage

    private var usage: some View {
        let order = agentProfiles().map(\.id)
        let shown = agents.accounts.sorted { (order.firstIndex(of: $0.agent) ?? 99) < (order.firstIndex(of: $1.agent) ?? 99) }
        // A login E.T. could not read (no email) is a note, not a card.
        let cards = shown.filter { $0.account.email != nil }
        let unreadable = shown.filter { $0.account.email == nil }
        let hidden = agents.hiddenAccounts
        return AgentsBlock(title: "Logins", subtitle: "each once, with the machines that use it") {
            VStack(alignment: .leading, spacing: 14) {
                if cards.isEmpty {
                    Text("No logins yet.").font(.callout).foregroundStyle(.secondary).agentsCard()
                }
                CardGrid(items: cards, minWidth: 320) { usage in
                    AccountCard(usage: usage) { agents.setHidden(usage, true) }
                }
                if !unreadable.isEmpty || !hidden.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(unreadable) { usage in
                            HStack(alignment: .center, spacing: 8) {
                                if let profile = AgentProfile.profile(id: usage.agent) { AgentMark(profile: profile, size: 14) }
                                Text(usage.machines.map(Nicknames.shared.machine).joined(separator: ", ")).font(.caption.weight(.semibold))
                                Text(usage.usageError ?? "Login not readable").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                Spacer()
                                Button("Hide") { agents.setHidden(usage, true) }.font(.caption).buttonStyle(.borderless)
                            }
                        }
                        if !hidden.isEmpty {
                            DisclosureGroup {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(hidden) { usage in
                                        HStack(spacing: 8) {
                                            if let profile = AgentProfile.profile(id: usage.agent) { AgentMark(profile: profile, size: 14) }
                                            Text(usage.account.email ?? AgentProfile.profile(id: usage.agent)?.name ?? usage.id)
                                                .font(.callout).lineLimit(1)
                                            Text(usage.machines.map(Nicknames.shared.machine).joined(separator: ", "))
                                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            Spacer()
                                            Button("Show") { agents.setHidden(usage, false) }.font(.caption).buttonStyle(.borderless)
                                        }
                                    }
                                }
                                .padding(.top, 6)
                            } label: {
                                Label("\(hidden.count) hidden login\(hidden.count == 1 ? "" : "s")", systemImage: "eye.slash")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .agentsCard()
                }
            }
        }
    }
}

/// Cards in rows of equal height: as many columns as fit at `minWidth`,
/// the last row padded so every card has the same width.
struct CardGrid<Item: Identifiable, Card: View>: View {
    let items: [Item]
    var minWidth: CGFloat = 300
    var spacing: CGFloat = 12
    @ViewBuilder let card: (Item) -> Card
    @State private var width: CGFloat = 0

    var body: some View {
        let columns = max(1, Int((width + spacing) / (minWidth + spacing)))
        let rows = stride(from: 0, to: items.count, by: columns).map { Array(items[$0..<min($0 + columns, items.count)]) }
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(rows[r]) { card($0) }
                    ForEach(0..<(columns - rows[r].count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// Per machine and per agent: installed, transcript, alerts
/// (PLAN-multi-agent §4.2). Tap a cell for what is missing.
struct WhatWorks: View {
    let installed: [String: [AgentOnMachine]]
    @State private var picked: Picked?

    struct Picked: Equatable {
        var machine: String
        var agent: AgentOnMachine
    }

    private var machineNames: [String] {
        installed.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        Text("Agent").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .frame(minWidth: 170, alignment: .leading)
                        ForEach(machineNames, id: \.self) { name in
                            Text(Nicknames.shared.machine(name)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                .lineLimit(1).frame(minWidth: 104).gridColumnAlignment(.center)
                        }
                    }
                    .padding(.bottom, 8)
                    ForEach(agentProfiles()) { profile in
                        Divider().gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            HStack(spacing: 8) {
                                AgentMark(profile: profile)
                                Text(profile.name).font(.callout)
                            }
                            ForEach(machineNames, id: \.self) { name in
                                cell(machine: name, agent: installed[name]?.first { $0.id == profile.id })
                            }
                        }
                        .padding(.vertical, 7)
                    }
                }
            }
            HStack(spacing: 14) {
                legend("checkmark.circle.fill", .green, "works")
                legend("circle.dashed", .secondary, "not yet")
                legend("minus", .secondary, "not installed")
                Text("Columns: installed · transcript · alerts").font(.caption2).foregroundStyle(.secondary)
            }
            if let picked { hint(picked) }
        }
        .agentsCard()
    }

    private func legend(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
            .font(.caption2).foregroundStyle(.secondary)
    }

    @ViewBuilder private func cell(machine: String, agent: AgentOnMachine?) -> some View {
        let selected = agent.map { picked == Picked(machine: machine, agent: $0) } ?? false
        Button {
            if let agent { picked = selected ? nil : Picked(machine: machine, agent: agent) }
        } label: {
            Group {
                if let agent, agent.version != nil {
                    HStack(spacing: 5) {
                        dot(true)
                        dot(agent.transcript)
                        dot(agent.alerts)
                    }
                } else {
                    Image(systemName: "minus").foregroundStyle(.tertiary)
                }
            }
            .font(.callout)
            .frame(minWidth: 104, minHeight: 22)
            .background(selected ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(agent?.version.map { "Version \($0)" } ?? "Not installed")
    }

    private func dot(_ works: Bool) -> some View {
        Image(systemName: works ? "checkmark.circle.fill" : "circle.dashed")
            .foregroundStyle(works ? Color.green : .secondary)
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    private func hint(_ picked: Picked) -> some View {
        let profile = AgentProfile.profile(id: picked.agent.id)
        return HStack(alignment: .top, spacing: 10) {
            if let profile { AgentMark(profile: profile, size: 20) }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(profile?.name ?? picked.agent.id) on \(Nicknames.shared.machine(picked.machine))")
                        .font(.callout.weight(.semibold))
                    if let version = picked.agent.version {
                        Text(version).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                Text(picked.agent.setupHint ?? "Everything works.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let hint = picked.agent.setupHint {
                Button("Copy") { copy(hint) }.font(.caption)
            }
        }
        .padding(10)
        .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// One line over a session's terminal when an agent runs in it: status,
/// model, context, the login and its limits (the login's newest).
struct AgentStrip: View {
    let agent: Agents.Agent
    let machine: Agents.Machine?
    let limits: [Agents.Limit]

    private var login: Agents.AgentLogin? { machine?.logins.first { $0.agent == agent.agent } }
    private var isClaude: Bool { agent.agent == "claude" }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(full: true)
            line(full: false)
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    private func line(full: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                LogbookStatusDot(status: agent.status)
                if let profile = agent.profile { AgentMark(profile: profile, size: 13) }
                Text(agent.modelName ?? agent.profile?.name ?? "Claude").font(.caption.weight(.semibold))
            }
            if let context = agent.contextText {
                Text(context).font(.caption).foregroundStyle(.secondary)
            }
            if full, let email = isClaude ? machine?.account?.email : login?.email {
                Text(email).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if full, let plan = isClaude ? machine?.plan : login?.plan {
                Text(plan).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            ForEach(limits.prefix(2)) { UsageMeter(limit: $0, compact: true) }
        }
        .lineLimit(1)
    }
}

// MARK: - New session (PLAN-multi-agent §4.2)

/// What + starts: a shell, an agent installed on the machine, or a command.
enum SpawnChoice: Hashable {
    case shell
    case agent(String)
    case command

    /// The command for manymux; nil for `.command` (the typed one).
    var launch: [String]? {
        switch self {
        case .shell: []
        case .agent(let id): AgentProfile.profile(id: id)?.launch
        case .command: nil
        }
    }
}

/// The + sheet's rows: Shell, the agents on the machine with their
/// versions, "X is not on <machine>", Command.
struct SpawnChoices: View {
    let agents: Agents?
    let machine: String
    @Binding var choice: SpawnChoice
    @State private var loading = false
    @State private var unknown = false

    var body: some View {
        let found = agents?.installed[machine]
        row(.shell) { Text("Shell") }
        Text("Agents").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        ForEach(agentProfiles()) { profile in
            let version = found?.first { $0.id == profile.id }?.version
            if found != nil, version == nil {
                HStack(spacing: 8) {
                    AgentMark(profile: profile).opacity(0.4)
                    Text("\(profile.name) is not on \(Nicknames.shared.machine(machine))")
                        .foregroundStyle(.secondary)
                }
            } else {
                row(.agent(profile.id)) {
                    AgentMark(profile: profile)
                    Text(profile.name)
                    Spacer()
                    if let version { Text(version).font(.caption.monospaced()).foregroundStyle(.secondary) }
                }
            }
        }
        if found == nil {
            Text(loading ? "Looking for agents on \(Nicknames.shared.machine(machine))…"
                 : "Couldn't ask \(Nicknames.shared.machine(machine)) which agents it has.")
                .font(.caption).foregroundStyle(.secondary)
        }
        row(.command) { Text("Command…") }
            .task(id: machine) {
                guard let agents, !machine.isEmpty else { return }
                loading = true
                let found = await agents.loadInstalled(on: machine)
                loading = false
                if case .agent(let id) = choice, let found, found.first(where: { $0.id == id })?.version == nil {
                    choice = .shell
                }
            }
    }

    private func row(_ value: SpawnChoice, @ViewBuilder label: () -> some View) -> some View {
        Button { choice = value } label: {
            HStack(spacing: 8) {
                Image(systemName: choice == value ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(choice == value ? Color.accentColor : .secondary)
                label()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Move a session to another machine (Board #120)

/// A session to move: `etd move <machine>/<name> …`.
struct MoveTarget: Identifiable, Equatable {
    let machine: String
    let name: String
    var id: String { machine + "/" + name }
}

/// `etd move --start` and `--status` print this.
private struct MoveProgress: Decodable {
    let state: String
    let lines: [String]
}

/// "Move to…": pick a machine, then what `etd move` says until it ends. The
/// move runs on the session's machine: it goes on when this sheet closes.
struct MoveSheet: View {
    let target: MoveTarget
    /// The other machines, by their names in the network.
    let machines: [String]
    let run: (_ script: String, _ machine: String) async throws -> (output: String, exitCode: Int)

    @Environment(\.dismiss) private var dismiss
    @State private var to: String?
    @State private var progress: MoveProgress?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let to {
                    Section("To \(Nicknames.shared.machine(to))") {
                        ForEach(Array((progress?.lines ?? []).enumerated()), id: \.offset) { Text($0.element) }
                        if let error {
                            Text(error).foregroundStyle(.red)
                        } else if progress?.state == "done" {
                            Label("Moved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else if progress?.state == "failed" {
                            Label("Not moved", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        } else {
                            ProgressView()
                        }
                    }
                } else {
                    Section {
                        ForEach(machines, id: \.self) { name in
                            Button(Nicknames.shared.machine(name)) { to = name }
                        }
                    } footer: {
                        Text("Claude goes on there after its current turn, in a new worktree with the same branch, uncommitted changes and new files. The files on \(Nicknames.shared.machine(target.machine)) stay. If the machine has another Claude account, it goes on as a copy of the conversation under that account.")
                    }
                }
            }
            .navigationTitle("Move \(target.name)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(to == nil ? "Cancel" : "Close") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
        .task(id: to) {
            guard let to else { return }
            await move(to)
        }
    }

    private func move(_ to: String) async {
        do {
            progress = try await ask(["--start", target.name, to])
        } catch {
            if !Task.isCancelled { self.error = "\(error)" }
            return
        }
        var misses = 0
        while !Task.isCancelled, progress?.state == "running" {
            try? await Task.sleep(for: .seconds(1))
            do {
                progress = try await ask(["--status", target.name])
                misses = 0
            } catch {
                misses += 1
                guard misses < 10 else {
                    if !Task.isCancelled { self.error = "The move goes on, but its state cannot be read: \(error)" }
                    return
                }
            }
        }
    }

    private func ask(_ words: [String]) async throws -> MoveProgress {
        let quoted = words.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let (output, code) = try await run("etd move " + quoted.joined(separator: " "), target.machine)
        guard code == 0, let line = output.split(separator: "\n").last(where: { $0.hasPrefix("{") }) else {
            // An etd without `move` prints its usage.
            throw MoveError(text: output.contains("usage:\n  etd  ") ? "Update etd on \(target.machine) first." : output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return try JSONDecoder().decode(MoveProgress.self, from: Data(line.utf8))
    }
}

private struct MoveError: Error, CustomStringConvertible {
    let text: String
    var description: String { text }
}
