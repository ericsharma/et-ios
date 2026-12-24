import Observation
import SwiftUI

/// A text that the owner types or says: the words of a reply, or of a new
/// agent's first prompt.
@MainActor @Observable
final class Dictation {
    var text = ""
    /// The agent's prefix for files: a spoken "at <file>" becomes `@path`.
    @ObservationIgnored var mention: String?
    /// Its sheet is open: the mic listens only then.
    @ObservationIgnored fileprivate var open = false
    private let voice = VoiceInput()

    #if os(macOS)
    /// Names the recognizer should prefer (the iPhone has its Vocabulary).
    @ObservationIgnored private let names: [String]

    init(names: [String]) { self.names = names }
    #endif

    var listening: Bool { voice.state == .listening }
    /// The recognizer reads the last words.
    var stopping: Bool { voice.state == .stopping }
    var error: String? { voice.error }
    var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// The text with the words of now after it.
    var live: String { join(text, voice.text) }

    func toggle() async {
        if listening { return await finish() }
        #if os(iOS)
        Speaker.shared.stop()
        await voice.start(contextualStrings: Vocabulary.shared.contextualStrings,
                          languageModel: Vocabulary.shared.languageModel) { [weak self] heard in
            self?.add(heard)
        }
        #else
        await voice.start(contextualStrings: names) { [weak self] heard in self?.add(heard) }
        #endif
        // It asked for the mic, and the sheet closed meanwhile.
        if !open { await finish() }
    }

    /// Ends the dictation, if it runs; its words are in `text` then.
    func finish() async {
        guard listening else { return }
        add(await voice.stop())
    }

    private func add(_ heard: String) {
        #if os(iOS)
        text = join(text, Vocabulary.shared.correct(heard, mention: mention))
        #else
        text = join(text, heard)
        #endif
    }

    private func join(_ a: String, _ b: String) -> String {
        [a, b].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// The field and the mic beside it.
struct DictationField: View {
    @Bindable var dictation: Dictation
    let placeholder: String
    var typing: FocusState<Bool>.Binding
    /// For Return on the Mac. On the iPhone that makes a new line.
    var send: () -> Void = {}

    #if os(iOS)
    private static let surface = Theme.surface
    #else
    /// Its sheet is light on a light Mac.
    private static let surface = Color(nsColor: .quaternarySystemFill)
    #endif

    var body: some View {
        let listening = dictation.listening
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField(listening ? "Listening…" : placeholder,
                          text: listening ? .constant(dictation.live) : $dictation.text, axis: .vertical)
                    .lineLimit(2...8)
                    #if os(macOS)
                    .textFieldStyle(.plain)
                    .returnSends(send)
                    #endif
                    .focused(typing)
                    .disabled(listening)
                    .padding(10)
                    .background(Self.surface, in: RoundedRectangle(cornerRadius: 10))
                Button {
                    typing.wrappedValue = false
                    Task { await dictation.toggle() }
                } label: {
                    Image(systemName: listening ? "stop.fill" : "mic.fill")
                        .foregroundStyle(listening ? .white : Color(Theme.background))
                        .frame(width: 44, height: 44)
                        .background(listening ? Color.red : Theme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(dictation.stopping)
                .accessibilityLabel(listening ? "Stop" : "Dictate")
            }
            if let error = dictation.error { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }
}

#if os(macOS)
extension View {
    /// For a field with several lines, as in an agent's terminal: Return
    /// sends, ⇧Return and ⌥Return make a new line.
    func returnSends(_ send: @escaping () -> Void) -> some View {
        onKeyPress(keys: [.return], phases: .down) { press in
            // An input method takes its own Return.
            if (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true { return .ignored }
            if press.modifiers.isDisjoint(with: [.shift, .option]) {
                send()
            } else {
                NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
            }
            return .handled
        }
    }
}
#endif

extension View {
    /// For the sheet with the field (not the field: it leaves the screen in a
    /// scroll too). When the sheet closes, the mic stops.
    func dictation(_ dictation: Dictation) -> some View {
        onAppear { dictation.open = true }
            .onDisappear {
                dictation.open = false
                Task { await dictation.finish() }
            }
    }
}
