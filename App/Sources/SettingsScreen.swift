import SwiftUI

/// ⋯ → Settings (PLAN-ui-cleanup U3): everything that is set once, in one
/// place, so the ⋯ menu keeps the things used every day.
struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    let session: SessionController
    let done: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if session.server.isIroh {
                    Section {
                        NavigationLink { NetworkView(session: session) } label: {
                            Label("Network", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        .disabled(session.state != .connected)
                    } footer: {
                        Text("Machines and devices of the network; add a phone or a machine.")
                    }
                }
                SettingsLinks(session: session)
                Section {
                    Button {
                        done()
                        model.closeSession()
                    } label: {
                        Label("Servers", systemImage: "server.rack")
                    }
                } footer: {
                    Text("Leaves \(session.server.displayName) for the list of servers.\n\n\(AppInfo.buildLabel)")
                        .font(.caption.monospaced())
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) }
            }
        }
    }
}

/// The settings both Settings and the server list show.
struct SettingsLinks: View {
    let session: SessionController?
    var footer: String?

    var body: some View {
        Section {
            NavigationLink { VocabularyView(session: session) } label: {
                Label("Dictation words", systemImage: "character.book.closed")
            }
            NavigationLink { ReadAloudSettingsView(session: session) } label: {
                Label("Read aloud", systemImage: "speaker.wave.2")
            }
            NavigationLink { KeyView() } label: {
                Label("This device's key", systemImage: "key")
            }
            NavigationLink { DebugLogView() } label: {
                Label("Debug log", systemImage: "doc.text")
            }
        } footer: {
            if let footer { Text(footer).font(.caption.monospaced()) }
        }
    }
}
