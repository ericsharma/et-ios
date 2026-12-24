import ETCore
import Foundation

/// The app around the list of agents and their pages: the iPhone's
/// SessionController, the Mac's Fleet.
@MainActor protocol AgentDesk: AnyObject {
    var feed: AgentFeed { get }
    var reader: Reader { get }
    var log: DebugLog { get }

    /// The machine with the Board and the Logbook.
    func archiveHost() -> IrohHost?
    /// The machine itself; an error if it is not in the etd network, or not
    /// connected.
    func direct(_ machine: String) throws -> IrohHost
    /// Ranks the sessions again: the feed has news, or the owner answered.
    func rerank()
    /// The Logbook's and the Board's news, with a session on the screen.
    func newsInSession() async
    func flash(_ text: String)
    func show(machine: String, name: String)
}

extension AgentDesk {
    // MARK: - Questions (docs/PLAN-focus.md §3.2, §3.4)

    /// Types the owner's answer into the agent's session, on its own machine.
    func answer(machine: String, name: String, askID: String, text: String) async -> AnswerResult {
        do {
            // Once: after an error nobody knows if it was typed.
            let typed = try await direct(machine).answer(session: name, askID: askID, text: text)
            log.add("Answer to \(machine)/\(name): \(typed ? "sent" : "the agent has moved on")")
            return typed ? .sent : .movedOn
        } catch {
            log.add("Answer to \(machine)/\(name) failed: \(error)")
            return .failed(why(error))
        }
    }

    /// An answer from a card, a page or the reply sheet. An agent that has
    /// moved on opens, so the owner sees where it is; with `keep`, the answer
    /// goes under its page, to send or change (Board #174).
    func answer(_ row: AgentFeed.Row, _ ask: AgentFeed.Ask, with text: String, keep: Bool = false) async -> AnswerResult {
        let result = await answer(machine: row.machine, name: row.name, askID: ask.id, text: text)
        switch result {
        case .sent:
            feed.settled(ask.id)
            // On its page as sent, also when that is open beside the card.
            if let transcript = row.transcript { reader.answered(transcript, text) }
            rerank()
        case .movedOn:
            feed.settled(ask.id)
            show(machine: row.machine, name: row.name)
            if keep { reader.write(text, to: row) }
            flash("\(row.displayTitle) has moved on. Nothing was typed\(keep ? ": your answer is under its page." : ".")")
        case .failed(let why):
            flash(why)
        }
        return result
    }

    /// A message to an agent through the Board, which also wakes an idle one.
    func message(machine: String, name: String, _ text: String) async -> Bool {
        guard let host = archiveHost() else {
            flash("Not connected to the Board's machine yet")
            return false
        }
        do {
            let reply = try await host.board(.tell(to: machine + "/" + name, task: nil, text: text, wake: true))
            flash(reply.wake.flatMap { $0.isEmpty ? nil : $0 } ?? "Sent to \(name)")
            return true
        } catch {
            flash(why(error))
            return false
        }
    }

    private func why(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? Logbook.describe(error)
    }

    // MARK: - Pages

    func page(_ key: LogbookKey) -> ReadPage {
        reader.page(key, archive: { [weak self] in self?.archiveHost() }, log: { [weak self] in self?.log.add($0) })
    }
}

/// A session behind its page (docs/PLAN-focus.md §3.3): the iPhone's
/// SessionPage, the Mac's SessionVisit.
@MainActor protocol PageHost {
    associatedtype Desk: AgentDesk
    associatedtype Session: PageSession
    var desk: Desk { get }
    var page: Session { get }
    var connected: Bool { get }
    /// False: view only.
    var takesText: Bool { get }
    /// The terminal under the page is at a menu.
    var showsMenu: Bool { get }

    /// For this visit.
    func openTerminal()
    /// Types it into the terminal, with Return. False: not connected.
    func type(_ text: String) -> Bool
    /// Esc, to the agent.
    func stop()
    #if os(iOS)
    func swipe(next: Bool)
    #endif
}

extension PageHost {
    var row: AgentFeed.Row? { desk.feed.rows.first { $0.id == page.pageID } }

    /// The message being written.
    var draft: String { desk.reader.draft(of: page) }

    /// Return: sends the message, or an empty line to the agent.
    func enter(_ transcript: LogbookKey) {
        if !draft.isEmpty {
            send(transcript)
        } else if showsMenu {
            desk.flash("A menu is open in the terminal. Nothing was sent.")
        } else {
            _ = type("")
        }
    }

    /// Not while the terminal shows a menu: the text could pick an item.
    func send(_ transcript: LogbookKey) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard !showsMenu else { return desk.flash("A menu is open in the terminal. Nothing was sent.") }
        guard type(text) else { return desk.flash("Not connected. Your text is still here.") }
        desk.reader.sent(text, from: page, transcript: transcript)
    }
}
