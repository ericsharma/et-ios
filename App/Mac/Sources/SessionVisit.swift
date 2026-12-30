import AppKit
import ETCore
import SwiftUI

extension SessionRef: PageSession {
    var pageID: String { id }
}

/// One visit of a session in a window: an agent's page over its terminal, or
/// the terminal (docs/PLAN-focus.md D3).
@MainActor @Observable
final class SessionVisit: PageHost {
    let desk: Fleet
    let terminal: SessionTerminal
    /// What the page shows; nil: a shell, or an agent that has written nothing.
    private(set) var transcript: LogbookKey?
    /// The terminal until the next visit: it waits at a menu there, or the
    /// owner was writing in it when the page came.
    private var terminalOnly = false
    private var isOver = false
    /// A view-only window (plans/007): it watches; nothing of it reaches the
    /// session, neither the terminal nor the page's answers.
    let viewOnly: Bool

    init(_ ref: SessionRef, desk: Fleet, viewOnly: Bool = false) {
        self.desk = desk
        self.viewOnly = viewOnly
        terminal = viewOnly ? desk.viewOnlyTerminal(for: ref) : desk.terminal(for: ref)
        transcript = row?.transcript
        terminalOnly = waitsAtMenu
        terminal.visit = self
    }

    /// The window goes on to another session. Not if a second one has the
    /// terminal now.
    func end() {
        isOver = true
        if hasTerminal { terminal.visit = nil }
        desk.left(page)
        if viewOnly { desk.closeViewOnly(page) }
    }

    /// False: another window shows this session, and has its terminal.
    var hasTerminal: Bool { terminal.visit === self }
    /// The other window has left it.
    var terminalIsFree: Bool { terminal.visit == nil }
    func takeTerminal() { if !isOver { terminal.visit = self } }

    var page: SessionRef { terminal.ref }
    var connected: Bool { desk.phase == .ready }
    var takesText: Bool {
        if viewOnly { return false }
        if case .ended = terminal.status { return false }
        return true
    }
    var showsMenu: Bool { terminal.showsMenu }
    var showsPage: Bool { !isOver && isReading }
    var isReading: Bool {
        // A managed session has its page only (plans/012).
        if isManaged { return transcript != nil }
        return transcript != nil && !terminalOnly && desk.reader.isOn(page)
    }

    // MARK: - What it shows

    /// The owner's choice, kept for this session.
    func toggle() {
        guard transcript != nil, !isManaged else { return }
        let reading = !isReading
        desk.reader.set(reading, page)
        terminalOnly = false
        if !reading { terminal.focus() }
        desk.log.add("\(page.id): \(reading ? "page" : "terminal")")
    }

    func openTerminal() {
        guard !isManaged else { return }
        terminalOnly = true
        terminal.focus()
    }

    /// At a menu or a permission prompt, which only the terminal has.
    private var waitsAtMenu: Bool {
        guard !isManaged else { return false }
        // A question of its agent's side, which Pi shows in its terminal
        // too: the page has it (plans/011).
        if let row, desk.feed.live.asksOwner(machine: row.machine, name: row.name) { return false }
        if terminal.hasScreen, terminal.showsMenu { return true }
        return row?.atPrompt == true
    }

    /// The feed's word on the transcript. When the first one comes during the
    /// visit, the page takes the terminal's place, but not over a menu, and
    /// not while the owner writes in the terminal.
    func take(_ key: LogbookKey?) {
        guard key != transcript else { return }
        // Cleared on the page: it waits there for the new conversation.
        if key == nil, isReading, desk.reader.isCleared(transcript) { return }
        // Its machine does not answer now: the page stays, under the error.
        if key == nil, let machine = desk.machines.first(where: { $0.name == page.machine }), machine.connecting || machine.error != nil { return }
        if transcript == nil, waitsAtMenu || terminal.isWriting { terminalOnly = true }
        withAnimation(.snappy) { transcript = key }
    }

    /// Runs while the session is on the screen.
    func follow() async {
        guard connected, !isManaged,
              await PageVisit.meetsMenu(while: { isReading }, hasScreen: { terminal.hasScreen }, atMenu: { waitsAtMenu })
        else { return }
        withAnimation(.snappy) { openTerminal() }
    }

    // MARK: - What the owner writes

    func type(_ text: String, pressEnter: Bool) async -> SendResult {
        isManaged || viewOnly ? .notSent : await terminal.type(text, pressEnter: pressEnter)
    }
    func typeReturn() { if !isManaged, !viewOnly, terminal.status == .live { terminal.send([0x0D]) } }
    func stop() { if !isManaged, !viewOnly { terminal.send([0x1B]) } }

    /// It detaches while the Mac is idle (`holdOnlyWhileUsed`); the first key
    /// brings it back, so the message can go.
    func wake() {
        if terminal.status == .detached, connected { desk.reattach(terminal) }
    }

    /// Dictated or pasted words: under the page, or at the terminal's prompt.
    func write(_ text: String) {
        guard !text.isEmpty else { return }
        guard !viewOnly else { return terminal.refuse() }
        if isReading || isManaged { desk.reader.write(text, to: page) } else { terminal.send(Array(text.utf8)) }
    }

    func pressReturn() {
        guard !viewOnly else { return terminal.refuse() }
        if isReading, let transcript { enter(transcript) } else if !isManaged { terminal.send([0x0D]) }
    }

    /// The Paste button: words, or a picture.
    func paste() {
        guard !viewOnly else { return terminal.refuse() }
        guard isReading else { return isManaged ? () : terminal.view.paste(terminal.view) }
        if let text = NSPasteboard.general.string(forType: .string) { write(text) } else { pastePicture() }
    }

    /// ⌘V on the page. Its field takes words itself, and no picture.
    func pasteKey() {
        guard !viewOnly else { return terminal.refuse() }
        if NSPasteboard.general.string(forType: .string) == nil {
            pastePicture()
        } else if !NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) {
            paste()
        }
    }

    private func pastePicture() {
        guard !isManaged else { return desk.flash("A managed Pi takes no pictures from here.") }
        guard let png = ETTerminalView.png(from: .general) else { return }
        terminal.pasteImage(png) { [self] in sent("Picture") }
    }

    func send(_ files: [URL]) {
        guard !viewOnly else { return terminal.refuse() }
        guard !isManaged else { return desk.flash("A managed Pi has no prompt to type the paths at. Nothing was sent.") }
        terminal.sendFiles(files) { [self] in sent(files.count == 1 ? files[0].lastPathComponent : "\(files.count) items") }
    }

    /// It is at the terminal's prompt, which a page does not show.
    private func sent(_ what: String) {
        if isReading { desk.flash("\(what) sent. It goes with your next message") }
    }

    /// The keys go back to the terminal after a click on a button. A page's
    /// field keeps them.
    func focus() {
        if !isReading, !isManaged { terminal.focus() }
    }
}
