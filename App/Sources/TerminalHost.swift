@preconcurrency import SwiftTerm
import ETCore
import SwiftUI
import UIKit

enum Theme {
    // Catppuccin Mocha.
    static let background = UIColor(hex: 0x181825)
    static let foreground = UIColor(hex: 0xCDD6F4)
    static let accent = Color(UIColor(hex: 0x89B4FA))
    static let active = Color(UIColor(hex: 0xF38BA8))
    static let surface = Color(UIColor(hex: 0x1E1E2E))
    static let ansi: [UInt32] = [
        0x45475A, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xBAC2DE,
        0x585B70, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xA6ADC8,
    ]
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// SwiftTerm's view with two-finger gestures.
///
/// SwiftTerm uses one-finger drags for text selection and, when the program
/// in the pane turns on mouse reporting, for mouse drags. Two fingers:
/// - up/down scrolls (local scrollback, or wheel events in a full-screen
///   program such as vim) and closes the keyboard;
/// - left/right switches sessions;
/// - apart/together makes the text bigger or smaller (plans/008), once the
///   fingers spread more than they move, so a scroll never zooms.
final class ETTerminalView: TerminalView, UIGestureRecognizerDelegate {
    private var wheelPan: UIPanGestureRecognizer?
    private var pinch: UIPinchGestureRecognizer?
    private var wheelRemainder: CGFloat = 0
    private enum Axis { case horizontal, vertical, zoom }
    private var gestureAxis: Axis?
    private var lastTranslationY: CGFloat = 0
    /// The text size when the pinch began.
    private var pinchStart: CGFloat = 0
    /// Two-finger swipe left (true = next window) or right (false = previous).
    var onTwoFingerSwipe: ((Bool) -> Void)?
    /// A pinch asks for this text size (not rounded or clamped).
    var onPinch: ((CGFloat) -> Void)?
    /// iOS finished a keyboard dictation; the text is the final result it
    /// inserted (used to offer the Edit button).
    var onDictationResult: ((String) -> Void)?
    /// Any tap in the terminal (used to dismiss the Edit prompt).
    var onTap: (() -> Void)?

    override init(frame: CGRect, font: UIFont?) {
        _ = Self.installDictationHook
        super.init(frame: frame, font: font)
        // UIScrollView's own pan scrolls the scrollback, with momentum.
        panGestureRecognizer.minimumNumberOfTouches = 2
        panGestureRecognizer.maximumNumberOfTouches = 2
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(twoFingerPanned(_:)))
        wheel.minimumNumberOfTouches = 2
        wheel.maximumNumberOfTouches = 2
        wheel.delegate = self
        wheelPan = wheel
        addGestureRecognizer(wheel)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        self.pinch = pinch
        addGestureRecognizer(pinch)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @objc private func tapped() { onTap?() }

    // MARK: - Keyboard dictation result

    fileprivate func dictationInserted(_ text: String) {
        onDictationResult?(text)
    }

    /// SwiftTerm's UITextInput methods aren't `open`, so the one call that
    /// carries the final dictation text, insertDictationResult:, is wrapped at
    /// runtime on this subclass: it calls SwiftTerm's implementation, then
    /// reports the text. An update of SwiftTerm checks for a public hook to
    /// use instead (Vendor/SwiftTerm/PATCHES.md, Board #316).
    private static let installDictationHook: Void = {
        typealias Original = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        let sel = NSSelectorFromString("insertDictationResult:")
        guard let method = class_getInstanceMethod(TerminalView.self, sel) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (AnyObject, AnyObject?) -> Void = { obj, phrases in
            original(obj, sel, phrases)
            let text = (phrases as? [UIDictationPhrase])?.map(\.text).joined() ?? ""
            // UIKit calls this on the main thread.
            nonisolated(unsafe) let view = obj as? ETTerminalView
            MainActor.assumeIsolated { view?.dictationInserted(text) }
        }
        class_addMethod(ETTerminalView.self, sel, imp_implementationWithBlock(block), method_getTypeEncoding(method))
    }()

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The edit menu's Paste and ⌘V. SwiftTerm puts the clipboard between
    /// the paste markers as it is, so a marker in it would end the paste
    /// early (Board #170); such text is sent without its markers. Other text
    /// still goes through SwiftTerm, which also ends a selection drag.
    override func paste(_ sender: Any?) {
        guard getTerminal().bracketedPasteMode, let text = UIPasteboard.general.string,
              BracketedPaste.clean(text) != text else { return super.paste(sender) }
        send(BracketedPaste.wrap(text))
    }

