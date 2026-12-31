import AppKit
import ETCore
@preconcurrency import SwiftTerm
import SwiftUI

enum Theme {
    // Catppuccin Mocha, as on iOS.
    static let background = NSColor(hex: 0x181825)
    static let foreground = NSColor(hex: 0xCDD6F4)
    static let surface = Color(nsColor: NSColor(hex: 0x1E1E2E))
    static let accent = Color(nsColor: NSColor(hex: 0x89B4FA))
    static let bell = Color(nsColor: NSColor(hex: 0xF38BA8))
    static let ansi: [UInt32] = [
        0x45475A, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xBAC2DE,
        0x585B70, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xA6ADC8,
    ]
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// SwiftTerm's view, with images on the clipboard (⌘V) pasted into the
/// session (the image goes to the session's machine and its path is typed)
/// and dropped files sent there, the way a terminal types a local file's path.
final class ETTerminalView: TerminalView {
    var onPasteImage: ((Data) -> Void)?
    var onDropFiles: (([URL]) -> Void)?
    /// Watch for this… with the selection (Board #353); nil: not offered.
    var onWatch: ((String) -> Void)?
    /// A horizontal swipe (two fingers on a trackpad, one on a Magic
    /// Mouse): +1 when the fingers move left (next session), -1 when right.
    var onSwipe: ((Int) -> Void)?
    private var swipeX: CGFloat = 0
    private var swipeY: CGFloat = 0
    /// Set once this gesture went to a session, or turned out to be a scroll.
    private var swipeDecided = false
    private var swipeIsHorizontal = false

    override init(frame: CGRect, font: NSFont?) {
        super.init(frame: frame, font: font)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// With a selection: Copy, and Watch for This… (Board #353).
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let selection = getSelection(), !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return super.menu(for: event)
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
        if onWatch != nil {
            let item = NSMenuItem(title: "Watch for This…", action: #selector(watchForSelection), keyEquivalent: "")
            item.target = self
            item.representedObject = selection
            menu.addItem(item)
        }
        return menu
    }

    @objc private func watchForSelection(_ item: NSMenuItem) {
        if let text = item.representedObject as? String { onWatch?(text) }
    }

    /// SwiftTerm puts the clipboard between the paste markers as it is, so
    /// a marker in it would end the paste early (Board #170); such text is
    /// sent without its markers. Other text still goes through SwiftTerm.
    override func paste(_ sender: Any) {
        let board = NSPasteboard.general
        let text = board.string(forType: .string)
        if text == nil, let png = Self.png(from: board) {
            onPasteImage?(png)
            return
        }
        if let text, terminal.bracketedPasteMode, BracketedPaste.clean(text) != text {
            send(BracketedPaste.wrap(text))
            return
        }
        super.paste(sender)
    }

    /// Horizontal gestures go to another session; everything else scrolls as
    /// usual. SwiftTerm's `scrollWheel` can't be overridden, so a local event
    /// monitor sees the events first and swallows a swipe's. It works over
    /// the session's page too, which covers this view.
    private var scrollMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        guard window != nil else { return }
        // Not the rest of the swipe that brought it here.
        swipeDecided = true
        swipeIsHorizontal = false
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === self.window, self.onSwipe != nil, event.hasPreciseScrollingDeltas,
                  self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
            return self.swipe(event) ? nil : event
        }
    }

    /// A wide table or code on the page: it scrolls sideways itself.
    private func scrollsSideways(under event: NSEvent) -> Bool {
        guard let scroller = window?.contentView?.hitTest(event.locationInWindow)?.enclosingScrollView,
              let content = scroller.documentView else { return false }
        return content.frame.width > scroller.contentView.bounds.width + 1
    }

