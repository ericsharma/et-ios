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
                Section {
                    NavigationLink { NetworkView(session: session) } label: {
                        Label("Network", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .disabled(session.state != .connected)
                } footer: {
                    Text("Machines and devices of the network; add a phone or a machine.")
                }
                TerminalTextSize()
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
            NavigationLink { DebugLogView() } label: {
                Label("Debug log", systemImage: "doc.text")
            }
        } footer: {
            if let footer { Text(footer).font(.caption.monospaced()) }
        }
    }
}

/// The text size of every terminal and of select mode (plans/008). A pinch
/// on a terminal changes it too.
struct TerminalTextSize: View {
    @State private var size = TerminalHost.fontSize

    var body: some View {
        Section {
            Stepper(value: $size, in: TerminalHost.fontSizes, step: 1) {
                LabeledContent("Text size", value: "\(Int(size)) pt")
            }
            Text("~/et-ios $ etd task show 311\n✻ Working… (esc to interrupt)")
                .font(.system(size: size, design: .monospaced))
                .foregroundStyle(Color(Theme.foreground))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color(Theme.background), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            if size != TerminalHost.defaultFontSize {
                Button("Back to \(Int(TerminalHost.defaultFontSize)) pt") { size = TerminalHost.defaultFontSize }
            }
        } header: {
            Text("Terminal")
        } footer: {
            Text("Or pinch a terminal with two fingers.")
        }
        .onChange(of: size) { _, new in TerminalHost.fontSize = new }
        .onReceive(NotificationCenter.default.publisher(for: TerminalHost.fontSizeChanged)) { _ in
            if size != TerminalHost.fontSize { size = TerminalHost.fontSize }
        }
    }
}
