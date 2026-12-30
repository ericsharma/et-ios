import CoreImage.CIFilterBuiltins
import ETCore
import ETOnboarding
import SwiftUI

// MARK: - Settings (⌘,)

struct SettingsView: View {
    var body: some View {
        TabView {
            NetworkSettings()
                .tabItem { Label("Network", systemImage: "network") }
            DictationSettings()
                .tabItem { Label("Dictation", systemImage: "mic") }
            AboutSettings()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 520, height: 420)
    }
}

/// The names dictation spells right (Vocabulary), as on the iPhone.
struct DictationSettings: View {
    @Environment(Fleet.self) private var fleet

    var body: some View {
        VocabularyView(desk: fleet.phase == .ready ? fleet : nil)
    }
}

struct NetworkSettings: View {
    @Environment(Fleet.self) private var fleet
    @Environment(Setup.self) private var setup
    @State private var invite: String?
    @State private var inviteError: String?
    @State private var confirmingUnpair = false
    /// The member a Revoke… asks about (plans/007).
    @State private var revoking: NetMember?
    @State private var revokeError: String?
    @State private var revokingNow = false

    var body: some View {
        Form {
            Section("This Mac") {
                LabeledContent("Machine name", value: setup.status?.machineName ?? fleet.hub?.name ?? "—")
                LabeledContent("etd", value: etdLine)
                if let bundled = bundledLine { LabeledContent("etd in this app", value: bundled) }
                if let pending = setup.etdPending {
                    Text(pending).font(.caption).foregroundStyle(.orange)
                    Button("Restart etd Now") { setup.restartEtdNow() }
                }
                LabeledContent("Login item", value: Setup.describe(Setup.agent.status))
                LabeledContent("Relays", value: NetworkPath.line(path: nil, relays: IrohLink.shared.relays, machine: false))
                if fleet.hub != nil {
                    Button("Unpair E.T.…", role: .destructive) { confirmingUnpair = true }
                }
            }
            if let network = fleet.network {
                Section {
                    ForEach(network.members) { member in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(member.name + tag(member), systemImage: member.isMachine ? "desktopcomputer" : "iphone")
                                Text(NetworkPath.line(path: member.isMachine ? fleet.path(of: member.name) : nil,
                                                      relays: member.relayUrls, machine: member.isMachine))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if canRevoke(member) {
                                Button("Revoke…", role: .destructive) { revoking = member }
                                    .controlSize(.small)
                                    .disabled(revokingNow)
                            }
                        }
                    }
                    if let revokeError { Text(revokeError).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                } header: {
                    Text("Network \(network.name)")
                } footer: {
                    Text("Revoke runs `etd revoke` on this Mac, which holds the network key.")
                }
            }
            Section("Invite") {
                HStack {
                    Button("Invite a Phone or Mac") { makeInvite(machine: false) }
                    Button("Invite a Machine") { makeInvite(machine: true) }
                }
                .disabled(fleet.phase != .ready)
                if let invite {
                    HStack(alignment: .top, spacing: 12) {
                        if let qr = Self.qrCode(invite) {
                            Image(nsImage: qr).interpolation(.none).resizable().frame(width: 120, height: 120)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(invite).font(.caption.monospaced()).textSelection(.enabled).lineLimit(4)
                            Button("Copy Link") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(invite, forType: .string)
                            }
                            Text("One use, valid 10 minutes. A machine: `etd join <link>` there.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let inviteError { Text(inviteError).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .task { await fleet.reloadNetwork() }
        .confirmationDialog("Unpair this Mac?", isPresented: $confirmingUnpair) {
            Button("Unpair", role: .destructive) {
                fleet.unpair()
                setup.start()
            }
        } message: {
            Text("E.T. forgets its pairing and pairs again at the next start. etd and manymux keep running.")
        }
        .confirmationDialog("Revoke \(revoking?.name ?? "")?", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            presenting: revoking) { member in
            Button("Revoke \(member.name)", role: .destructive) { revoke(member) }
        } message: { member in
            Text(member.isMachine
                ? "\(member.name) leaves the network on every machine, and its connections close within seconds. The network moves to a new key, since \(member.name) has the old one. It comes back only with a new invite."
                : "\(member.name) leaves the network on every machine, and its connections close within seconds. It comes back only with a new invite.")
        }
    }

    /// Not this Mac's etd (another machine revokes it), not this app.
    private func canRevoke(_ member: NetMember) -> Bool {
        setup.cli != nil && member.endpointId != fleet.hub?.irohEndpointId && member.endpointId != IrohLink.shared.endpointId
    }

    private func tag(_ member: NetMember) -> String {
        if member.endpointId == fleet.hub?.irohEndpointId { return " (this Mac)" }
        if member.endpointId == IrohLink.shared.endpointId { return " (this app)" }
        return ""
    }

    /// By id: two members may have one name, and `etd revoke <name>` takes both.
    private func revoke(_ member: NetMember) {
        guard let cli = setup.cli else { return }
        revokeError = nil
        revokingNow = true
        fleet.log.add("Revoking \(member.name) (\(member.endpointId.prefix(8)))")
        Task {
            defer { revokingNow = false }
            do {
                let output = try await Task.detached { try cli.run(["revoke", member.endpointId]) }.value
                fleet.log.add("etd revoke: \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
                fleet.flash("\(member.name) is revoked")
            } catch {
                revokeError = "Couldn't revoke \(member.name): \(error)"
                fleet.log.add("etd revoke \(member.name) failed: \(error)")
            }
            await fleet.reloadNetwork()
        }
    }

    /// The running etd: its version and the commit it was built from.
    private var etdLine: String {
        guard let status = setup.status else { return "—" }
        return "\(EtdRestart.describe(EtdRestart.build(of: status))), managed by \(setup.manager?.label ?? "?")"
    }

    /// The bundled etd, and a local etd in its place (Board #401).
    private var bundledLine: String? {
        guard let bundled = setup.bundledBuild else { return nil }
        guard let override = setup.etdOverride else { return EtdRestart.describe(bundled) }
        return "\(EtdRestart.describe(bundled)) · \(override)"
    }

    private func makeInvite(machine: Bool) {

        inviteError = nil
        Task {
            do { invite = try await fleet.invite(machine: machine) } catch { inviteError = Fleet.describe(error) }
        }
    }

    static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

struct AboutSettings: View {
    var body: some View {
        VStack(spacing: 8) {
            Text("E.T. for Mac").font(.title2.bold())
            Text(AppInfo.buildLabel).font(.caption.monospaced()).textSelection(.enabled)
            Text("Your manymux sessions on every machine, over etd.").foregroundStyle(.secondary)
            UpdatesRow().padding(.top, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
