import AppKit
import SwiftUI

/// Under the session, styled like the iOS key row: Upload on the left, a
/// big mic in the middle (on-device dictation), Paste and Send (Enter) on
/// the right. While listening, the live text floats above the bar. On an
/// agent's page the words go to its message.
struct InputBar: View {
    let visit: SessionVisit
    let voice: VoiceInput

    private var terminal: SessionTerminal { visit.terminal }

    /// Both sides have the same width, so the mic stays centered.
    private let sideWidth: CGFloat = 148

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                // A managed Pi has no prompt for the paths (plans/012).
                if !visit.isManaged {
                    barButton(systemName: "photo") { pickFiles() }
                        .help("Send files to \(terminal.ref.machine), for \(terminal.ref.name) (⇧⌘U)")
                        .keyboardShortcut("u", modifiers: [.command, .shift])
                }
            }
            .frame(width: sideWidth, alignment: .leading)
            Spacer(minLength: 4)
            micButton
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                barButton(systemName: "doc.on.clipboard") {
                    visit.paste()
                    visit.focus()
                }
                .help("Paste")
                Button {
                    visit.pressReturn()
                    visit.focus()
                } label: {
                    Image(systemName: "return")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 44, height: 40)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Send (Enter)")
            }
            .frame(width: sideWidth, alignment: .trailing)
        }
        .focusable(false)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color(nsColor: Theme.background))
        .environment(\.colorScheme, .dark)
        .disabled(!terminal.isAttached)
    }

    private func barButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 44, height: 40)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var micButton: some View {
        let listening = voice.state == .listening
        return Button { Task { await Self.toggle(voice, visit) } } label: {
            Image(systemName: listening ? "stop.fill" : "mic.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(listening ? .white : Color(nsColor: Theme.background))
                .frame(width: 60, height: 60)
                .background(listening ? Color.red : Theme.accent, in: Circle())
                .symbolEffect(.pulse, isActive: listening)
                .shadow(color: (listening ? Color.red : Theme.accent).opacity(0.4), radius: 8)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(voice.state == .stopping)
        .help(listening ? "Stop and type what you said (⇧⌘D)" : "Dictate (⇧⌘D)")
        .keyboardShortcut("d", modifiers: [.command, .shift])
    }

    /// Tap to start, tap to stop; the text is typed into the session
    /// without Return, so it can be edited before sending.
    static func toggle(_ voice: VoiceInput, _ visit: SessionVisit) async {
        switch voice.state {
        case .idle:
            let names = visit.desk.spokenNames
            Vocabulary.shared.refreshFromScreens(windowNames: names, screens: [])
            await voice.start(contextualStrings: names + Vocabulary.shared.contextualStrings,
                              languageModel: Vocabulary.shared.languageModel) { heard($0, visit) }
        case .listening:
            heard(await voice.stop(), visit)
        case .stopping:
            break
        }
    }

    /// The words of a stop, clicked or at the time limit.
    private static func heard(_ said: String, _ visit: SessionVisit) {
        // The owner's names spelled right; "at <file>" as the agent's mention.
        let text = Vocabulary.shared.correct(said, mention: visit.row?.profile?.mention)
        visit.desk.log.add("Dictated \(text.count) characters into \(visit.page.id)")
        visit.write(text)
        visit.focus()
    }

    /// A Finder file picker: any files, several at once.
    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "Send to ~/etd-downloads on \(terminal.ref.machine), for \(terminal.ref.name)."
        panel.prompt = "Send"
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, !panel.urls.isEmpty { visit.send(panel.urls) }
            visit.focus()
        }
        if let window = terminal.view.window {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(panel.runModal())
        }
    }
}

/// Live transcription over the bottom of the session while dictating, as on
/// iOS; an error from the mic shows in the same place.
struct ListeningBubble: View {
    let visit: SessionVisit
    let voice: VoiceInput

    var body: some View {
        Group {
            if voice.state != .idle {
                bubble
            } else if let error = voice.error {
                Text(error)
                    .font(.callout)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .onTapGesture { voice.error = nil }
            }
        }
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .environment(\.colorScheme, .dark)
        .animation(.snappy, value: voice.state)
    }

    /// Live transcription, as on iOS. Click to stop.
    private var bubble: some View {
        Button { Task { await InputBar.toggle(voice, visit) } } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "waveform").foregroundStyle(.red).symbolEffect(.variableColor, isActive: true)
                Text(voice.text.isEmpty ? "Listening…" : voice.text)
                    .font(.callout)
                    .foregroundStyle(voice.text.isEmpty ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(6)
                    .truncationMode(.head) // long dictation: show the latest words
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Click to stop").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            .shadow(radius: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 640)
        .padding(.horizontal, 12)
    }

}