    /// SwiftTerm adds its selection and mouse pans lazily; keep them to one finger.
    override func addGestureRecognizer(_ gesture: UIGestureRecognizer) {
        if let pan = gesture as? UIPanGestureRecognizer, pan !== wheelPan, pan !== panGestureRecognizer {
            pan.maximumNumberOfTouches = 1
        }
        super.addGestureRecognizer(gesture)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (g === wheelPan && other === panGestureRecognizer) || g is UITapGestureRecognizer
            // Both see the two fingers; the first to tell (`gestureAxis`) has them.
            || (g === pinch && (other === wheelPan || other === panGestureRecognizer))
    }

    /// The fingers spread or close by more than this (a ratio) before it zooms.
    private static let zoomStart: CGFloat = 0.12

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchStart = font.pointSize
            if !Self.isActive(wheelPan) { gestureAxis = nil }
        case .changed:
            if gestureAxis == nil, abs(gesture.scale - 1) > Self.zoomStart { startZoom() }
            if gestureAxis == .zoom { onPinch?(pinchStart * gesture.scale) }
        default:
            break
        }
    }

    private static func isActive(_ gesture: UIGestureRecognizer?) -> Bool {
        gesture?.state == .began || gesture?.state == .changed
    }

    /// A zoom: the scrollback stays where it is for the rest of the gesture.
    private func startZoom() {
        gestureAxis = .zoom
        panGestureRecognizer.isEnabled = false
        panGestureRecognizer.isEnabled = true
    }

    @objc private func twoFingerPanned(_ gesture: UIPanGestureRecognizer) {
        let t = gesture.translation(in: self)
        switch gesture.state {
        case .began:
            // The pinch that began first may have the fingers already.
            if !Self.isActive(pinch) { gestureAxis = nil }
            lastTranslationY = 0
            wheelRemainder = 0
        case .changed:
            if gestureAxis == nil, hypot(t.x, t.y) > 12 {
                if let pinch, abs(pinch.scale - 1) > Self.zoomStart * 2 / 3 {
                    // The fingers spread more than they moved.
                    startZoom()
                } else if abs(t.x) > abs(t.y) {
                    gestureAxis = .horizontal
                    // Cancel the scroll view's vertical scrolling for this swipe.
                    panGestureRecognizer.isEnabled = false
                    panGestureRecognizer.isEnabled = true
                } else {
                    gestureAxis = .vertical
                    if isFirstResponder { _ = resignFirstResponder() }
                }
            }
            if gestureAxis == .vertical {
                wheel(by: t.y - lastTranslationY, at: gesture.location(in: self))
                lastTranslationY = t.y
            }
        case .ended:
            if gestureAxis == .horizontal, abs(t.x) > 50 {
                onTwoFingerSwipe?(t.x < 0)
            }
        default:
            break
        }
    }

    /// In the alternate screen (no scrollback), vertical movement becomes
    /// mouse-wheel events. Elsewhere the scroll view itself scrolls.
    private func wheel(by dy: CGFloat, at location: CGPoint) {
        let terminal = getTerminal()
        guard terminal.isCurrentBufferAlternate else { return }
        let lineHeight = max(font.lineHeight, 1)
        wheelRemainder += dy
        let lines = Int(wheelRemainder / lineHeight)
        guard lines != 0 else { return }
        wheelRemainder -= CGFloat(lines) * lineHeight
        let col = max(0, min(terminal.cols - 1, Int(location.x / max(bounds.width / CGFloat(terminal.cols), 1))))
        let row = max(0, min(terminal.rows - 1, Int(location.y / lineHeight)))
        // Fingers down = content down = scroll up (wheel button 4).
        let button = lines > 0 ? 4 : 5
        for _ in 0..<abs(lines) {
            if terminal.mouseMode != .off {
                let flags = terminal.encodeButton(button: button, release: false, shift: false, meta: false, control: false)
                terminal.sendEvent(buttonFlags: flags, x: col, y: row)
            } else {
                // No mouse support: arrow keys, as most terminals do.
                send(Array((button == 4 ? "\u{1b}OA" : "\u{1b}OB").utf8))
            }
        }
    }
}

