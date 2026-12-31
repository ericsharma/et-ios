import ETCore
import Foundation

/// The app around the list of agents and their pages: the iPhone's
/// SessionController, the Mac's Fleet.
@MainActor protocol AgentDesk: AnyObject, Sendable {
    var feed: AgentFeed { get }
    /// Text that the machines watch for in their sessions (Board #353).
    var watches: TerminalWatches { get }
    var reader: Reader { get }
    /// The archive's sessions and transcripts.
    var logbook: Logbook { get }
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
    /// Opens one transcript of a session in the Logbook: a fork's original,
    /// or the fork of an original (plans/012).
    func openTranscript(_ key: LogbookKey, of name: String)

    // Home's Restore row: the hub's checkpoint (ClosedSessions)
    /// The hub's network name: the checkpoint's bare names are its.
    var hubName: String? { get }
    var closedSessions: ClosedSessionsState { get }
    var mmRestoring: Bool { get }
    func hideMissing()
    /// `mm checkpoint restore` on the hub, then the lists again.
    func restoreCheckpoint()
}

extension AgentDesk {
    // MARK: - Dictation names (Vocabulary)

    /// Git repos and their files on every machine that answers.
    func discoverVocabulary() async {
        let names = machines.filter { $0.error == nil && !$0.connecting }.map(\.name)
        guard !names.isEmpty else { return }
        Vocabulary.shared.setDiscoveryStatus("Searching \(names.joined(separator: ", "))…")
        let script = VocabDiscovery.searchScript
        var repos: [DiscoveredRepo] = []
        var searched: [String] = []
        for name in names {
            do {
                let output = try await run(script, on: name).output
                repos += VocabDiscovery.parse(output, localLabel: name)
                searched.append(name)
            } catch {
                log.add("Dictation name search on \(name) failed: \(error)")
            }
        }
        guard !searched.isEmpty else {
            Vocabulary.shared.setDiscoveryStatus("Search failed")
            return
        }
        Vocabulary.shared.setRepos(repos, hosts: searched)
        log.add("Dictation names: \(repos.count) repos on \(searched.joined(separator: ", "))")
    }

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
        let result = if let session = feed.live.session(machine: row.machine, name: row.name) {
            await answerLive(row, session, text)
        } else if row.managed {
            // No terminal to type it into (plans/012).
            AnswerResult.failed("\(row.displayTitle) has ended. Nothing was sent.")
        } else {
            await answer(machine: row.machine, name: row.name, askID: ask.id, text: text)
        }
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

