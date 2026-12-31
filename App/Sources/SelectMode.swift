import ETCore
import SwiftUI
import UIKit

/// Opens select mode for a window, optionally pre-selecting some text.
struct SelectModeRequest: Identifiable {
    let id = UUID()
    let page: WindowPage
    let initialSelection: String?
}

/// The frozen text of a terminal for select mode: history plus screen, with
/// soft-wrapped rows joined back into their logical lines.
struct TerminalText {
    var text: String
    /// UTF-16 offset where the visible screen begins (for a transcript:
    /// where the agent's last reply begins).
    var screenStart: Int
    /// The user's prompts, drawn in the accent color (transcripts only).
    var prompts: [NSRange] = []

    /// An agent's transcript as one text: each prompt, then the reply,
    /// with a blank line between them. Exact text, nothing cut off by the
    /// screen's width or scrollback.
    init(turns: [Transcript.Turn]) {
        var text = ""
        var prompts: [NSRange] = []
        var lastReply = 0
        for turn in turns {
            if !text.isEmpty { text += "\n\n" }
            let at = (text as NSString).length
            text += turn.prompt
            prompts.append(NSRange(location: at, length: (turn.prompt as NSString).length))
            lastReply = at
            if !turn.reply.isEmpty {
                text += "\n\n"
                lastReply = (text as NSString).length
                text += turn.reply
            }
        }
        self.text = text
        self.screenStart = lastReply
        self.prompts = prompts
    }

    init(text: String, screenStart: Int) {
        self.text = text
        self.screenStart = screenStart
    }
}

/// What select mode shows: the terminal's text, or (sessions the Logbook
/// records) the whole transcript.
enum SelectSource: Hashable { case transcript, screen }

extension TerminalHost {
    func frozenText() -> TerminalText {
        let t = terminal
        var rows: [(text: String, wrapped: Bool)] = []
        var row = t.buffer.totalLinesTrimmed
        while let line = t.getScrollInvariantLine(row: row) {
            rows.append((line.translateToString(trimRight: true), line.isWrapped))
            row += 1
        }
        var lines: [String] = []
        var current: String?
        var lineOfRow: [Int] = []  // logical line index of each physical row
        for (text, wrapped) in rows {
            if wrapped, current != nil {
                current! += text
            } else {
                if let current { lines.append(current) }
                current = text
            }
            lineOfRow.append(lines.count)
        }
        if let current { lines.append(current) }
        while lines.last?.isEmpty == true { lines.removeLast() }
        let screenTop = max(0, rows.count - t.rows)
        let screenLine = min(lineOfRow.indices.contains(screenTop) ? lineOfRow[screenTop] : 0, max(lines.count - 1, 0))
        let screenStart = lines.prefix(screenLine).reduce(0) { $0 + ($1 as NSString).length + 1 }
        return TerminalText(text: lines.joined(separator: "\n"), screenStart: screenStart)
    }
}

/// Talks to the text view from the toolbar.
@MainActor @Observable
final class SelectModeModel {
    @ObservationIgnored weak var textView: SelectTextView?
    @ObservationIgnored var screenStart = 0
    /// Which end of the selection the scrub bar moves.
    var movingStart = false
    /// Characters copied by copy-on-select, for the header.
    var autoCopied: Int?
    @ObservationIgnored private var copyTask: Task<Void, Never>?

