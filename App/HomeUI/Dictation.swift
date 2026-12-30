import Observation
import SwiftUI

/// A text that the owner types or says: the words of a reply, or of a new
/// agent's first prompt.
@MainActor @Observable
final class Dictation {
    var text = "" {
        // Sent or cleared: nothing of it to learn from.
        didSet { if text.isEmpty { dictated = nil } }
    }
    /// The agent's prefix for files: a spoken "at <file>" becomes `@path`.
    @ObservationIgnored var mention: String?
    /// Its sheet is open: the mic listens only then.
    @ObservationIgnored fileprivate(set) var isOpen = false
    /// The text as the last dictation left it: names the owner corrects
    /// after it can be learned (LearnBar).
    private(set) var dictated: String?
    private let voice = VoiceInput()

    #if os(macOS)
    /// Names the recognizer should prefer (the iPhone has its Vocabulary).
    @ObservationIgnored var names: [String]

    init(names: [String] = []) { self.names = names }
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
        let names: [String] = []
        #else
        Vocabulary.shared.refreshFromScreens(windowNames: names, screens: [])
        #endif
        await voice.start(contextualStrings: names + Vocabulary.shared.contextualStrings,
                          languageModel: Vocabulary.shared.languageModel) { [weak self] heard in
            self?.add(heard)
        }
        // It asked for the mic, and the sheet closed meanwhile.
        if !isOpen { await finish() }
    }

    /// Ends the dictation, if it runs; its words are in `text` then.
    func finish() async {
        guard listening else { return }
        add(await voice.stop())
    }

    private func add(_ heard: String) {
        text = join(text, Vocabulary.shared.correct(heard, mention: mention))
        dictated = text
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
        let hint = listening ? "Listening…" : placeholder
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField(hint, text: listening ? .constant(dictation.live) : $dictation.text, prompt: Text(hint), axis: .vertical)
                    .lineLimit(2...8)
                    #if os(macOS)
                    .textFieldStyle(.plain)
                    // In a form the Mac puts the title beside the field, and
                    // writes from the right.
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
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
                #if os(macOS)
                .help(listening ? "Stop (⇧⌘D)" : "Dictate (⇧⌘D)")
                .keyboardShortcut("d", modifiers: [.command, .shift])
                #endif
            }
            if let error = dictation.error { Text(error).font(.caption).foregroundStyle(.red) }
            if !listening { LearnBar(original: dictation.dictated, edited: dictation.text) }
        }
    }
}

#if os(macOS)
/// Gives a field the keys when it comes and its window has them. Not before:
/// SwiftUI takes them from an open sheet and from another window too, in the
/// middle of the words that the owner types there.
private struct TakesKeys: ViewModifier {
    let typing: FocusState<Bool>.Binding
    @State private var place = Place()

    /// Knows the field's window.
    @MainActor private final class Place { weak var view: NSView? }

    private struct Marker: NSViewRepresentable {
        let place: Place

        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            place.view = view
            return view
        }

        func updateNSView(_ view: NSView, context: Context) {}
    }

    func body(content: Content) -> some View {
        content.background(Marker(place: place)).task {
            // Before the layout it has no effect.
            try? await Task.sleep(for: .milliseconds(100))
            while !inFront, !Task.isCancelled {
                for await _ in NotificationCenter.default.notifications(named: NSWindow.didBecomeKeyNotification).map({ _ in () }) where inFront { break }
                // After the click that brought the window to the front.
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled else { return }
            typing.wrappedValue = true
            // The Mac selects words that are there: the next letter would
            // replace them.
            try? await Task.sleep(for: .milliseconds(50))
            if typing.wrappedValue { NSApp.sendAction(#selector(NSResponder.moveToEndOfDocument(_:)), to: nil, from: nil) }
        }
    }

    private var inFront: Bool { place.view?.window?.isKeyWindow == true }
}

extension View {
    /// A field that is ready to type in, with the cursor behind the words that
    /// are there.
    func takesKeys(_ typing: FocusState<Bool>.Binding) -> some View {
        modifier(TakesKeys(typing: typing))
    }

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
        onAppear { dictation.isOpen = true }
            .onDisappear {
                dictation.isOpen = false
                Task { await dictation.finish() }
            }
    }
}