    /// The answer to a live agent goes as a prompt through etd, never as
    /// keys (plans/011). One that may have arrived is not sent again by
    /// itself: the sheet keeps it, and says so.
    private func answerLive(_ row: AgentFeed.Row, _ session: Live.Session, _ text: String) async -> AnswerResult {
        guard session.can(.prompt) else { return .failed("This device can only watch \(row.displayTitle).") }
        let sent = await feed.live.send(.prompt(text), to: session, on: row.machine)
        // It went on working: the owner looks at its page first.
        if case .answered(let command) = sent, command.state == "refused", command.why == "busy" { return .movedOn }
        let status: LiveOutbox.Status = switch sent {
        case .answered(let command): LiveOutbox.status(command)
        case .failed(let failure): .rejected(failure.message)
        case .uncertain(let why): .uncertain(why)
        }
        switch status {
        case .rejected(let why): return .failed(why)
        case .uncertain(let why): return .failed("Nobody can say if it arrived (\(why)). Look at its page before you send it again.")
        default: return .sent
        }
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

    // MARK: - Managed sessions (plans/012)

    /// Ends a managed session from its menu or page, after the owner said so.
    func closeManaged(machine: String, name: String) {
        guard let session = feed.live.session(machine: machine, name: name) else { return flash("It has ended already.") }
        let live = feed.live
        Task {
            switch await live.close(session, on: machine) {
            case .answered(let command):
                switch LiveOutbox.status(command) {
                case .rejected(let why): flash(why)
                case .uncertain(let why): flash("Nobody can say if it closed: \(why)")
                default: flash("Closed. Its conversation stays in the Logbook.")
                }
            case .failed(let failure): flash(failure.message)
            case .uncertain(let why): flash("Nobody can say if it closed: \(why)")
            }
            rerank()
        }
    }

    /// Starts a managed Pi from the + sheet, then gives it the first message
    /// once. A message that may not have arrived stays under its page, never
    /// sent again by itself. Returns its name; nil: nothing started (why in
    /// `failure`).
    func startManaged(on machine: String, folder: String, prompt: String, trustProject: Bool) async -> Result<String, ManagedStartError> {
        switch await feed.live.start(on: machine, folder: folder, trustProject: trustProject) {
        case .refused(let why):
            return .failure(ManagedStartError(message: why))
        case .uncertain(let why):
            return .failure(ManagedStartError(message: "Nobody can say if it started (\(why)). Look at Home before you start another one."))
        case .started(let session):
            rerank()
            let text = ReplyDraft.outgoing(prompt)
            guard !text.isEmpty else { return .success(session.name) }
            let page = PageName(machine: machine, name: session.name)
            let sent = await feed.live.send(.prompt(text), to: session, on: machine)
            switch sent {
            case .answered(let command) where command.state != "refused" && command.state != "unknown":
                break
            default:
                // Under its page, to look at and send by hand.
                reader.write(prompt, to: page)
                flash("It started, but your message may not have arrived. It is under its page: look before you send it.")
            }
            return .success(session.name)
        }
    }

    /// Goes on with a managed conversation that ended, in a new Pi: only on
    /// the owner's tap. Nothing is sent to it.
    func resumeManaged(machine: String, sessionId: String) async -> String? {
        switch await feed.live.start(on: machine, folder: nil, resume: sessionId) {
        case .started(let session):
            rerank()
            flash("Resumed. Nothing was sent to it.")
            return session.name
        case .refused(let why):
            flash(why)
        case .uncertain(let why):
            flash("Nobody can say if it resumed (\(why)). Look at Home before you try again.")
        }
        return nil
    }

    // MARK: - Pages

    func page(_ key: LogbookKey) -> ReadPage {
        reader.page(key, agent: feed.transcriptAgent(key), archive: { [weak self] in self?.archiveHost() },
                    log: { [weak self] in self?.log.add($0) })
    }
}

/// Why a managed Pi did not start, for the + sheet.
struct ManagedStartError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// A page by its name only: the field of a session that has no page on
/// the screen yet.
struct PageName: PageSession {
    let machine: String
    let name: String
    var pageID: String { machine + "/" + name }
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

    /// A managed session (plans/012): there is no terminal under the page,
    /// also when the list does not have it any more (an old link).
    var isManaged: Bool {
        row?.managed ?? page.pageID.split(separator: "/", maxSplits: 1).last.map { Live.isManaged(String($0)) } ?? false
    }

    /// A terminal can be opened under the page.
    var hasTerminalBelow: Bool { !isManaged }

    // MARK: - Live (plans/011)

    /// The agent here reports live: what the owner writes goes to it as a
    /// command through etd, never as keys, whatever the terminal shows.
    var liveSession: Live.Session? { row.flatMap { desk.feed.live.session(machine: $0.machine, name: $0.name) } }

    /// What is known of it now: the feed's, else the list's word.
    var live: Live.Snapshot? {
        guard let row, let session = liveSession else { return nil }
        return desk.feed.live.snapshot(machine: row.machine, name: row.name) ?? Live.Snapshot(machine: row.machine, session: session)
    }

    /// Esc: stops a live agent through etd, else Esc to the terminal.
    func interrupt() {
        guard let live else { return isManaged ? () : stop() }
        guard live.stops else { return }
        stopLive()
    }