    /// Copy-on-select: the selection goes to the clipboard once it stops
    /// changing for a moment (drags and the scrub bar change it a lot).
    func selectionChanged() {
        copyTask?.cancel()
        copyTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let text = selectedText
            guard !text.isEmpty else { return }
            UIPasteboard.general.string = text
            autoCopied = text.count
        }
    }

    #if ET_DEV_VOLUME_KEYS
    @ObservationIgnored private var lastPress: (up: Bool, at: Date)?

    /// A volume button press. Each press moves the chosen end one character
    /// right away, so holding a button keeps moving. Up and down pressed
    /// together (opposite directions within a third of a second) swaps
    /// Start/End instead; holding one button only ever repeats one
    /// direction, so it never swaps by accident.
    func volumePressed(up: Bool) {
        let now = Date()
        if let last = lastPress, last.up != up, now.timeIntervalSince(last.at) < 0.33 {
            // This press undoes the first one's move, then swap ends.
            nudge(forward: up)
            movingStart.toggle()
            lastPress = nil
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            return
        }
        nudge(forward: up)
        lastPress = (up, now)
    }
    #endif

    /// Move the chosen end one character forward/back.
    func nudge(forward: Bool) {
        textView?.moveEnd(start: movingStart, forward: forward)
    }

    /// Move the chosen end over a word forward/back.
    func nudgeWord(forward: Bool) {
        textView?.moveEnd(start: movingStart, forward: forward, byWord: true)
    }

    var selectedText: String {
        guard let tv = textView, tv.selectedRange.length > 0 else { return "" }
        return (tv.text as NSString).substring(with: tv.selectedRange)
    }

    /// Find's matches in the text, the current one in view (plans/008).
    func highlight(_ find: TextFind) {
        textView?.highlight(find.matches.map(\.range), current: find.currentMatch?.range)
    }

    func selectScreen() {
        guard let tv = textView else { return }
        let length = (tv.text as NSString).length
        tv.select(NSRange(location: min(screenStart, length), length: max(0, length - screenStart)))
    }

    /// Wrapped and multi-line text as one line (for long commands).
    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// Select mode (frozen screen, selection gestures, copy toolbar). Shown over
/// the terminal area; live output keeps going to the hidden terminal.
struct SelectModeView: View {
    let session: SessionController
    let request: SelectModeRequest
    @State private var model = SelectModeModel()
    #if ET_DEV_VOLUME_KEYS
    @State private var volume = VolumeButtons()
    #endif
    @State private var frozen: TerminalText?
    @State private var copied: String?
    @State private var source = SelectSource.screen
    @State private var transcript: TerminalText?
    @State private var transcriptStatus: String?
    /// Find (⌘F, plans/008).
    @Environment(\.findCommand) private var findCommand
    @State private var findQuery = ""
    @State private var found = TextFind.none