/// Owns one SwiftTerm `TerminalView` for the life of a window, so output is
/// never lost and pages switch instantly (SPEC §4).
@MainActor
final class TerminalHost: NSObject {
    let view: ETTerminalView
    var onInput: (([UInt8]) -> Void)?
    var onSizeChange: ((Int, Int) -> Void)?
    /// Show (text) or hide (nil) the "Edit" prompt after dictation.
    var onDictationPrompt: ((String?) -> Void)?
    /// Two-finger swipe: true = next window, false = previous.
    var onSwipe: ((Bool) -> Void)?
    /// A real BEL, as parsed by SwiftTerm (not the 0x07 that ends a title
    /// escape sequence).
    var onBell: (() -> Void)?
    /// The user tapped Edit: open the editor with this text.
    var onEditDictation: ((String) -> Void)?
    /// Any tap in the terminal.
    var onTap: (() -> Void)?
    /// A tapped link that opens (http or https; Board #452): the session
    /// decides where. Nil: in Safari.
    var onOpenLink: ((URL) -> Void)?
    private let log: DebugLog

    /// The dictated text the Edit prompt offers, while it's showing.
    private var promptText: String?

    // MARK: - Text size (Settings, pinch; plans/008)

    static let fontSizeKey = "terminalFontSize"
    static let fontSizes: ClosedRange<CGFloat> = 9...24
    static var defaultFontSize: CGFloat { UIDevice.current.userInterfaceIdiom == .pad ? 14 : 13 }

    /// Every terminal and select mode's text, in points. Set: all of them
    /// take it at once.
    static var fontSize: CGFloat {
        get { (UserDefaults.standard.object(forKey: fontSizeKey) as? Double).map { clamped(CGFloat($0)) } ?? defaultFontSize }
        set {
            let size = clamped(newValue.rounded())
            guard size != fontSize else { return }
            UserDefaults.standard.set(Double(size), forKey: fontSizeKey)
            NotificationCenter.default.post(name: fontSizeChanged, object: nil)
        }
    }

    static let fontSizeChanged = Notification.Name("ETTerminalFontSize")

    static func clamped(_ size: CGFloat) -> CGFloat { min(max(size, fontSizes.lowerBound), fontSizes.upperBound) }

    static func font(ofSize size: CGFloat = fontSize) -> UIFont { UIFont.monospacedSystemFont(ofSize: size, weight: .regular) }

    @objc private func fontSizeDidChange() {
        guard view.font.pointSize != Self.fontSize else { return }
        view.font = Self.font()
    }

    /// The window's size, for the first layout (before Auto Layout gives the
    /// view its own).
    private static var sceneBounds: CGRect {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.coordinateSpace.bounds ?? CGRect(x: 0, y: 0, width: 390, height: 844)
    }

