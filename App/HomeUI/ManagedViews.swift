import ETCore
import SwiftUI

// A managed Pi's own parts of its page (plans/012): its model, thinking level
// and usage, a fork from one of the owner's messages, the way back after it
// ended, and the links between a fork and its original. The iPhone, the iPad
// and the Mac share them.

enum ManagedWords {
    static let close = "Pi stops what it does now and ends. The conversation stays in the Logbook, and Resume can open it again in a new Pi."
    static let usage = "As Pi counts this conversation. No account limit and no price: etd reports neither for Pi."
    static let billing = "Billing: unknown. etd reports no prices for Pi; each provider bills its own login on the machine."
    static let thinking = "Higher levels think longer and use more tokens."
}

/// Model, thinking level and usage over the field, and what went wrong in
/// the last run. A change shows once Pi confirms it; nothing switches by
/// itself.
struct ManagedBar: View {
    let live: Live.Snapshot
    /// What this device asked for, until Pi's word.
    let setting: LiveSetting?
    let change: @MainActor (LiveSetting.Kind) async -> Void
    let forget: () -> Void
    @State private var choosing = false
    @State private var confirm: Live.ModelChange?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let trouble = live.trouble { troubleCard(trouble) }
            HStack(spacing: 10) {
                Button { choosing = true } label: {
                    Label(live.currentModel?.name ?? live.model ?? "Model unknown", systemImage: "cpu")
                        .lineLimit(1).truncationMode(.middle)
                }
                .disabled(!live.choosesModel || asking)
                .help(live.choosesModel ? "Choose the model for this conversation" : "Change it when Pi is idle")
                .accessibilityLabel("Model: \(live.currentModel?.name ?? live.model ?? "unknown")")
                .accessibilityHint(live.choosesModel ? "Choose another model" : "Change it when Pi is idle")
                if !live.levels.isEmpty || live.thinking != nil { thinking }
                Spacer(minLength: 4)
                Text(live.totalLabel.map { "Used: \($0)" } ?? "Usage: not reported")
                    .monospacedDigit().lineLimit(1).foregroundStyle(.secondary)
                    .help(ManagedWords.usage)
                    .accessibilityLabel(live.totalLabel.map { "Used in this conversation: \($0). \(ManagedWords.usage)" } ?? "Usage not reported")
            }
            .buttonStyle(.borderless)
            if let setting, let note = setting.note {
                HStack(spacing: 6) {
                    if setting.status == .asking { ProgressView().controlSize(.mini) }
                    Text(note).foregroundStyle(setting.status == .asking ? Color.secondary : .orange)
                    Spacer(minLength: 0)
                    if setting.status != .asking { Button("OK", action: forget).buttonStyle(.borderless) }
                }
            }
        }
        .font(.caption)
        .sheet(isPresented: $choosing) {
            ModelSheet(models: live.models, current: live.model) { model in
                confirm = Live.ModelChange(from: live.currentModel, to: model, machine: Nicknames.shared.machine(live.machine))
            }
        }
        .alert(confirm?.title ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("Switch") {
                guard let to = confirm?.to else { return }
                Task { await change(.model(to.id)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirm?.details ?? "")
        }
    }

    private var asking: Bool { setting?.status == .asking }

    private var thinking: some View {
        Menu {
            Section(ManagedWords.thinking) {
                ForEach(live.levels, id: \.self) { level in
                    Button {
                        Task { await change(.thinking(level)) }
                    } label: {
                        if level == live.thinking { Label(level, systemImage: "checkmark") } else { Text(level) }
                    }
                    .disabled(level == live.thinking)
                }
            }
        } label: {
            Label("Thinking: \(live.thinking ?? "unknown")", systemImage: "brain")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!live.choosesThinking || asking)
        .help(live.choosesThinking ? ManagedWords.thinking : "Change it when Pi is idle")
    }

    private func troubleCard(_ trouble: Live.Trouble) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(trouble.text, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Text(trouble.offersModels
                 ? "Nothing switches by itself. Send again, or choose another model first."
                 : "Nothing switches by itself. Send again when the provider answers.")
                .font(.footnote).foregroundStyle(.secondary)
            if trouble.offersModels {
                Button("Choose another model…") { choosing = true }
                    .buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// The models Pi offers now, by provider. A pick asks the owner first.
private struct ModelSheet: View {
    let models: [Live.Model]
    let current: String?
    let pick: (Live.Model) -> Void
    @Environment(\.dismiss) private var dismiss

    private var providers: [String] {
        models.map(\.provider).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(providers, id: \.self) { provider in
                    Section(provider) {
                        ForEach(models.filter { $0.provider == provider }) { model in
                            Button {
                                dismiss()
                                pick(model)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(model.name)
                                        Text(model.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    if let window = model.window {
                                        Text("\(Live.tokens(window)) context").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                    }
                                    if model.id == current { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                                }
                                .contentShape(Rectangle())
                            }
                            .tint(.primary)
                            .disabled(model.id == current)
                            .accessibilityAddTraits(model.id == current ? .isSelected : [])
                        }
                    }
                }
                Section {
                    Text(ManagedWords.billing).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Model")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }
}

/// Before a fork: what it keeps and shares, or why there is none. Nothing
/// is sent: the message goes into the field to change.
struct ForkSheet: View {
    let plan: Live.ForkPlan
    let fork: @MainActor (Live.ForkPreview) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var forking = false

    var body: some View {
        NavigationStack {
            Form {
                switch plan {
                case .unavailable(let why):
                    Section {
                        Label(why, systemImage: "arrow.triangle.branch").foregroundStyle(.secondary)
                    }
                case .ready(let preview):
                    Section("Goes on from before this message") {
                        Text(preview.draft).lineLimit(8).textSelection(.enabled)
                    }
                    Section("It keeps") {
                        if preview.inherited.isEmpty {
                            Text("Nothing before this message.").foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(preview.inherited.enumerated()), id: \.offset) { _, text in
                                Text(text).lineLimit(1)
                            }
                            if preview.inheritedCount > preview.inherited.count {
                                Text("and \(preview.inheritedCount - preview.inherited.count) more").foregroundStyle(.secondary)
                            }
                        }
                    }
                    Section {
                        ForEach(preview.notes, id: \.self) { Text($0).font(.footnote) }
                    }
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle("Fork")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                // Sent: Cancel would stop nothing (Board #395).
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(forking) }
                if case .ready(let preview) = plan {
                    ToolbarItem(placement: .confirmationAction) {
                        if forking {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Fork") {
                                forking = true
                                Task {
                                    await fork(preview)
                                    forking = false
                                    dismiss()
                                }
                            }
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(forking)
        #if os(macOS)
        .frame(width: 460, height: 480)
        #endif
    }
}

/// A managed Pi that does not run now: how it ended, and Resume, which
/// opens the conversation in a new Pi and sends it nothing.
struct ManagedEndedBar: View {
    let ended: String
    /// nil: it cannot be resumed (no file yet, or etd does not say).
    let resume: (@MainActor () async -> Void)?
    @State private var resuming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(ended, systemImage: "pause.circle").font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let resume {
                HStack(spacing: 10) {
                    Button {
                        resuming = true
                        Task {
                            await resume()
                            resuming = false
                        }
                    } label: {
                        Text("Resume").fontWeight(.semibold).frame(minHeight: 30)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(resuming)
                    if resuming { ProgressView().controlSize(.small) }
                    Text("A new Pi opens this conversation. Nothing is sent to it.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: 760, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}

/// A managed session whose page cannot show: none recorded yet, or an old
/// link. It never starts anything.
struct ManagedNoPage: View {
    let row: AgentFeed.Row?
    /// Its last conversation in the Logbook, when there is one.
    var openLogbook: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label("Managed Pi", systemImage: "rectangle.slash")
        } description: {
            Text(row?.ended ?? (row == nil
                ? "This managed Pi does not run now. A managed Pi has no terminal, so there is nothing else to show."
                : "Its conversation is not in the Logbook yet."))
        } actions: {
            if let openLogbook { Button("Open in Logbook", action: openLogbook) }
        }
        .background(Color(Theme.background))
    }
}

/// Where a forked conversation came from, and where it went on: both stay,
/// and each opens the other.
struct ManagedForkLinks: View {
    let source: Live.Source?
    let forks: [Live.ManagedSession]
    let open: (String) -> Void

    var body: some View {
        if source != nil || !forks.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if let source {
                    link("Forked from an earlier conversation, which stays as it was.", button: "Open the original") { open(source.sessionId) }
                }
                ForEach(forks) { fork in
                    link("Went on in a fork\(fork.running ? " that runs now" : "").", button: "Open the fork") { open(fork.sessionId) }
                }
            }
            .font(.footnote)
        }
    }

    private func link(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch").foregroundStyle(.secondary)
            Text(text).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button(button, action: action).buttonStyle(.borderless)
        }
        .accessibilityElement(children: .combine)
    }
}