    /// True when the event is part of a swipe (then it doesn't scroll).
    private func swipe(_ event: NSEvent) -> Bool {
        if event.phase.contains(.began) {
            swipeX = 0
            swipeY = 0
            swipeDecided = scrollsSideways(under: event)
            swipeIsHorizontal = false
        }
        // The momentum after a swipe belongs to it.
        if event.phase.isEmpty, !event.momentumPhase.isEmpty { return swipeIsHorizontal }
        if !swipeDecided {
            swipeX += event.scrollingDeltaX
            swipeY += event.scrollingDeltaY
            if abs(swipeY) > 12, abs(swipeY) > abs(swipeX) {
                swipeDecided = true
            } else if abs(swipeX) > 50, abs(swipeX) > 2 * abs(swipeY) {
                swipeDecided = true
                swipeIsHorizontal = true
                // With natural scrolling the deltas follow the fingers.
                let fingers = event.isDirectionInvertedFromDevice ? swipeX : -swipeX
                onSwipe?(fingers < 0 ? 1 : -1)
            }
        }
        return swipeIsHorizontal || (!swipeDecided && abs(swipeX) > abs(swipeY))
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let board = sender.draggingPasteboard
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            onDropFiles?(urls)
            return true
        }
        if let png = Self.png(from: board) {
            onPasteImage?(png)
            return true
        }
        return false
    }

    static func png(from board: NSPasteboard) -> Data? {
        if let png = board.data(forType: .png) { return png }
        guard let tiff = board.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

/// One manymux session shown in a window: SwiftTerm's view plus the
/// attachment that feeds it. Detaching keeps the view and its contents;
/// attaching again repaints.
@MainActor @Observable
final class SessionTerminal: NSObject {
    enum Status: Equatable {
        case attaching
        case live
        case detached
        case failed(String)
        case ended(Int)
    }

    private(set) var ref: SessionRef
    /// View only (plans/007): attached read-only, and nothing of it reaches
    /// the session: no keys, paste, files, rename or size.
    let readOnly: Bool
    private(set) var status: Status = .detached
    /// The session's size when it isn't the view's (another client is smaller).
    private(set) var sessionSize: (cols: Int, rows: Int)?
    /// Where it is on the screen: it has one view, so one window at a time.
    weak var visit: SessionVisit?
    /// Bells in a visible session don't notify.
    var isVisible: Bool { visit != nil }
    @ObservationIgnored let view: ETTerminalView
    @ObservationIgnored private weak var fleet: Fleet?
    @ObservationIgnored private var handle: MmAttachHandle?
    @ObservationIgnored private var input: SessionInput?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var awaitingOutput = false
    @ObservationIgnored private var sentSize: (cols: Int, rows: Int)?
    /// The size the view has room for (the terminal may show the session's instead).
    @ObservationIgnored private var viewSize: (cols: Int, rows: Int)?
    @ObservationIgnored private var retries = 0
    /// The owner typed something and no Return after it.
    @ObservationIgnored private(set) var isWriting = false

    var isAttached: Bool { status == .attaching || status == .live }
    /// The view has the session's own screen, not an older one.
    var hasScreen: Bool { status == .live && !awaitingOutput }
    var showsMenu: Bool { view.getTerminal().showsMenu }

    init(ref: SessionRef, fleet: Fleet, readOnly: Bool = false) {
        self.ref = ref
        self.fleet = fleet
        self.readOnly = readOnly
        view = ETTerminalView(frame: CGRect(x: 0, y: 0, width: 800, height: 500),
                              font: NSFont.monospacedSystemFont(ofSize: Self.fontSize, weight: .regular))
        super.init()
        view.terminalDelegate = self
        view.nativeBackgroundColor = Theme.background
        view.nativeForegroundColor = Theme.foreground
        view.caretColor = Theme.foreground
        view.installColors(Theme.ansi.map {
            SwiftTerm.Color(red: UInt16(($0 >> 16) & 0xFF) * 257, green: UInt16(($0 >> 8) & 0xFF) * 257, blue: UInt16($0 & 0xFF) * 257)
        })
        view.optionAsMetaKey = true
        view.onPasteImage = { [weak self] png in self?.pasteImage(png) }
        view.onDropFiles = { [weak self] urls in self?.sendFiles(urls) }
        if !readOnly {
            view.onWatch = { [weak self] text in
                guard let self else { return }
                self.fleet?.watchRequest = WatchRequest(machine: self.ref.machine, session: self.ref.name, text: text)
            }
        }
    }

    // MARK: - Font size (View → Bigger / Smaller)

    static var fontSize: CGFloat {
        get { UserDefaults.standard.object(forKey: "fontSize") as? CGFloat ?? 13 }
        set { UserDefaults.standard.set(newValue, forKey: "fontSize") }
    }

    func applyFontSize() {
        view.font = NSFont.monospacedSystemFont(ofSize: Self.fontSize, weight: .regular)
    }

    // MARK: - Attach

    func attach(host: IrohHost, machine: String?) {
        detach()
        let generation = UUID()
        self.generation = generation
        status = .attaching
        awaitingOutput = true
        let input = SessionInput()
        self.input = input
        let terminal = view.getTerminal()
        let size = viewSize ?? (cols: terminal.cols, rows: terminal.rows)
        let name = ref.name
        fleet?.log.add("Attaching \(ref.id) \(size.cols)x\(size.rows)")
        task = Task {
            do {
                let handle = try await host.mmAttach(machine: machine, name: name, cols: size.cols, rows: size.rows,
                                                     history: 5000, readOnly: readOnly)
                guard self.generation == generation else {
                    await handle.detach()
                    return
                }
                self.handle = handle
                sentSize = size
                setSessionSize(cols: handle.cols, rows: handle.rows)
                status = .live
                retries = 0
                // The window changed size while attaching.
                if let viewSize, viewSize != size { viewResized(cols: viewSize.cols, rows: viewSize.rows) }
                // One writer, so what is typed stays in order.
                Task {
                    await input.run { try await handle.write($0) }
                    // A write failed: this ends the stream, and it attaches again.
                    if self.generation == generation { await handle.detach() }
                }
                while true {
                    let output = try await handle.next()
                    guard self.generation == generation else { return }
                    if !self.handle(output) { return }
                }
            } catch {
                guard self.generation == generation else { return }
                attachEnded(error, host: host, machine: machine)
            }
        }
    }

    /// Leaves the session running.
    func detach() {
        generation = UUID()
        task?.cancel()
        task = nil
        input?.close()
        input = nil
        if let handle {
            Task { await handle.detach() }
        }
        handle = nil
        if isAttached { status = .detached }
    }

    func failed(_ message: String) {
        status = .failed(message)
    }

    /// One output of the session; false after `exit`.
    private func handle(_ output: MmOut) -> Bool {
        switch output {
        case .history(let bytes), .data(let bytes):
            if awaitingOutput {
                // Attaching again: the session repaints from scratch.
                awaitingOutput = false
                view.getTerminal().resetToInitialState()
            }
            view.feed(byteArray: bytes[...])
        case .resync(let bytes):
            awaitingOutput = false
            view.getTerminal().resetToInitialState()
            view.feed(byteArray: bytes[...])
        case .size(let cols, let rows):
            setSessionSize(cols: cols, rows: rows)
        case .event:
            fleet?.scheduleRefresh(ref.machine)
        case .renamed(let name, let refused):
            if let name {
                fleet?.log.add("Renamed \(ref.id) → \(name)")
                fleet?.renamed(ref, to: name)
            } else {
                fleet?.flash("Rename refused: \(refused ?? "?")")
            }
        case .exit(let code):
            fleet?.log.add("\(ref.id) exited (\(code))")
            handle = nil
            input?.close()
            status = .ended(code)
            fleet?.ended(ref)
            return false
        }
        return true
    }

    /// A closed stream on a live connection attaches again, up to three times.
    private func attachEnded(_ error: any Error, host: IrohHost, machine: String?) {
        fleet?.log.add("Attach \(ref.id) ended: \(error)")
        handle = nil
        input?.close()
        if case HostError.closed = error, retries < 3 {
            retries += 1
            status = .attaching
            Task {
                try? await Task.sleep(for: .seconds(1))
                if self.status == .attaching, self.handle == nil { self.fleet?.reattach(self) }
            }
            return
        }
        status = .failed(Fleet.describe(error))
    }

    /// The session took a size: show it, even if the view is another size.
    private func setSessionSize(cols: Int, rows: Int) {
        let terminal = view.getTerminal()
        let room = viewSize ?? (cols: terminal.cols, rows: terminal.rows)
        sessionSize = (cols, rows) == room ? nil : (cols, rows)
        guard cols > 1, rows > 1, cols != terminal.cols || rows != terminal.rows else { return }
        terminal.resize(cols: cols, rows: rows)
        view.needsDisplay = true
    }

    /// The window changed size: ask the session for the view's size.
    private func viewResized(cols: Int, rows: Int) {
        guard let handle, status == .live, !readOnly else { return }
        if let sentSize, sentSize == (cols, rows) { return }
        sentSize = (cols, rows)
        Task {
            do { try await handle.resize(cols: cols, rows: rows) } catch { fleet?.log.add("Resize failed: \(error)") }
        }
    }

    /// Takes the session to the window's size again (after a smaller client left).
    func fitToWindow() {
        sentSize = nil
        let terminal = view.getTerminal()
        let room = viewSize ?? (cols: terminal.cols, rows: terminal.rows)
        viewResized(cols: room.cols, rows: room.rows)
    }

    /// It has this name now.
    func renamed(to name: String) { ref.name = name }

    func rename(to name: String) {
        guard let handle, !readOnly else { return }
        Task {
            do { try await handle.rename(to: name) } catch { fleet?.flash("Rename failed: \(Fleet.describe(error))") }
        }
    }

    func send(_ bytes: [UInt8]) {
        guard !readOnly else { return refuse() }
        input?.type(bytes)
    }

    /// A view-only terminal sends nothing.
    func refuse() {
        fleet?.flash(Self.viewOnly)
    }

    static let viewOnly = "View only: nothing was sent."

    /// A message. Several lines go as a paste: one message for the agent,
    /// not one per line. Returns when the session has it, or why it has not.
    func type(_ text: String, pressEnter: Bool) async -> SendResult {
        guard status == .live, let input, !readOnly else { return .notSent }
        let result = await input.send((text.contains("\n") ? BracketedPaste.wrap(text) : Array(text.utf8)) + (pressEnter ? [0x0D] : []))
        if result != .sent { fleet?.log.add("A message to \(ref.id) did not get there: \(result)") }
        return result
    }

    /// Gives the keyboard back to the terminal (after a toolbar button).
    func focus() {
        view.window?.makeFirstResponder(view)
    }

    // MARK: - Images and files

    func pasteImage(_ png: Data, sent: @escaping () -> Void = {}) {
        guard !readOnly else { return refuse() }
        guard let handle else { return }
        fleet?.log.add("Pasting image (\(png.count) bytes) into \(ref.id)")
        Task {
            do {
                try await handle.paste(kind: "png", bytes: png)
                sent()
            } catch { fleet?.flash("Paste failed: \(Fleet.describe(error))") }
        }
    }

    /// Dropped or picked files and folders: sent to ~/etd-downloads on the
    /// session's machine, and their paths typed (quoted, then a space, no
    /// Enter) unless etd typed them. Image data with no file (a drag from
    /// a browser) is pasted as before.
    func sendFiles(_ urls: [URL], sent: @escaping () -> Void = {}) {
        guard !readOnly else { return refuse() }
        fleet?.send(urls, to: ref.machine, session: ref.name) { [weak self] delivered in
            guard let self else { return }
            if !delivered.typed, !delivered.paths.isEmpty {
                send(Array((delivered.paths.map(Self.shellQuoted).joined(separator: " ") + " ").utf8))
            }
            sent()
        }
    }

    static func shellQuoted(_ path: String) -> String {
        path.allSatisfy { $0.isLetter || $0.isNumber || "/._-~".contains($0) } ? path : "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

extension SessionTerminal: @preconcurrency TerminalViewDelegate {
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        // Nor the terminal's own reports, which start with Esc.
        guard !readOnly else { return data.first == 0x1B ? () : refuse() }
        // Not the reports of the mouse and the terminal: they start with Esc.
        if data.last == 0x0D || data.first == 0x03 {
            isWriting = false
        } else if data.first.map({ $0 >= 0x20 }) == true || data.starts(with: BracketedPaste.start) {
            isWriting = true
        }
        send(Array(data))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        viewSize = (newCols, newRows)
        viewResized(cols: newCols, rows: newRows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), LocalLink.opens(url) else { return }
        // A link to the session's machine itself (Board #452): its port, here.
        if LocalLink.port(url) != nil, let fleet {
            fleet.openLocalLink(url, machine: ref.machine, session: ref.name)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    func bell(source: TerminalView) {
        if !NSApp.isActive || !isVisible { NSApp.requestUserAttention(.informationalRequest) }
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        guard let text = String(data: content, encoding: .utf8) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
}

/// Hosts a session's terminal view in SwiftUI.
struct TerminalPane: NSViewRepresentable {
    let visit: SessionVisit
    /// False: its page is over it, and the keys go there.
    let takesKeys: Bool

    func makeNSView(context: Context) -> Container {
        let container = Container()
        container.takesKeys = takesKeys
        place(in: container)
        return container
    }

    func updateNSView(_ container: Container, context: Context) {
        container.takesKeys = takesKeys
        if visit.terminal.view.superview !== container { place(in: container) }
    }

    final class Container: NSView {
        var takesKeys = false

        /// In a new window it is there before the window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            giveKeys()
        }

        func giveKeys() {
            guard takesKeys, window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let view = subviews.first else { return }
                window?.makeFirstResponder(view)
            }
        }
    }

    private func place(in container: Container) {
        // The window that loses it can update once more.
        guard visit.hasTerminal else { return }
        let view = visit.terminal.view
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        container.giveKeys()
    }
}
