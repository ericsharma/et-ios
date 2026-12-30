import ETCore
import SwiftUI

/// Which project, model, agent and machine spent the tokens (Board #451):
/// for 24 hours, 7, 30 or 90 days, from the Logbook's archive, with the
/// cached part of the input apart. Tokens only: no prices.
struct TokensBlock: View {
    let tokens: (UInt64) async throws -> TokenReport
    @State private var window = TokenText.Window.week
    @State private var by = By.project
    @State private var report: TokenReport?
    @State private var error: String?
    @State private var loading = false

    enum By: String, CaseIterable, Hashable {
        case project = "Project", model = "Model", agent = "Agent", machine = "Machine"
    }

    var body: some View {
        AgentsBlock(title: "Tokens", subtitle: "what filled the windows") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Time", selection: $window) {
                    ForEach(TokenText.Window.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("By", selection: $by) {
                    ForEach(By.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if let error {
                    AgentsNotice(text: error)
                } else if let report {
                    content(report)
                } else {
                    ProgressView("Counting…").frame(maxWidth: .infinity)
                }
            }
            .agentsCard()
        }
        .task(id: window) { await load() }
    }

    @ViewBuilder private func content(_ report: TokenReport) -> some View {
        let rows = rows(report)
        let largest = rows.map { $0.tokens.input + $0.tokens.output }.max() ?? 0
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(TokenText.line(input: report.total.input, cached: report.total.cached, output: report.total.output))
                    .font(.headline.monospacedDigit())
                Spacer()
                if loading { ProgressView().controlSize(.small) }
            }
            Text("\(report.replies) replies").font(.caption).foregroundStyle(.secondary)
            if rows.isEmpty {
                Text("No reply in this time.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(name(row)).font(.callout.weight(.semibold)).lineLimit(1)
                        Spacer()
                        Text(TokenText.line(input: row.tokens.input, cached: row.tokens.cached, output: row.tokens.output))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    GeometryReader { geometry in
                        Capsule().fill(Color.accentColor.opacity(0.6))
                            .frame(width: geometry.size.width * TokenText.share(row.tokens.input + row.tokens.output, of: largest))
                    }
                    .frame(height: 4)
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(TokenText.notes(unreported: report.unreported.map { ($0.name, $0.transcripts) }, keepDays: report.keepDays), id: \.self) {
                AgentsNotice(text: $0, systemImage: "info.circle", tint: .secondary)
            }
        }
    }

    private func rows(_ report: TokenReport) -> [TokenRow] {
        switch by {
        case .project: report.projects
        case .model: report.models
        case .agent: report.agents
        case .machine: report.machines
        }
    }

    private func name(_ row: TokenRow) -> String {
        switch by {
        case .project: row.name.isEmpty ? "No project" : row.name
        case .model: row.name.isEmpty ? "Model not said" : row.name
        case .agent: TokenText.agentName(row.name)
        case .machine: Nicknames.shared.machine(row.name)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            report = try await tokens(window.since(now: UInt64(Date().timeIntervalSince1970)))
            error = nil
        } catch {
            self.error = TokenText.error(error.localizedDescription)
        }
    }
}
