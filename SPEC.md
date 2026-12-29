# E.T. — a tmux client for iPhone and iPad

"ET phone home": one tap opens your tmux session on a server you own. Each tmux window is a full-screen terminal; switch with a two-finger swipe. Push notifications tell you when a long command finishes or Claude Code needs you.

User guide: [docs/GUIDE.md](docs/GUIDE.md) · Bundle ID `xyz.ericsharma.et` · repo `github.com/ericsharma/et-ios` (private) · status: spec v3 (describes the app as built), 2026-10-15.

## 1. Scope

**Replaces:** `ssh server` → `tmux attach` → `prefix n` / `prefix p`, on a phone or iPad.

**Works for any tmux user.** Nothing assumes a host name, session name, window naming scheme, or install path. Eric's setup (§1.1) is the first real user, not the design.

**Not built (by choice, for now):** general SSH client (SFTP browser, port forwards), Mosh, split-pane layouts (each window shows its active pane), font-size control, Face ID lock, app-switcher blur, Android, macOS.

### 1.1 Eric's setup

- Server `trigkey` (NixOS, tmux 3.6a). E.T. connects over **Tailscale only** (`100.73.1.39`), at home or away. Tailscale SSH runs in *check* mode: the first login in a while asks to approve in a browser.
- One session, `0`. Windows: `trigkey`, `trigkey-claude`, `gmktec`, `gmktec-claude`, `mac-mini`, `mac-mini-claude`. Windows for other machines run `ssh <machine>` from trigkey (the Mac mini is `ericsharma@192.168.0.5`, which trusts trigkey's key via nix-darwin).
- tmux-resurrect / tmux-continuum keep windows across reboots; home-manager's `secureSocket` puts the tmux socket under `/run/user/1000`.
- The trigkey side of notifications lives in nixos-config: `home/trigkey/et-notify.nix`, `hosts/nixos/optional/et-push.nix`, `secrets/et.yaml`, and the long-command bell in `home/common/shell.nix`.

## 2. How it works: tmux control mode

E.T. does not draw tmux's own screen. It runs `tmux -C` (control mode), like iTerm2's tmux integration: each pane's output arrives as its own stream (`%output %<pane> …`), window changes arrive as notifications (`%window-add`, …), and commands get replies in `%begin` … `%end` / `%error` blocks. Each tmux window becomes its own terminal emulator (SwiftTerm), and the window list becomes native UI.

### 2.1 Connecting

Each server has one of two transports. `SessionController` talks to both through `HostConnection` (`ETSSH/HostConnection.swift`): `findTmux`, `listSessions`, `openControlChannel`, `run`, `upload`, `close`.

**etd over iroh** (`irohEndpointId` set; `App/Sources/Iroh.swift`, library `Vendor/etd` → `EtLink`, protocol in docs/PLAN-iroh.md §5):

1. **Pair** once: `etd pair` on the machine shows a QR code for `et://pair?t=<ticket>` (one use, 10 minutes). With no servers saved, E.T. opens on a QR scanner (`QRScanner.swift`); with servers, + → **Scan QR code**. The iPhone Camera app also works (URL scheme `et`), and so does **Paste pairing link**. E.T. shows the host name and the first 8 characters of the machine's `EndpointId`, then sends `Pair` with the device name, saves a server named after the host, and connects.
2. **Connect** with the app's one iroh endpoint (`Link.start` at launch, shared by all servers; it can take seconds, so the banner says "Starting network…"; a failed start is not kept, so the next connect starts it again: ETCore `SharedStart`). The pinned `EndpointId` is the machine's identity; iroh's TLS checks both keys. etd closes connections from devices that aren't paired or were revoked: "This iPhone is not paired with <host>, or it was removed. Run `etd pair` on <host>."
3. **tmux** comes from `Hello`: etd found it with its login environment. No tmux → "tmux not found" with etd's message.
4. Sessions, attach and commands as in steps 3–5 below, but etd runs them: `Control` streams `tmux -C` bytes (stderr to the debug log), `Exec` returns output and the exit code directly (no `__ET_EXIT__`), `Upload` writes under `$HOME`.
5. The header shows **direct** or **relay** (iroh's selected path). A closed connection uses the same reconnect backoff as SSH (§5.5).

**SSH**:

1. **SSH** with the app's key (§8). A new host key is fetched in a separate short connection and shown for trust *before* the timed login (Citadel allows 10 s for login). Login banners are surfaced: Tailscale SSH's approval link becomes an **Approve in browser** screen, and the login timeout grows to 5 minutes once a banner arrives.
2. **Find tmux and its socket** in one `/bin/sh` exec: `command -v tmux` (plain and login shell), then common paths (`/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `/run/current-system/sw/bin`, `/etc/profiles/per-user/$USER/bin`, `~/.nix-profile/bin`, `/snap/bin`). Then find the directory with a live server among `$TMUX_TMPDIR`, the login shell's `$TMUX_TMPDIR`, `$XDG_RUNTIME_DIR`, `/run/user/<uid>`, `/tmp`. Non-login commands (Tailscale SSH) lack the login environment, so this matters. Every tmux command then runs as `env TMUX_TMPDIR=<dir> <tmux>`.
3. **Pick a session** (`list-sessions`): the current one on reconnect, the only one, or the last used; otherwise a picker. **Never create a session silently.** An empty list usually means a wrong socket; the picker offers "New session".
4. **Attach** on an exec channel **without a PTY**: `exec env TERM=et-ios <tmux> -C attach-session -t =<session>` (verified on 3.5a and 3.6a). `TERM=et-ios` marks E.T.'s control clients (`#{client_termname}`).
5. Remote commands run wrapped as `/bin/sh -c '( cmd ) 2>&1; echo __ET_EXIT__$?'`, so output and exit code come back whatever the login shell.

### 2.2 Protocol notes

- In `%output`, bytes < 0x20 and `\` arrive as octal `\ooo`; everything else is raw, so a UTF-8 character can be split across lines. Output is bytes, never strings.
- Reply bodies are raw. A block ends only at the `%end`/`%error` matching its `%begin` (body lines may start with `%`).
- Reply flag `1` = sent by this client, `0` = tmux's own (the initial attach). Only flag-1 replies are matched, in order, against sent commands.
- `-F` output turns tabs into `_`: fields are space-separated with the window name last.
- `new-window -n` / `rename-window` expand `#{…}`: `#` is doubled in user-typed names.
- Control-mode commands don't update `#{client_activity}`, so tmux can't tell a live control client from a stale one (see §5.2).

### 2.3 Commands

| Purpose | Command |
|---|---|
| Window list | `list-windows -F '#{window_id} #{window_index} #{window_active} #{pane_id} #{window_panes} #{window_width} #{window_height} #{s/ /_/:pane_current_command} #{window_name}'` |
| Typing | `send-keys -t %<pane> -H <hex>`, posted without waiting, ≤ 256 bytes per command |
| History | `capture-pane -p -e -J -t %<pane> -S -2000` |
| Pane state | `display-message -p -t %<pane>` with cursor, `alternate_on`, size, and mode flags (`cursor_flag`, `keypad_cursor_flag`, `keypad_flag`, mouse flags) |
| Client size | `refresh-client -C <cols>x<rows>` (debounced 150 ms) |
| Claim / release a window's size | `resize-window -t @w -x C -y R` / `set-option -uw -t @w window-size` (§2.5) |
| New window | `new-window -d -n <name> -P -F '#{window_id} #{pane_id}'`, then template lines via `send-keys` |
| Rename / close | `rename-window`, `kill-window` (after confirm) |
| Heartbeat | `run-shell -b 'touch ~/.local/state/et-notify/foreground'` every 20 s; `rm -f` on disconnect (§5.2) |
| Stale clients | `list-clients -F '#{client_name} #{client_termname}'`, `detach-client -t` other `et-ios` clients on attach |

### 2.4 Restoring and repainting a window

Restore = reset the emulator, feed `capture-pane` (history + screen, colors; for the alternate screen: saved normal screen, then `?1049h`, then the visible capture), move the cursor, replay the program's modes (application cursor/keypad, mouse modes, hidden cursor, bracketed paste), then apply `%output` that arrived meanwhile. The visible window goes first.

tmux never sends a resized pane's screen to a control client, and programs redraw relative to what they think is on screen. So after a resize settles (0.4 s), the visible window is **repainted** the same way; other windows are repainted when shown.

### 2.5 Window size

`window-size latest` follows the client that last *typed* in a window, and control-mode input doesn't count, so windows last used on the laptop would stay laptop-wide. E.T. **claims** the window it shows (`resize-window`) and **releases** it on switch, disconnect, or, if it died, on the next attach (claimed IDs are remembered per server). A window open on two devices fits the one showing it. The global option is never changed.

## 3. Stack

| Part | Choice |
|---|---|
| Language / UI | Swift 6 (strict concurrency), SwiftUI, UIKit where needed |
| Minimum OS | iOS / iPadOS 18 (built with Xcode 26.6, iOS 26 SDK) |
| Terminal | SwiftTerm 1.20.0 |
| SSH | Citadel 0.12.1, **vendored** with two patches (`Vendor/Citadel/PATCHES.md`): configurable login timeout and auth-banner callback |
| Keys | Secure Enclave P-256 (CryptoKit); software key in the Simulator |
| Speech | `SFSpeechRecognizer`, on-device only |
| Push | APNs, sent by `et-notify` on the server (§5.2) |

Note: swift-nio-ssh requires a MAC match even for AES-GCM and only offers `hmac-sha2-256`, which NixOS's default OpenSSH (etm-only MACs) refuses. That's why trigkey is reached through Tailscale SSH rather than LAN OpenSSH. Fix if ever needed: vendor swift-nio-ssh and add the etm names to its placeholder MAC list.

## 4. Code layout

```
ETCore/                    Swift package, no UI
  ETCore/  ControlParser (pure), TmuxCommand (pure), TmuxClient (actor), ControlChannel
  ETSSH/   SSHConnection (connect, host-key TOFU + pinning, banners, run, upload, findTmux,
           sessions), SSHControlChannel, SSHIdentity / KeyStore, ServerConfig
  Tests/   parser fixtures + client integration against a throwaway local tmux
App/                       xcodegen project (project.yml)
  AppModel        servers, templates, key, network monitor, notification routing
  HomeView        Home: the ranked list, its cards, the switcher over a session (§5.0)
  AgentFeed       joins the manymux lists, the Logbook and the Board, ranked (ETCore `AgentRank`)
  WidgetRefresh   the widget's news with the app closed (§5.0; ETCore `HomeSnapshot`, `BoardWidget/`)
  ReadView, ReadPage  an agent's conversation as a page (§5.0; ETCore `Markdown`, `PromptText`, `AgentScreen`, `ReadChoices`)
  MachinesView    Home by machine, the row's long-press actions, new-session sheet (§5.0)
  NetworkView     etd network members and invites (§5.0)
  SessionController  one connection: attach, windows, restore/repaint, claims, heartbeat,
                     input, uploads, reconnect
  TerminalHost    one SwiftTerm view per window; two-finger gestures; dictation result hook
  Views, KeyRow, Overview, SelectMode, Templates, VoiceInput, Vocabulary, VocabMatcher, VolumeButtons, Push
Vendor/Citadel             patched SSH library
scripts/                   asc-token, asc.env, setup-signing, unlock-signing, testflight, make-icon.swift
```

All tmux traffic goes through `TmuxClient`. Every window keeps a live `TerminalView`, even when hidden.

## 5. Features

### 5.0 Home and machines (manymux, iroh servers)

An etd server opens on **Home** (docs/PLAN-focus.md): the [manymux](https://github.com/rayfish/manymux) sessions of the hub (the paired etd machine, trigkey), of every other machine in its etd network, and of the machines the hub still reaches by ssh, ranked by who needs the owner. The button in the header shows them by machine (remembered). Plan and protocol: docs/PLAN-manymux.md, docs/PLAN-network.md §4.7.
- **Machines and routes (N5):** after connecting, E.T. reads the hub's `network()` (signature checked in EtLink) and connects to every other machine member directly (`Link.connect(endpointId:relayUrl: nil)`, one `RemoteHost` each, retried every 15 s while unreachable). A network machine answers for itself: `mmList`/`mmSpawn`/`mmKill`/`mmRename`/`mmPeek`/`mmAttach` with `machine: nil`, `exec`, and its own `mmEvents` (only its own events are taken; the hub's feed keeps the hub's and the ssh machines'). Machines in the hub's `machines()` that are not in the network by name keep the hub path (`mmList(machine: name)`, `execOn`). Order (ring and screen): hub, network machines by name, ssh-only machines. A machine that does not answer shows "Not reachable: <error>" and blocks no other. The network is read again every 30 s.
- **Network screen** (⋯ → Network, iroh servers): machines and phones/tablets from `network()`. "Add a phone or tablet": `invite(machine: false)` from the hub, shown as a QR code (CoreImage) and a share button. "Add a machine": `invite(machine: true)`, shown as `etd join '<link>'` with Copy. No revoke (only machines may): "To remove a device, run `etd revoke <name>` on a machine." Code: `NetworkView.swift`. Code: `MachinesView.swift`, the manymux extension at the end of `SessionController.swift`, wrappers in `Iroh.swift`.

- **Groups** (`AgentRank`): asks you (its last reply ends with a question, or it is at a permission prompt; Board changes to confirm and work to review are cards there too), working, finished (not on this device's screen since its last words; it becomes "seen" when it leaves the screen, so its row stays where the finger was), seen, quiet (shells, and agents with no words for 24 h; one closed row). The newest first in each; working ones by when they began, so a row does not jump. A shell with a bell is "finished".
- **Where it comes from** (`AgentFeed`): the archive's `LogSessions` and `LogOverview` (state, last words, project), the Board's overview (task, `needs-you`), and the manymux lists. Asked every 5 s, only while a list is on the screen; not re-ordered while a finger scrolls. No archive: the manymux idle time alone.
- **Questions** (docs/PLAN-focus.md §3.4): the overview's `ask`, `ask_id` and `ask_yes` (etd 0.0.37). The card shows the question with **Yes** (only when yes answers it), **Reply** and the mic (a sheet); a permission prompt has only **Open**. The answer goes to the agent's own machine (`IrohHost.answer`), which types it as one line only while the agent still waits at that message; if not, nothing is typed, E.T. says so and opens the session. One try: after an error nobody knows if it was typed. Swipe the card for **Not now**. A question leaves the top after 24 h.
- **"Next" bar:** while a session is open and another agent waits, a bar under the header names it and its question (not when the iPad's sidebar shows that question); it stays until that is answered (asked again every 10 s while it shows). A bell from an agent that does not ask gives the 4 s banner.
- **Read view** (docs/PLAN-focus.md §3.3): a header button (⌘R) shows the session's live transcript as a page over its terminal, which stays attached at its size; only for a session with a transcript that is recorded. The archive knows a session by its name: the newest transcript under it counts, if that is live and not older than the session (`SessionTranscript`; an agent that ended while its etd was down stays "idle" there). `LogbookTranscript` follows it from the archive (the last 512 KB first; it goes on from the last line after a lost connection). `Transcript.Turn.parts` keeps text and tool calls in order; `Markdown.blocks` makes headings, lists, tables, code and quotes; tool calls are one folded line; a program's message is a small note; a message typed while the agent works (`queued_command`) is a prompt. It opens at the start of the last finished answer, else at the end, and follows what comes until the reader scrolls away from the end; a finished answer moves to its start once; opened again, it goes to what came in between. The mic, the editor and paste write into its message field; ⏎ sends that, or Enter if it is empty; the other keys go to the terminal. A two-finger swipe that crosses one of its buttons ("Yes") does not press it. `AgentScreen.showsMenu` reads the terminal: at a menu nothing is sent and the page offers the terminal.
- **What a visit shows** (docs/PLAN-focus.md D3; `followVisit` in `ReadPage.swift`): an agent opens as a page, until the owner chooses the terminal for that session (`ReadChoices`; a choice ends with its session). The terminal when the agent waits at a menu or a permission prompt: the feed says so, or the terminal's screen in the first 3 s. With no transcript (a new agent before its first prompt, or after `/clear` in the terminal) the terminal shows and E.T. asks for the news every 3 s; the page takes its place when it is there, but not at a menu and not with the terminal's keyboard up. `/clear` on the page: "New conversation", until the next message has its transcript.
- **Row:** title (nickname, Board task, terminal title, Logbook headline, or name), the agent's last words, "project on machine", time since. Lists refresh every 30 s, on pull down, and 1 s after any manymux event (`started`, `exited`, titles).
- **Tap:** a session page. **Two-finger left/right** (and ⌘[ ⌘]) moves through **one ring: the opened session, then all others in the ranked order**, without the quiet ones. The order stays while a session is open (ranked again when the app comes back from the background, or opens from a push); one that rings its bell goes directly after the visible one, so one swipe left opens it and one swipe right goes back. ⌘1–9 are the places in Home's list, as it is at that moment (`openListed`). There are no tabs (docs/PLAN-focus.md D6). Header: ‹ back to Home, the title with "project on machine" under it (tap: the ranked list in a sheet; long press: the menu of its row), page or terminal, speaker, ⋯.
- **Attached:** the visible session and the one before it (at most two; `mmAttach`, the view's cols × rows, history 1000), so a swipe back is instant; the older one detaches. Other sessions keep their size for other devices. A session not attached yet shows its `mmPeek` screen at once (cached, then fresh; the neighbours' peeks are fetched after each switch), replaced by the attach's output. Back to Home detaches all. A view size change asks `resize`; the session's answer (`size`, the smallest of its clients) sets the terminal's size. `resync` resets, then repaints. `exit` shows "<name> ended (code)" and goes back to Home.
- **Typing, key row, mic, editor, paste** write to the attachment, in order. **Image** (🖼, Open in E.T.): manymux's `PASTE` frame; the session's machine saves the file and types its path. Other files: not on manymux pages.
- **Restore sessions:** after each list refresh on Home, E.T. runs `mm checkpoint show` on the hub (the checkpoint trigkey saves every 15 minutes, nixos-config `home/trigkey/manymux-checkpoint.nix`). Saved targets (a bare name = the hub, `machine/name` elsewhere) that are not running show one row: "N sessions not running (saved Xm ago)", the targets, and **Restore**, which runs `mm checkpoint restore` (running sessions are left alone), shows its output ("put back N sessions…"), and lists again.
- **Long-press a row, or a session's title:** Message… (an agent that the Board knows: the Board gives it the text and wakes it if it is idle), Rename, Open view-only (`readOnly`: no typing, no resize; the key row becomes "View only · Open to type"), Copy name (`machine/session`), Move to… (`etd move`: a Claude session goes on on another machine), End (confirm first). The Board has no list of agents: Home is that list, also on the Mac (docs/PLAN-focus.md D7).
- **Widget** (docs/PLAN-focus.md P5; `BoardWidget/HomeWidget.swift`): small, medium, large, and circular, rectangular and inline on the Lock Screen. It shows the top of Home (`HomeSnapshot`: everything that waits, then eight others, and the counts), how old that is, and the number of Board tasks for you. A tap on a row opens the session (`et://session?machine=…&session=…`), the change to confirm (`et://board/confirm/N`) or the work to review (`et://board/task/N`); the task count opens the Board (`et://board`); a tap on a small one opens the only thing that waits, else Home (`et://home`). It never connects: the app writes the snapshot to the shared Keychain group and reloads it if something changed or after 5 minutes. While the app is on the screen, each ranking does this, and leaving the app does it for the time alone (such a reload does not count for iOS's daily limit). With the app closed, `WidgetRefresh` does it: when the owner leaves the app, for each push (`content-available`), after an answer from the Lock Screen, and in a `BGAppRefreshTask` (20 min at the earliest). It has its own connection to the hub (all lists come from the hub's node; a machine that does not answer in 5 s is left out) and to the archive, and closes it. It never says "E.T. is open". For a push with `ask` it asks again up to three times, 2 s apart, until the Logbook has that question.
- **+** (Home's header, also in the iPad's sidebar, ⋯, ⌘T; on the Mac the toolbar and ⌘T; docs/PLAN-focus.md §3.5; `StartSheet`, one for all apps): what the agent must do (typed or dictated), the project, the agent, the machine. Spawns at the view's size (the Mac: 120×40, then its window's) in the project's folder (`cwd` in `mmSpawn`) and opens it. The words go in the agent's command (`AgentLaunch`: a word for Claude, Codex and Grok, after `-i` for Gemini and Antigravity); they stay when the sheet closes (on the Mac in each window), until an agent starts with them. **Skip permissions** (`SkipPermissionsToggle`, both forms; only an agent that has the option: Antigravity's `--dangerously-skip-permissions`): it runs every tool without asking; on at first; the device keeps the agents where it is off (`start.askPermissions`). **Projects** (`ProjectStore`; `Projects` in ETCore): the git repositories in the home folder of every machine that answers, the one used last first. A script reads the time of the last git work from the reflogs (no git runs; the moves of `etd repos` do not count; a worktree is not a project), and an agent that ran there counts too. A start goes to the machine of the project's last start from this device, else to where it was used last. "Another machine, folder or command…" (`SpawnSheet`; ⇧⌘T on the Mac): machine, then Shell / an installed agent / a command (split like a shell, with quotes), optional folder and name.
- **Where a file goes** (share sheet, Open in E.T., Files → Type…, the Logbook's Send to session…): the ranked agents first (`AgentFeed.picks`), then every session by machine. The share extension reads the order from the App Group (`share/agents.json`, written when it changes); an agent that ended since is not sent to.
- **Bells:** an attached session's bell rings in its output; `mmEvents` bells elsewhere show the in-app banner and refresh the list.
- **Push:** etd runs `et-notify --manymux` for a bell nobody saw; the payload carries `"manymux": {"machine", "session"}` (the network's machine name, e.g. `mac-mini`; the hub's own sessions carry the hub's name; a node's host name maps too) and a tap opens that session, from tmux mode or a cold launch too. Only a tap opens it: a push that starts the app in the background (each has `content-available`) opens nothing. An agent's question is the push's text (at most 160 characters), with `"ask"` (its id) and category `ask-yes` (Yes, Reply) or `ask` (Reply); both need Face ID, connect in the background, and answer as the card does. Several answers at once share the connection, and only the last to end closes it (`PushAnswers`). An answer that was not typed comes back as a notification whose tap opens the session. A Board push (`"kind": "board"`) opens its Confirm (`"confirm"`), else its task's page (`"task"`), else the Board; so does the notice of a failed Accept, Revise, Confirm or Deny.
- **Links between places** (plans/003, `ETCore/AppRoute.swift`): pushes, the widget, Live Activities and the screens name places as `AppRoute`s, and `et://` links in both directions: `home`, `board`, `board/task/N`, `board/confirm/N`, `session?machine=…&session=…`, `logbook?machine=…&session=…` (the session's newest transcript), and `pair?t=…`. Any other `et://` link goes to pairing, which says it is not valid. A Confirm a link names is marked at the top of the Board, or the Board says it no longer waits. On the Board, `#N` in a message, Next and Running on Autopilot open the task; on a task page the agent's name opens its session or its Logbook transcript. A session's menu has Open in Logbook, and a Logbook transcript has Show Terminal. The iPhone's Logbook screen and Home share one `Logbook`. The Mac opens the same links (`application(_:open:)`) and notifications: a session in a main window, the Board or the Logbook in its own window. The app connects when it comes on the screen, not at a start in the background (iOS starts it for a push or a refresh too). While connected and on the screen E.T. sends `foreground(seconds: 60)` every 20 s to every connected machine (no pushes from it while E.T. is open) and `foreground(seconds: 0)` on background; an etd without `Foreground` gets the old heartbeat file (`~/.local/state/et-notify/foreground`, `exec`) instead. tmux mode keeps the heartbeat file. The device file in `~/.config/et/devices/` is written after each connect.
- **Parity:** select mode uses the terminal's own history (1000 lines from attach); Claude transcripts (select mode, Copilot) and dictation-name repos are read on the session's machine (`exec` on the hub, `execOn` elsewhere); a transcript is the one the Logbook names for the session (`page.transcript`), and without one they show an error, never another session's. Read aloud reads the terminal copy; the summary and voice models are reached from the hub (its `summary.env`). Claude key set when the command, title or name contains "claude".
- **tmux:** the "tmux" entry on Machines (and ⋯ → tmux) reconnects in tmux mode, the app as described below; ⋯ → Machines comes back. A tapped tmux notification switches to tmux. SSH servers are tmux only.
- **Not on manymux pages:** Overview thumbnails.

### 5.1 Screen

- **Header:** status dot, server · session, build label (`b MM-DD HH:MM`, UTC), ⊞ overview, ⋯ menu (Overview, New window, Debug log, Reconnect, Servers, full build).
- **Terminal:** one finger selects (SwiftTerm), **two-finger up/down scrolls** (wheel events in full-screen apps) and closes the keyboard, **two-finger left/right switches windows**.
- **Bottom bar:** ✎ editor · ⌶ select mode · ⋯ key wheel | **mic** (center) | paste (when the clipboard has text) · 🖼 image · ⏎ Enter. Both sides are the same width. Beside the iPad's sidebar it takes narrower sides, then the iPhone's form (`ViewThatFits`): it is never wider than its place, because that would move the terminal under the sidebar.
- **Key wheel** (⋯): a vertical, snapping wheel of keys over the terminal. Shell set: esc, tab, ctrl (tap = once, long-press = lock; a switch to another session turns it off), arrows, `| ~ / -`, ^C, ^D. Claude set: esc, ⇧tab, 1 2 3, ↑ ↓, enter, ^C. Claude set is chosen automatically for windows running `claude` or named `*claude*`; long-press ⋯ to change, remembered per window name. Hidden with a hardware keyboard.
- **Overview:** live thumbnails of every window; tap to open, long-press to rename / close / new; + tile.
- **iPad (regular width;** docs/PLAN-focus.md D7**):** Home is the sidebar (`HomeView`: cards, groups, or by machine), with a visible, remembered collapse toggle; the session on the screen stands out in it, and with none open the rest of the window says so. Collapsed: Home has the window, as in a narrow one. With a hardware keyboard (`HardwareKeyboard.isAtHand`) what opens has the keys at once: a page its message field (⏎ sends, ⇧⏎ makes a new line, Esc goes to the agent), else the terminal. Shortcuts: ⌘[ ⌘] ⌘1–9 ⌘T ⌘K ⌘O ⌘\\.
- **Connection states:** connecting / restoring / reconnecting banners over the dimmed last screen; errors carry the real cause (unreachable with detail and a Local Network hint for LAN addresses, key rejected, host key changed, timed out, tmux not found with discovery output).

### 5.2 Notifications

- **Triggers:** anything that rings the terminal bell. Bash on trigkey/gmktec rings after commands ≥ 15 s (not editors, pagers, ssh, claude…). Claude Code rings with Notifications → Terminal Bell. Bells from ssh windows travel back through tmux.
- **Server:** tmux `alert-bell` hook → `et-notify #{hook_window}` → APNs to every device in `~/.config/et/devices/*.json` (written by E.T. after each attach: token, environment, server ID). Body: the pane's last line, or for Claude windows the start of Claude's last `⏺` message. One push per window per 10 s; `apns-collapse-id` per window. Log: `~/.local/state/et-notify/log`.
- **Skipped while E.T. is open:** E.T. touches `~/.local/state/et-notify/foreground` every 20 s while connected and removes it on disconnect; `et-notify` skips if it's under 60 s old. (A control client attached isn't proof: a killed app's SSH session can linger for hours.) The heartbeat is shared: an open E.T. on either device silences pushes to both.
- **Tapping a notification** connects if needed and opens that server, session, and window, also from a cold launch (the delegate is set in `willFinishLaunching`).
- **In the app:** a bell vibrates and shows a banner ("<window> needs you — tap to open"); background windows get red / blue dots.

### 5.3 Input

- **Typing:** keyboard → SwiftTerm → `send-keys -H`.
- **Keyboard dictation:** goes straight in. When it ends, an **Edit** button offers to move the text into the editor (erasing it from the terminal with one backspace per character); typing, tapping, or switching windows dismisses it. No Edit for text that backspaces can't take back exactly in every program (`DictationErase` in ETCore: an emoji, a flag, an accent as its own mark, a line break), nor for E.T.'s mic when the window took no input. E.T.'s mic sends text with a line break as a paste.
- **Dictation names** (`Vocabulary`, `VocabMatcher` in ETCore): E.T.'s mic uses a custom on-device language model (`SFCustomLanguageModelData`) built from the user's list, git repos + tracked files found over SSH (tmux host, and hosts that panes ssh into, via BatchMode ssh from the tmux host), plus contextual hints from window names and unusual on-screen words. After recording, a matcher rewrites spoken forms ("key row dot swift", sound-alikes) to exact spellings: the exact spelling first, and never words beside a name that a shorter part of the span already matches ("tmux a" stays); in Claude windows "at <file>" becomes `@path`. Keyboard dictation can't be customized.
- **E.T. mic:** on-device recognition with a live bubble; keeps everything across pauses and long speech (finished stretches are kept and recognition restarts on the same audio). Stops on tap, and at Home or when its page closes (on the Mac: no session selected, or the window closed), with a 10-minute cap, and when a call, Siri or another app takes the microphone; a stop without a tap keeps the words like a tap, for the page they were said for (`VoiceInput.finish`). Another microphone (AirPods) restarts it in the new format. A recognizer that ends each recognition at once with no words (3 in a row, each under 2 s) stops it, with the reason (`RecognitionRestarts`). Text is typed in (no Enter), then the Edit offer.
- **Editor** (✎, ⌘K): a sheet for writing or editing a whole message; Send (Enter) or Send without Enter. Multi-line text to Claude windows goes as a bracketed paste.
- **Paste:** the system PasteButton (no permission prompt); bracketed paste when the program enabled it. A bracketed paste (also the Editor's, the edit menu's and the Mac's ⌘V) drops the paste markers `ESC[200~` and `ESC[201~` from the text, so the text cannot end the paste early (Board #170).
- **Images:** pick a screenshot/photo → uploaded over SSH (SFTP, base64 fallback) to `~/.cache/et-uploads/` → forwarded over the window's own ssh destination when the window is an ssh session → the path is typed into the window.
- **New window:** name + optional command lines (typed into the new shell), saveable as per-server templates.

### 5.4 Select mode (⌶)

The window's history and screen frozen as plain text in a native text view (iOS handles and magnifier), over the terminal; live output continues underneath.
- Tap = shell word, double-tap = line, triple-tap = block of non-empty lines, long-press + drag = free selection.
- **Copy-on-select:** the selection goes to the clipboard 250 ms after it stops changing ("✓ Copied N characters").
- **Volume buttons:** move the chosen end (Start | End switch) one character; holding repeats; up + down together swaps ends. Implemented with the volume-observation workaround (volume parked mid-way while open, restored after, hidden MPVolumeView); not App Store–safe. The ring/silent switch has no API.
- Toolbar: Copy, One line, Editor, Screen, Done. Switching windows leaves select mode.

### 5.5 Lifecycle

| Event | Action |
|---|---|
| Launch | Connect to the last server (unless a tapped notification chose one). |
| Background | Close the control client (release windows, clear heartbeat) — except while a login waits for browser approval. manymux: detach the attached session. |
| Foreground / network change | Reconnect, keeping pages; full restore. manymux: attach the visible session again. |
| Lost connection | Retry after 0.5, 1, 2, 4 s, then every 8 s for 2 minutes. |

## 6. Settings and storage

Per server (JSON in Application Support): name, host, port, user, tmux path (auto), last session, pinned host key, and for etd servers `irohEndpointId` and `irohRelayURL` (set = iroh transport; `host` is then the machine's name; old JSON decodes as SSH); templates per server; key-row choices per window name and claimed windows in UserDefaults. App: the SSH client key (Keychain, this device only) and the iroh device key (32 bytes, Keychain, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, one for all machines; each etd can revoke it). Theme: Catppuccin Mocha.

## 7. Security

- Client key in the Secure Enclave, one per device, never exported; shown in OpenSSH format for `authorized_keys`. Through Tailscale SSH it isn't used (Tailscale identity + check approval decides).
- Host keys: trust on first use, pinned; a changed key stops the connection.
- No passwords, no keyboard-interactive.

## 8. Build and release

- **Machine:** Mac mini (m1-mini), headless. Xcode 26.6 via `xcodes`; project from `App/project.yml` (`xcodegen`).
- **iroh library:** `git submodule update --init`, then `scripts/build-link.sh` (rustup with `stable-aarch64-apple-darwin`) builds `Vendor/etd/apple/EtLink` (xcframework + generated Swift, not in git). It checks out the pin only when `Vendor/etd` is missing or behind it; a bump not yet staged is kept, with a warning. Never `cargo update` there: etd's CI checks the versions of its `Cargo.lock` for iOS. After a bump, run `scripts/mac-onboarding-test` on the Mac (with `OLD_ETD_BIN`: also the update from an older etd).
- **Signing:** App Store Connect API key (`scripts/asc.env`, `.p8` in `~/.appstoreconnect/private_keys/`), a dedicated keychain with an API-created development certificate (`scripts/setup-signing`, `scripts/unlock-signing`).
- **Release:** `scripts/testflight` archives (build number = UTC time), exports the `.ipa`, and uploads with `altool`. The scripts that build a release hold the checkout still while they build (`scripts/hold-checkout`): `etd repos` would move it forward on a push. App Store Connect app 6823235487 ("E.T"), internal group "Eric".
- **Device builds** (when the phone is awake on the same Wi-Fi): `xcodebuild … build` then `xcrun devicectl device install app`.
- **Tests:** `cd ETCore && swift test` (parser fixtures, command builders, client against a throwaway tmux on a private socket). Never run destructive commands against a real session.

## 9. Later (ideas, not planned)

Per-device notification heartbeat, font size, Face ID / app-switcher blur, separate "Claude needs input" vs "finished" notifications, snippets, Shortcuts/Siri, several servers at once, split panes, `SpeechAnalyzer` dictation.