    /// The Logbook has the session's transcript, or will once its agent
    /// is asked something. One set to Do not record falls back to the
    /// screen (`loadTranscript`).
    private var hasTranscript: Bool {
        request.page.transcript != nil || session.recordsTranscript(request.page, agent: session.copilotAgent(for: request.page))
    }
    private var shown: TerminalText? { source == .transcript ? transcript : frozen }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if hasTranscript {
                        // The whole transcript (exact text), or what the
                        // terminal shows.
                        Picker("Text", selection: $source) {
                            Text("Transcript").tag(SelectSource.transcript)
                            Text("Screen").tag(SelectSource.screen)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 170)
                    } else {
                        Label("Select", systemImage: "text.cursor").font(.subheadline.weight(.semibold))
                    }
                    Spacer()
                    if let findCommand {
                        Button { findCommand.ask(.open) } label: { Image(systemName: "magnifyingglass") }
                            .accessibilityLabel("Find")
                    }
                    // Which end the scrub bar moves.
                    Picker("The scrub bar moves", selection: $model.movingStart) {
                        Text("Start").tag(true)
                        Text("End").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 140)
                }
                if let transcriptStatus, source == .transcript {
                    Text(transcriptStatus).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                if let n = model.autoCopied {
                    Label("Copied \(n) characters", systemImage: "checkmark.circle.fill")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.green)
                }
                Text("tap word · double-tap line · triple-tap block · long-press + drag · the bar below moves the \(model.movingStart ? "start" : "end") by a letter, ‹‹ ›› by a word")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Theme.surface)
            if let findCommand, findCommand.isOpen {
                FindBar(command: findCommand, query: $findQuery, position: found.position, hasMatches: found.current != nil) { next in
                    if next { found.next() } else { found.previous() }
                    model.highlight(found)
                }
            }
            if let shown {
                SelectTextRepresentable(model: model, text: shown,
                                        initialSelection: source == .screen ? request.initialSelection : nil,
                                        sendToEditor: sendToEditor, copyOneLine: copyOneLine,
                                        watchFor: watchAction,
                                        switchWindow: { next in session.switchWindow(next: next) })
                    .id(source)
            } else {
                ZStack {
                    Color(Theme.background)
                    if source == .transcript, transcriptStatus == nil {
                        ProgressView("Reading \(session.agentName(for: request.page))'s transcript…").tint(.secondary)
                    }
                }
            }
            toolbar
        }
        .overlay(alignment: .top) {
            if let copied {
                Label(copied, systemImage: "doc.on.doc").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule()).padding(.top, 40)
            }
        }
        #if ET_DEV_VOLUME_KEYS
        .background { HiddenVolumeView(buttons: volume).frame(width: 1, height: 1) }
        .onDisappear { volume.stop() }
        .onAppear {
            volume.onPress = { [model] up in model.volumePressed(up: up) }
            volume.start()
        }
        #endif
        .onAppear {
            _ = request.page.terminal.view.resignFirstResponder()
            frozen = request.page.terminal.frozenText()
            if hasTranscript, request.initialSelection == nil { source = .transcript }
        }
        .onChange(of: shown?.screenStart, initial: true) { _, start in model.screenStart = start ?? 0 }
        .task { await loadTranscript() }
        // The words, the other text, or the bar closed: the matches again.
        .task(id: [findQuery, "\(source)", "\(shown?.text.count ?? -1)", "\(findCommand?.isOpen == true)"]) {
            // After a new text view is made for the other text.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            if findCommand?.isOpen != true { findQuery = "" }
            found = findCommand?.isOpen == true ? TextFind(findQuery, in: [shown?.text ?? ""], start: .last) : .none
            model.highlight(found)
        }
    }

    /// The session's transcript, from the Logbook (as Copilot reads it). On
    /// failure, fall back to the screen.
    private func loadTranscript() async {
        guard hasTranscript else { return }
        do {
            let result = try await session.transcript(for: request.page)
            guard !result.turns.isEmpty else {
                transcriptStatus = "No exchanges in the transcript yet"
                source = .screen
                return
            }
            transcript = TerminalText(turns: result.turns)
            transcriptStatus = "\(result.turns.count) exchanges · \(result.host) · prompts in blue, tool output left out"
        } catch {
            transcriptStatus = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            if source == .transcript { source = .screen }
        }
    }

    private var toolbar: some View {
        VStack(spacing: 8) {
            ScrubBar(model: model)
            HStack(spacing: 8) {
                tool("Copy", "doc.on.doc") { finish(copy: model.selectedText) }
                tool("One line", "arrow.right.to.line") { copyOneLine() }
                tool("Editor", "square.and.pencil") { sendToEditor() }
                if source == .transcript {
                    tool("Last reply", "text.bubble") { model.selectScreen() }
                } else {
                    tool("Screen", "rectangle.dashed") { model.selectScreen() }
                }
                tool("Done", "checkmark") { exit() }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Theme.surface)
    }

    private func tool(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium))
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func copyOneLine() { finish(copy: SelectModeModel.oneLine(model.selectedText)) }

    private func sendToEditor() {
        let text = model.selectedText
        exit()
        session.composeRequest = ComposeRequest(page: request.page, text: text)
    }

    /// Watch for this… for a manymux session's terminal; a managed one has none.
    private var watchAction: (() -> Void)? {
        guard request.page.mm != nil, !request.page.isManaged else { return nil }
        return watchFor
    }

    /// Watch for this… (Board #353): the selection, in this session's
    /// future output.
    private func watchFor() {
        guard let machine = request.page.mm?.machine else { return }
        let (text, name) = (model.selectedText, request.page.name)
        exit()
        session.watchRequest = WatchRequest(machine: machine, session: name, text: text)
    }

    /// Copying ends select mode.
    private func finish(copy text: String) {
        guard !text.isEmpty else { return }
        UIPasteboard.general.string = text
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        copied = "Copied \(text.count) characters"
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            exit()
        }
    }

    private func exit() {
        request.page.terminal.view.clearSelection()
        session.selectMode = nil
    }
}

/// Moves the chosen end of the selection (plans/008): drag along the bar, a
/// letter for each step, with a tick for each; a tap moves one letter toward
/// its side; ‹‹ and ›› move a word. On every device, and without the volume
/// buttons, which an app may not take over.
struct ScrubBar: View {
    let model: SelectModeModel
    /// The part of the drag already turned into steps.
    @State private var used: CGFloat = 0
    @State private var dragging = false
    private static let step: CGFloat = 11

    var body: some View {
        HStack(spacing: 8) {
            wordButton(forward: false)
            GeometryReader { geometry in track(width: geometry.size.width) }
            wordButton(forward: true)
        }
        .frame(height: 38)
    }

    private var end: String { model.movingStart ? "start" : "end" }

