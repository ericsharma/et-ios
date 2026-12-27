import ETCore
import Foundation

/// The app around the list of agents and their pages: the iPhone's
/// SessionController, the Mac's Fleet.
@MainActor protocol AgentDesk: AnyObject, Sendable {
    var feed: AgentFeed { get }
    var reader: Reader { get }
    /// Where + can start an agent.
    var projects: ProjectStore { get }
    var machines: [MmMachine] { get }
    var log: DebugLog { get }

    /// The machine with the Board and the Logbook.
    func archiveHost() -> IrohHost?
    /// Every machine with its own connection, by name.
    func directHosts() -> [String: IrohHost]
    /// The machine itself; an error if it is not in the etd network, or not
    /// connected.
    func direct(_ machine: String) throws -> IrohHost
    /// A script on a machine, also on one that the hub reaches by ssh.
    func run(_ script: String, on machine: String) async throws -> (output: String, exitCode: Int)
    /// Starts a session and lists its machine again. `command` empty: the
    /// login shell; `folder` nil: the home folder, else a full path; `name`
    /// nil: manymux names it. Returns its name.
    func start(on machine: String, folder: String?, command: [String], name: String?) async throws -> String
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

    // MARK: - Start (docs/PLAN-focus.md §3.5)

    /// The projects again, for +.
    func refreshProjects() async {
        guard !machines.isEmpty else { return }
        await projects.refresh(directHosts(), known: Set(machines.map(\.name)), uses: feed.folders)
    }

    /// The full path of a folder the owner typed: manymux takes no other.
    /// Nil: the home folder.
    func folder(_ typed: String, on machine: String) async throws -> String? {
        guard let script = Projects.folderScript(typed) else { return nil }
        let answer = try await run(script, on: machine)
        let path = answer.output.trimmingCharacters(in: .newlines)
        guard answer.exitCode == 0, path.hasPrefix("/") else {
            throw HostError.other("There is no folder \(typed) on \(Nicknames.shared.machine(machine)).")
        }
        return path
    }

    /// Why nothing started, for the + sheet with the words `prompt`. If the
    /// owner closed it meanwhile, a notice says it; the words are still there.
    func startFailed(_ error: any Error, _ prompt: Dictation) -> String? {
        if prompt.isOpen { return why(error) }
        flash("Couldn't start: \(why(error))")
        return nil
    }

    // MARK: - Pages

    func page(_ key: LogbookKey) -> ReadPage {
        reader.page(key, agent: feed.transcriptAgent(key), archive: { [weak self] in self?.archiveHost() },
                    log: { [weak self] in self?.log.add($0) })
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
    /// The page is on the screen, with its message field.
    var showsPage: Bool { get }

    /// For this visit.
    func openTerminal()
    /// Types it into the terminal, and returns when that has it, or why it
    /// has not. Without `pressEnter` nothing of it runs.
    func type(_ text: String, pressEnter: Bool) async -> SendResult
    func typeReturn()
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
            typeReturn()
        }
    }

    /// Not while the terminal shows a menu: the text could pick an item. The
    /// field keeps its text until the terminal has it (Board #343).
    func send(_ transcript: LogbookKey) {
        guard !ReplyDraft.outgoing(draft).isEmpty else { return }
        guard !showsMenu else { return desk.flash("A menu is open in the terminal. Nothing was sent.") }
        // Never to another conversation or branch than it was written for
        // without a look: the next Send sends it here.
        if desk.reader.field(of: page).moved {
            desk.reader.change(page) { $0.confirmMove() }
            return desk.flash("The session moved to another conversation or branch since you wrote this. Nothing was sent: check it, then send again.")
        }
        guard let message = desk.reader.change(page, { $0.begin() }) else { return }
        deliver(message, transcript, pressEnter: true)
    }

    /// The message that did not get there. If the agent can have it already,
    /// it goes to the terminal's prompt, and the owner looks there first.
    func sendAgain(_ transcript: LogbookKey) {
        guard !showsMenu else { return desk.flash("A menu is open in the terminal. Nothing was sent.") }
        if desk.reader.field(of: page).moved {
            desk.reader.change(page) { $0.confirmMove() }
            return desk.flash("The session moved to another conversation or branch since you wrote this. Nothing was sent: check it, then try again.")
        }
        guard let message = desk.reader.change(page, { $0.beginAgain() }) else { return }
        deliver(message.text, transcript, pressEnter: !message.unsure)
        if message.unsure { openTerminal() }
    }

    private func deliver(_ message: String, _ transcript: LogbookKey, pressEnter: Bool) {
        let reader = desk.reader
        Task {
            let text = ReplyDraft.outgoing(message)
            let result = await type(text, pressEnter: pressEnter)
            // Now, as the session can have another name since the tap.
            let page = page
            reader.change(page) { $0.end(result) }
            if result == .sent {
                if pressEnter { reader.answered(transcript, text) }
            } else if !showsPage, let unsent = reader.field(of: page).unsent {
                reader.lose(unsent, of: page, title: row?.displayTitle ?? page.pageID)
            }
        }
    }
}
