# PLAN-ui-cleanup: one place for each thing

Dec 19, 2026 · design audit of E.T. for iPhone, iPad and Mac

## 1. What the audit found

E.T. grew one feature at a time (Machines, Network, Files, Browser, Board,
Logbook, Agents, Copilot, Read aloud). Each one added its own button, menu
item or toast. Nothing was taken away, so the chrome now competes with the
terminal.

### iPhone and iPad

| # | Finding | Where |
|---|---|---|
| F1 | The header row holds up to 12 things: sidebar toggle, status dot, `direct`/`relay` label, back, machine menu, agent mark, title, "Hi Isabel", Restoring, build label, speaker, + or Overview, ⋯ | `SessionView.header` |
| F2 | The ⋯ menu has 15 items in one flat list: features (Board, Logbook, Agents, Files, Browser), settings (Dictation words, Read aloud, Network, Debug log) and session actions mixed. Copilot, Overview and New are there and on screen too | `SessionView.header` |
| F3 | The iPad's sidebar ⋯ menu is a different, shorter list: no Network, Files, Browser, Board, Logbook or Agents | `sidebarToolbar` |
| F4 | With the iPad sidebar open, the detail column has a whole bar for one sidebar button | `SessionView.body` |
| F5 | Six overlays share the top edge (connection, bell, upload, notice, mm notice, summary progress), each styled its own way, and they can stack on top of each other | `terminalArea` |
| F6 | "Servers" (just leave the server) is styled as destructive (red) | ⋯ menu |
| F7 | The build label is in 4 places: header, ⋯ menu, server list, iPad sidebar | |
| F8 | Every machine without sessions takes a full section ("No sessions"); the tmux row sits under them as if it were a machine | `MachinesView` |
| F9 | Claude's status glyphs (✳ ◐ ⠂) start every session title: noise on every row and tab | titles everywhere |

### Mac

| # | Finding | Where |
|---|---|---|
| F10 | Every session is listed twice: in the sidebar and in the tab row above the terminal | `MainWindow.detail` |
| F11 | Board, Logbook and Agents are three unlabeled toolbar icons; Logbook and Agents are also sidebar rows; Board is not | toolbar, `Sidebar` |
| F12 | Agents replaces the terminal in the main window; Board and Logbook open their own windows | `LogbookPage.agents` |
| F13 | Files is always expanded in the sidebar, under the machines, with long names | `Sidebar.filesSection` |
| F14 | Same "No sessions" rows and status glyphs as F8 and F9 | |

## 2. Rules

1. **One place per thing.** A control is either on screen or in a menu, not both.
2. **Destinations vs actions.** Places you go (Board, Agents, Logbook, Files, Browser) are grouped; settings live in Settings; the session's own actions stay by the session.
3. **Dev info out of the chrome.** Build label and connection path go to the menu footer.
4. **One toast at a time**, one style, highest priority wins: connection > bell > summary > upload > notice.
5. **Same layout on iPad and Mac**: Home as the sidebar, no tabs (PLAN-focus D7, Dec 24, 2026). Before that, tabs with the sidebar hidden.
6. **One list of agents**: Home (PLAN-focus P1, Dec 22, 2026). Before that, the Board (U8); its list is gone on the Mac too since D7.

## 3. Changes

| Task | What | Status |
|---|---|---|
| U1 | iOS header: back, machine, agent mark, title, (Hi Isabel), speaker, ⋯. Status dot only while not connected. + only on the Machines screen (the tab row has its own +). No build or path label | DONE |
| U2 | One ⋯ menu for iPhone and iPad, in 4 groups: New · Board (with count), Agents, Logbook, Files, Browser, tmux · Settings, Reconnect · build and path | DONE |
| U3 | Settings sheet: Network, Dictation words, Read aloud, This device's key, Debug log, Servers. The server list shows the same links | DONE |
| U4 | One top toast, one style, by priority | DONE |
| U5 | iPad: the phone header in the detail column always (tabs only with the sidebar hidden); the sidebar keeps just + | DONE |
| U6 | Machines screen: machines with no sessions on one line; the tmux row moves to ⋯ | DONE |
| U7 | Titles without Claude's status glyph (`Manymux.cleanTitle`), iOS and Mac | DONE |
| M1 | Mac sidebar: Board, Agents and Logbook rows at the top, with their counts; no toolbar icons for them | DONE |
| M2 | Mac: tab row only with the sidebar hidden | DONE; gone since PLAN-focus D7 |
| M3 | Mac: Agents in its own window (⌘⇧A), like Board and Logbook | DONE |
| M4 | Mac: Files section collapsible, closed by default; no "No sessions" rows | DONE |
| U8 | Board takes in Agents (owner's yes): agent rows get model and context, agents with no Board hook are listed too, a Usage section has each login's 5h and weekly meters; Board → Usage has resets, machines, what works. The Agents screen, ⋯ → Agents, the Mac's Agents row and window (⌘⇧A) are gone; the Mac's Board row has the fullest 5h meter | DONE |
| U9 | tmux mode and SSH servers removed (owner: "only support the features actually used"): iroh pairings only; no tmux sessions, Overview, window templates, session picker, host-key prompt, Tailscale approval or device key. SessionController 2485 → ~1790 lines; ETSSH and Vendor/Citadel deleted; ETCore keeps WindowID, Shell, ServerConfig, Manymux, Transcript | DONE |
| U10 | Closed sessions: one row (count, names, Restore), the list behind a disclosure, swipe to hide; sessions ended here are not offered; `mm checkpoint show` parsed right when a command has a multi-line prompt (it had listed each prompt line as a session). Board: every row copies on long-press, every text selects, ``` blocks get a Copy button; etd tells agents to put commands for the owner in ```sh blocks | DONE |

## 4. Left as is, on purpose

- **The iOS key row** (✎ ⌶ ⋯ · mic · paste ✨ ⏎): it is the main input and each button is used.
- **The Mac input bar**: styled like the iOS key row at the owner's request (a508b35).
- **Logbook stays apart from the Board.** It is the history of each session (transcripts); the Board is what happens now.