    private func track(width: CGFloat) -> some View {
        ZStack {
            Capsule().fill(Color.white.opacity(dragging ? 0.16 : 0.08))
            // Ticks that move with the finger.
            HStack(spacing: Self.step - 1) {
                ForEach(0..<max(Int(width / Self.step), 1), id: \.self) { _ in
                    Capsule().frame(width: 1, height: 10)
                }
            }
            .foregroundStyle(.secondary.opacity(0.45))
            .offset(x: used.truncatingRemainder(dividingBy: Self.step))
            .frame(width: width, alignment: .leading)
            .clipped()
            Label("Drag to move the \(end)", systemImage: "arrow.left.and.right")
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .background(Theme.surface.opacity(0.9), in: Capsule())
        }
        .frame(width: width)
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                dragging = true
                let steps = Int((drag.translation.width - used) / Self.step)
                guard steps != 0 else { return }
                used += CGFloat(steps) * Self.step
                for _ in 0..<abs(steps) { model.nudge(forward: steps > 0) }
                UISelectionFeedbackGenerator().selectionChanged()
            }
            .onEnded { drag in
                if used == 0, abs(drag.translation.width) < Self.step {
                    model.nudge(forward: drag.location.x > width / 2)
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                used = 0
                dragging = false
            })
        .accessibilityElement()
        .accessibilityLabel("Move the \(end) of the selection")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.nudge(forward: true)
            case .decrement: model.nudge(forward: false)
            @unknown default: break
            }
        }
    }

    private func wordButton(forward: Bool) -> some View {
        Button {
            model.nudgeWord(forward: forward)
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            Image(systemName: forward ? "chevron.right.2" : "chevron.left.2")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 44, height: 38)
                .background(Color.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(forward ? "\(end.capitalized) a word on" : "\(end.capitalized) a word back")
    }
}

struct SelectTextRepresentable: UIViewRepresentable {
    let model: SelectModeModel
    let text: TerminalText
    let initialSelection: String?
    let sendToEditor: () -> Void
    let copyOneLine: () -> Void
    /// Watch for this… (Board #353); nil: not for this session.
    let watchFor: (() -> Void)?
    /// Two-finger swipe, as in the terminal: true = next window.
    let switchWindow: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, sendToEditor: sendToEditor, copyOneLine: copyOneLine, watchFor: watchFor)
    }

    func makeUIView(context: Context) -> SelectTextView {
        let tv = SelectTextView()
        tv.delegate = context.coordinator
        tv.onTwoFingerSwipe = switchWindow
        if text.prompts.isEmpty {
            tv.text = text.text
        } else {
            let styled = NSMutableAttributedString(string: text.text, attributes: [
                .font: tv.font as Any, .foregroundColor: Theme.foreground,
            ])
            for range in text.prompts {
                styled.addAttribute(.foregroundColor, value: tv.tintColor as Any, range: range)
            }
            tv.attributedText = styled
        }
        model.textView = tv
        DispatchQueue.main.async {
            let ns = tv.text as NSString
            if let initial = initialSelection, !initial.isEmpty {
                let found = ns.range(of: initial, options: .backwards)
                if found.location != NSNotFound {
                    tv.select(found)
                    tv.scrollRangeToVisible(found)
                    return
                }
            }
            tv.scrollRangeToVisible(NSRange(location: ns.length, length: 0))
        }
        return tv
    }

    func updateUIView(_ uiView: SelectTextView, context: Context) {}

    final class Coordinator: NSObject, UITextViewDelegate {
        let model: SelectModeModel
        let sendToEditor: () -> Void
        let copyOneLine: () -> Void
        let watchFor: (() -> Void)?
        init(model: SelectModeModel, sendToEditor: @escaping () -> Void, copyOneLine: @escaping () -> Void, watchFor: (() -> Void)?) {
            self.model = model
            self.sendToEditor = sendToEditor
            self.copyOneLine = copyOneLine
            self.watchFor = watchFor
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            MainActor.assumeIsolated { model.selectionChanged() }
        }

        /// The selection's own menu gets the select-mode actions too.
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            var actions = [
                UIAction(title: "Copy as one line", image: UIImage(systemName: "arrow.right.to.line")) { [copyOneLine] _ in copyOneLine() },
                UIAction(title: "Send to editor", image: UIImage(systemName: "square.and.pencil")) { [sendToEditor] _ in sendToEditor() },
            ]
            if let watchFor {
                actions.append(UIAction(title: "Watch for this…", image: UIImage(systemName: "eye")) { _ in watchFor() })
            }
            let extras = UIMenu(options: .displayInline, children: actions)
            return UIMenu(children: [extras] + suggestedActions)
        }
    }
}