    /// Ends its run. What waited in its queue goes back into the editor of
    /// its terminal, which the notice says.
    func stopLive() {
        guard let row, let session = liveSession else { return }
        let note = live?.pending == true || desk.feed.live.outbox(machine: row.machine, name: row.name)?.queued ?? 0 > 0
        let queue = session.managed == nil
            ? "Stopping. What waited in its queue goes back into the editor of its terminal, unsent."
            : "Stopping. What waited in its queue is dropped, unsent."
        Task {
            switch await desk.feed.live.send(.stop, to: session, on: row.machine) {
            case .answered(let command):
                switch LiveOutbox.status(command) {
                case .rejected(let why): desk.flash(why)
                case .uncertain(let why): desk.flash("Nobody can say if it stopped: \(why)")
                default: desk.flash(note ? queue : "Stopping.")
                }
            case .failed(let failure): desk.flash(failure.message)
            case .uncertain(let why): desk.flash("Nobody can say if it stopped: \(why)")
            }
        }
    }

    /// Sends the field to a live agent: `order` makes the command of its
    /// words (Send, Steer or Queue next). The words stay in the field until
    /// etd has them. One that got no answer is uncertain, and only the
    /// owner sends it again: never to the terminal.
    func sendLive(_ order: @escaping (String) -> Live.Order, _ transcript: LogbookKey, again: Bool = false) {
        guard let row, let session = liveSession else { return }
        if desk.reader.field(of: page).moved {
            desk.reader.change(page) { $0.confirmMove() }
            return desk.flash("The session moved to another conversation or branch since you wrote this. Nothing was sent: check it, then send again.")
        }
        let message = again ? desk.reader.change(page, { $0.beginAgain() })?.text : desk.reader.change(page, { $0.begin(structured: true) })
        guard let message else { return }
        let reader = desk.reader, live = desk.feed.live, flash = desk.flash
        Task {
            let text = ReplyDraft.outgoing(message)
            let command = order(text)
            let sent = await live.send(command, to: session, on: row.machine)
            let status: LiveOutbox.Status = switch sent {
            case .answered(let command): LiveOutbox.status(command)
            case .failed(let failure): .rejected(failure.message)
            case .uncertain(let why): .uncertain(why)
            }
            let page = page
            switch status {
            case .rejected(let why):
                reader.change(page) { $0.end(.notSent) }
                flash(why)
            case .uncertain:
                reader.change(page) { $0.end(.unsure) }
            default:
                reader.change(page) { $0.end(.sent) }
                if case .prompt = command { reader.answered(transcript, text) }
            }
            if !showsPage, let unsent = reader.field(of: page).unsent {
                reader.lose(unsent, of: page, title: self.row?.displayTitle ?? page.pageID)
            }
        }
    }

    /// The command that Send or Return makes now: a prompt while it is idle;
    /// while it works a steer, as Pi's own Enter does, else a follow-up.
    /// nil: it takes none now (why in the flash).
    func liveOrder() -> ((String) -> Live.Order)? {
        guard let live else { return nil }
        switch live.offer {
        case .send: return { .prompt($0) }
        case .busy(let steer, _): return steer ? { .steer($0) } : { .followUp($0) }
        case .none(let why):
            desk.flash(why)
            return nil
        }
    }

    // MARK: - Writing

    /// Return: sends the message, or an empty line to the agent.
    func enter(_ transcript: LogbookKey) {
        if liveSession != nil || isManaged {
            // An empty line to a live agent is nothing: it could pick an item
            // of a menu in its terminal.
            if !draft.isEmpty { send(transcript) }
        } else if !draft.isEmpty {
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
        if liveSession != nil {
            if let order = liveOrder() { sendLive(order, transcript) }
            return
        }
        // No terminal to type it into: it waits in the field (plans/012).
        guard !isManaged else { return desk.flash("This managed Pi does not run now. Nothing was sent: resume it first.") }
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
        if desk.reader.field(of: page).unsent?.structured == true {
            // The owner's word: once more, as a new command. Never typed.
            guard liveSession != nil else { return desk.flash("The agent does not report live now. Copy the text instead.") }
            if let order = liveOrder() { sendLive(order, transcript, again: true) }
            return
        }
        guard !isManaged else { return desk.flash("This managed Pi does not run now. Nothing was sent: resume it first.") }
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
