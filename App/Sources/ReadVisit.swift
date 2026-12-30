import ETCore
import SwiftUI

extension WindowPage: PageSession {
    var pageID: String { mm.map { $0.machine + "/" + $0.name } ?? name }
}

extension SessionController: CopilotDesk {
    var copilotPages: [WindowPage] { windows }
    func copilotTitle(for page: WindowPage) -> String { page.displayName }
}

extension SessionController: AgentDesk {
    func show(machine: String, name: String) { openMm(machine: machine, name: name) }

    func openTranscript(_ key: LogbookKey, of name: String) {
        logbook.pendingTranscript = key
        requested = .logbook(machine: key.machine, session: name)
    }
}

// MARK: - What a visit shows (docs/PLAN-focus.md D3)

extension SessionController {
    func isReading(_ page: WindowPage) -> Bool {
        // A managed session has its page only (plans/012).
        if page.isManaged { return page.transcript != nil }
        return reader.isOn(page) && terminalVisit != page.id && page.transcript != nil
    }

    func setReading(_ on: Bool, _ page: WindowPage) {
        guard !page.isManaged else { return }
        reader.set(on, page)
        terminalVisit = nil
        if on { _ = page.terminal.view.resignFirstResponder() }
        log.add("\(page.name): \(on ? "read" : "terminal")")
    }

    /// The terminal has the session's own screen, not an older one.
    private func hasScreen(_ page: WindowPage) -> Bool {
        page.mm.map { $0.attachment != nil && !$0.awaitingOutput } ?? false
    }

    /// At a menu or a permission prompt, which only the terminal has.
    func waitsAtMenu(_ page: WindowPage) -> Bool {
        guard !page.isManaged else { return false }
        let row = row(for: page)
        // A question of its agent's side, which Pi shows in its terminal
        // too: the page has it (plans/011).
        if let row, feed.live.asksOwner(machine: row.machine, name: row.name) { return false }
        if hasScreen(page), page.terminal.showsMenu { return true }
        return row?.atPrompt == true
    }

    /// A new agent, or one after /clear: the page comes with its first
    /// prompt. Only an agent the Logbook records has one.
    func awaitsPage(_ page: WindowPage) -> Bool { page.transcript == nil && recordsTranscript(page, agent: agent(for: page)) }

    /// The feed's word on the page's transcript. When the first one comes
    /// during a visit, the page takes the terminal's place, but not over a
    /// menu, and not while the owner writes in the terminal.
    func take(_ transcript: LogbookKey?, for page: WindowPage) {
        guard page.transcript != transcript else { return }
        let here = page.id == currentWindowID
        // Cleared on the page: it waits there for the new conversation.
        if here, transcript == nil, isReading(page), reader.isCleared(page.transcript) { return }
        if here, page.transcript == nil, waitsAtMenu(page) || page.terminal.view.isFirstResponder || selectMode != nil {
            terminalVisit = page.id
        }
        withAnimation(here ? .snappy : nil) { page.transcript = transcript }
    }

    /// Changes when `followVisit` has to begin again.
    var visit: [AnyHashable] { [currentWindowID, openedAgain, state == .connected, currentWindow?.transcript == nil] }

    /// Runs while a session is on the screen.
    func followVisit() async {
        guard state == .connected, let page = currentWindow else { return }
        guard page.transcript != nil else {
            return await PageVisit.awaitPage(while: { awaitsPage(page) }, news: newsInSession)
        }
        // No terminal, so no menu in one.
        guard !page.isManaged else { return }
        if await PageVisit.meetsMenu(while: { isReading(page) }, hasScreen: { hasScreen(page) }, atMenu: { waitsAtMenu(page) }) {
            withAnimation(.snappy) { terminalVisit = page.id }
        }
    }
}

/// The iPhone's session behind its page.
struct SessionPage: PageHost {
    let desk: SessionController
    let page: WindowPage

    var connected: Bool { desk.state == .connected }
    var takesText: Bool { !page.readOnly }
    var showsMenu: Bool { page.terminal.showsMenu }
    var showsPage: Bool { desk.currentWindowID == page.id && desk.isReading(page) }

    func openTerminal() { if !page.isManaged { desk.terminalVisit = page.id } }
    func type(_ text: String, pressEnter: Bool) async -> SendResult {
        pressEnter ? await desk.sendComposed(text, to: page, pressEnter: true) : await desk.typeAgain(text, to: page)
    }
    func typeReturn() { if !page.isManaged { desk.send([0x0D], to: page) } }
    func stop() { if !page.isManaged { desk.send([0x1b], to: page) } }
    func swipe(next: Bool) { desk.switchWindow(next: next) }
}

/// Two fingers left or right: the next or the previous session, as over a
/// terminal.
struct TwoFingerSwipe: UIGestureRecognizerRepresentable {
    /// True: next.
    let action: (Bool) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// With the scroll view's, but not with a button's: a swipe that
        /// crosses "Yes" must not press it.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .ended else { return }
        let moved = pan.translation(in: pan.view)
        if abs(moved.x) > 50, abs(moved.x) > abs(moved.y) * 1.5 { action(moved.x < 0) }
    }
}