    init(log: DebugLog) {
        self.log = log
        view = ETTerminalView(frame: Self.sceneBounds, font: Self.font())
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(fontSizeDidChange), name: Self.fontSizeChanged, object: nil)
        view.onPinch = { size in
            let before = Self.fontSize
            Self.fontSize = size
            if Self.fontSize != before { UISelectionFeedbackGenerator().selectionChanged() }
        }
        view.terminalDelegate = self
        view.nativeBackgroundColor = Theme.background
        view.nativeForegroundColor = Theme.foreground
        view.caretColor = UIColor(hex: 0xF5E0DC)
        view.installColors(Theme.ansi.map {
            SwiftTerm.Color(red8: UInt16(($0 >> 16) & 0xFF), green8: UInt16(($0 >> 8) & 0xFF), blue8: UInt16($0 & 0xFF))
        })
        view.keyboardAppearance = .dark
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        // E.T. draws its own key row (KeyRow) instead of SwiftTerm's.
        view.inputAccessoryView = nil
        view.onDictationResult = { [weak self] text in self?.dictationFinished(text) }
        view.onTap = { [weak self] in
            self?.dismissDictationPrompt()
            self?.onTap?()
        }
        view.onTwoFingerSwipe = { [weak self] next in self?.onSwipe?(next) }
    }

    // MARK: - Dictation choice

    /// Dictation went into the terminal untouched; offer to move it to the
    /// editor.
    private func dictationFinished(_ text: String) {
        offerEdit(text)
    }

    /// Shows the Edit button for text that was just typed into the terminal
    /// (keyboard dictation or E.T.'s own mic). Text that backspaces can't
    /// take back exactly (`DictationErase`) stays in the terminal without it.
    func offerEdit(_ text: String) {
        guard !text.isEmpty else { return }
        guard DictationErase.backspaces(for: text) != nil else {
            return log.add("No Edit after dictation: backspaces can't take back all of its \(text.count) characters")
        }
        promptText = text
        onDictationPrompt?(text)
    }

    /// Edit tapped: erase the live copy from the input line, then edit.
    /// Anything typed since dismissed the prompt, so the text is still the
    /// last thing before the cursor.
    func editDictation() {
        guard let text = promptText, let erase = DictationErase.backspaces(for: text) else { return }
        dismissDictationPrompt()
        onInput?(erase)
        onEditDictation?(text)
    }

    /// Ignored (typed, tapped, dictated again, switched window): the text
    /// simply stays in the terminal.
    func dismissDictationPrompt() {
        guard promptText != nil else { return }
        promptText = nil
        onDictationPrompt?(nil)
    }

    var terminal: Terminal { view.getTerminal() }

    var showsMenu: Bool { terminal.showsMenu }

    func feed(_ bytes: [UInt8]) {
        view.feed(byteArray: bytes[...])
    }

    /// Sets the terminal's size without the view's (a manymux session took
    /// another size). The next change of the view's size sets it back.
    func setSize(cols: Int, rows: Int) {
        let t = terminal
        guard cols > 1, rows > 1, cols != t.cols || rows != t.rows else { return }
        t.resize(cols: cols, rows: rows)
        view.setNeedsDisplay()
    }

    /// Clears the terminal and replays restored content.
    func reset(with bytes: [UInt8]) {
        view.getTerminal().resetToInitialState()
        view.feed(byteArray: bytes[...])
    }
}

extension TerminalHost: @preconcurrency TerminalViewDelegate {
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        dismissDictationPrompt()
        onInput?(Array(data))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        onSizeChange?(newCols, newRows)
    }

    func bell(source: TerminalView) { onBell?() }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    /// Only http and https, as on the Mac: a link in a terminal is any text
    /// the agent or a program printed.
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), LocalLink.opens(url) else { return }
        if let onOpenLink { onOpenLink(url) } else { UIApplication.shared.open(url) }
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        if let text = String(data: content, encoding: .utf8) { UIPasteboard.general.string = text }
    }
}

/// Puts a `TerminalHost`'s view into SwiftUI. The view is reused, so it is
/// moved into each new container rather than recreated.
struct TerminalPane: UIViewRepresentable {
    let host: TerminalHost

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = Theme.background
        attach(to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if host.view.superview !== container { attach(to: container) }
    }

    private func attach(to container: UIView) {
        host.view.removeFromSuperview()
        host.view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: container.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}