/// A read-only text view with terminal-friendly selection gestures on top of
/// iOS's own (handles with magnifier, long-press + drag):
/// tap = shell word (path, URL, flag), double-tap = line, triple-tap = block
/// of consecutive non-empty lines.
final class SelectTextView: UITextView {
    private var ownTaps: [UITapGestureRecognizer] = []
    var onTwoFingerSwipe: ((Bool) -> Void)?

    init() {
        super.init(frame: .zero, textContainer: nil)
        isEditable = false
        isSelectable = true
        font = TerminalHost.font()
        textColor = Theme.foreground
        backgroundColor = Theme.background
        tintColor = UIColor(red: 0x89 / 255, green: 0xB4 / 255, blue: 0xFA / 255, alpha: 1)
        textContainerInset = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        textContainer.lineFragmentPadding = 0
        alwaysBounceVertical = true
        dataDetectorTypes = []

        let triple = UITapGestureRecognizer(target: self, action: #selector(tripleTapped(_:)))
        triple.numberOfTapsRequired = 3
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        double.numberOfTapsRequired = 2
        double.require(toFail: triple)
        let single = UITapGestureRecognizer(target: self, action: #selector(singleTapped(_:)))
        single.require(toFail: double)
        ownTaps = [single, double, triple]
        ownTaps.forEach(addGestureRecognizer)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.direction = direction
            swipe.numberOfTouchesRequired = 2
            addGestureRecognizer(swipe)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(fontSizeDidChange), name: TerminalHost.fontSizeChanged, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// A pinch on the terminal or Settings changed the text size.
    @objc private func fontSizeDidChange() {
        font = TerminalHost.font()
    }

    /// Find's matches (plans/008): all marked, the current one brighter and
    /// in view. Not selected: that would copy it.
    func highlight(_ ranges: [NSRange], current: NSRange?) {
        let all = NSRange(location: 0, length: textStorage.length)
        textStorage.beginEditing()
        textStorage.removeAttribute(.backgroundColor, range: all)
        for range in ranges where NSMaxRange(range) <= all.length {
            textStorage.addAttribute(.backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.3), range: range)
        }
        if let current, NSMaxRange(current) <= all.length {
            textStorage.addAttribute(.backgroundColor, value: UIColor.systemOrange.withAlphaComponent(0.8), range: current)
        }
        textStorage.endEditing()
        if let current { scrollRangeToVisible(current) }
    }

    @objc private func swiped(_ g: UISwipeGestureRecognizer) {
        onTwoFingerSwipe?(g.direction == .left)
    }

    /// Our taps replace the text view's own tap handling; its long-press,
    /// handle drags and magnifier stay.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let tap = gestureRecognizer as? UITapGestureRecognizer, !ownTaps.contains(tap), tap.view === self {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func select(_ range: NSRange) {
        _ = becomeFirstResponder()
        selectedRange = range
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func index(at gesture: UIGestureRecognizer) -> Int? {
        let point = gesture.location(in: self)
        guard let position = closestPosition(to: point) else { return nil }
        return offset(from: beginningOfDocument, to: position)
    }

    @objc private func singleTapped(_ g: UITapGestureRecognizer) {
        guard let i = index(at: g) else { return }
        let ns = text as NSString
        guard ns.length > 0 else { return }
        var start = min(i, ns.length - 1), end = start
        let space = CharacterSet.whitespacesAndNewlines
        func isWord(_ at: Int) -> Bool {
            guard let scalar = UnicodeScalar(ns.character(at: at)) else { return true }
            return !space.contains(scalar)
        }
        guard isWord(start) else { return }
        while start > 0, isWord(start - 1) { start -= 1 }
        while end < ns.length - 1, isWord(end + 1) { end += 1 }
        select(NSRange(location: start, length: end - start + 1))
    }

    @objc private func doubleTapped(_ g: UITapGestureRecognizer) {
        guard let i = index(at: g) else { return }
        select(lineRange(at: i))
    }

    @objc private func tripleTapped(_ g: UITapGestureRecognizer) {
        guard let i = index(at: g) else { return }
        let ns = text as NSString
        var range = lineRange(at: i)
        func isBlank(_ r: NSRange) -> Bool { ns.substring(with: r).trimmingCharacters(in: .whitespaces).isEmpty }
        guard !isBlank(range) else { select(range); return }
        // Grow over neighbouring non-empty lines.
        while range.location > 0 {
            let above = lineRange(at: range.location - 1)
            if isBlank(above) { break }
            range = NSRange(location: above.location, length: NSMaxRange(range) - above.location)
        }
        while NSMaxRange(range) < ns.length - 1 {
            let below = lineRange(at: NSMaxRange(range) + 1)
            if isBlank(below) { break }
            range = NSRange(location: range.location, length: NSMaxRange(below) - range.location)
        }
        select(range)
    }

    // MARK: - Moving an end by characters or words (the scrub bar)

    /// Moves the start or end of the selection one character (or word)
    /// forward or back, for precise ends. With no selection, selects the
    /// first character in view.
    func moveEnd(start movingStart: Bool, forward: Bool, byWord: Bool = false) {
        let ns = text as NSString
        guard ns.length > 0 else { return }
        let range = selectedRange
        if range.length == 0 {
            let top = closestPosition(to: CGPoint(x: textContainerInset.left + 2, y: contentOffset.y + textContainerInset.top + 4))
            let i = min(top.map { offset(from: beginningOfDocument, to: $0) } ?? 0, ns.length - 1)
            select(NSRange(location: i, length: 1))
            return
        }
        var lo = range.location, hi = NSMaxRange(range)  // hi is exclusive
        // A line break has no visible highlight, so an end never stops on
        // one: a single press crosses into the next/previous line.
        func isBreak(_ i: Int) -> Bool { i >= 0 && i < ns.length && ns.character(at: i) == 10 }
        if byWord {
            // Words as in a path or a name: letters, digits and _.
            func isWord(_ i: Int) -> Bool {
                guard i >= 0, i < ns.length, let scalar = UnicodeScalar(ns.character(at: i)) else { return false }
                return scalar == "_" || CharacterSet.alphanumerics.contains(scalar)
            }
            if movingStart {
                // To the start of the next word, or of the one before.
                if forward {
                    while lo < hi - 1, isWord(lo) { lo += 1 }
                    while lo < hi - 1, !isWord(lo) { lo += 1 }
                } else {
                    while lo > 0, !isWord(lo - 1) { lo -= 1 }
                    while lo > 0, isWord(lo - 1) { lo -= 1 }
                }
            } else {
                // To the end of the next word, or of the one before.
                if forward {
                    while hi < ns.length, !isWord(hi) { hi += 1 }
                    while hi < ns.length, isWord(hi) { hi += 1 }
                } else {
                    while hi > lo + 1, isWord(hi - 1) { hi -= 1 }
                    while hi > lo + 1, !isWord(hi - 1) { hi -= 1 }
                }
            }
        } else if movingStart {
            if forward {
                lo = min(lo + 1, hi - 1)
                while isBreak(lo), lo < hi - 1 { lo += 1 }
            } else {
                lo = max(lo - 1, 0)
                while isBreak(lo), lo > 0 { lo -= 1 }
            }
        } else {
            if forward {
                hi = min(hi + 1, ns.length)
                while isBreak(hi - 1), hi < ns.length { hi += 1 }
            } else {
                hi = max(hi - 1, lo + 1)
                while isBreak(hi - 1), hi > lo + 1 { hi -= 1 }
            }
        }
        // Keep composed characters (emoji, accents) whole.
        let fixed = ns.rangeOfComposedCharacterSequences(for: NSRange(location: lo, length: hi - lo))
        select(fixed)
        scrollRangeToVisible(NSRange(location: movingStart ? fixed.location : max(fixed.location, NSMaxRange(fixed) - 1), length: 1))
    }

    /// The logical line around `i`, without its newline.
    private func lineRange(at i: Int) -> NSRange {
        let ns = text as NSString
        var r = ns.lineRange(for: NSRange(location: min(max(i, 0), max(ns.length - 1, 0)), length: 0))
        if r.length > 0, ns.character(at: NSMaxRange(r) - 1) == 10 { r.length -= 1 }
        return r
    }
}
