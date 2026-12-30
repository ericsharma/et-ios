# Implementation Plans

Check the Board task, including its notes and prerequisites, before starting.
Respect release holds and update the corresponding row on completion. Plan
numbers are local to each repository. Board numbers are shared.

## Execution order & status

| Plan | Title | Priority | Effort | Depends on | Status |
|------|-------|----------|--------|------------|--------|
| 001 | [E.T. is ready at once, also when a machine is asleep](001-start-without-sleeping-machines.md) | P1 | S | — | DONE |
| 002 | [A composed message is sent, or it stays on the screen](002-keep-composed-text.md) | P1 | S | 001 | DONE |
| 003 | [Unified deep-link graph across Home, Board, Logbook, Terminal, Push, and Mac](003-unified-deep-link-graph.md) | P1 | M | #304 (Board #308) | DONE |
| 004 | [Universal agent plumbing (finish PLAN-multi-agent M2)](004-universal-agent-plumbing.md) | P1 | L | #337 for Phase B | DONE 2026-12-28 (Board #370) |
| 005 | [Autopilot Control Plane 2.0 & peer hub failover](005-autopilot-control-plane-2.md) | P2 | L | #304, 003/#308 | DONE 2026-12-29 (Board #312) but peer hub failover: it waits for etd #427 (which members are managed) |
| 006 | [Bidirectional context & file flow (Files Phase 2 + URL/text share)](006-bidirectional-context-and-files-phase-2.md) | P2 | M–L | #304, etd #288 | DONE 2026-12-29: Phase A (Board #310); Phase B (Inbox) Board #428, with Vendor/etd on etd's main (G1, #318), before an etd release has it |
| 007 | [Mac command-center parity (MenuBarExtra, Sparkle, revoke/relay UI & missing tools)](007-mac-command-center-parity.md) | P2 | L | #304, 004 Phase A/#309 | PARTLY DONE 2026-12-29 (Board #313): push token, push-suppression on the Mac, iOS log on disk, menu bar, Revoke, relay status. The rest is #430 |
| 008 | [Reading, search & terminal essentials (Find, font size, iPad split, App Store-safe Select Mode)](008-reading-search-and-terminal-essentials.md) | P2 | L | #304 | DONE 2026-12-29 (Board #311), not released yet |
| 009 | [Logbook full-text search, bug fixes & friction-to-action flywheel](009-logbook-search-and-flywheel.md) | P2 | M–L | #304, 003/#308, etd #286 | PARTLY DONE 2026-12-29 (Board #314): done FIFO, retry, makeSame, retention reconciliation, friction jump, inspector state, poll errors, Export, Archive search Phase A. The rest is #432; Phase B waits for etd #431 |
| 010 | [Use shared turns and open Pi in Read on iPhone, iPad and Mac](010-pi-read.md) | P1 | L | #359 | DONE 2026-12-27 (Board #360) |
| 011 | [Add steering, follow-ups and native questions to Home and Read](011-live-agent-controls.md) | P1 | L | #361 | DONE 2026-12-27 (Board #362) |
| 012 | [Choose managed Pi, switch models and fork a conversation](012-managed-pi.md) | P2 | L | #363 | DONE 2026-12-28 (Board #364) |

Status values: TODO | IN PROGRESS | DONE | BLOCKED (with one-line reason) | REJECTED (with one-line reason)

## Pi and agent sessions

See the [etd plans](https://github.com/ericsharma/etd/blob/main/plans/README.md).
The Board enforces this order across projects.

| Board | Project and plan | Deliverable |
|---|---|---|
| #337 | etd and [et-ios 004 Phase B](004-universal-agent-plumbing.md) | One inventory, login, process and quota API for the existing agents |
| #358 | [etd 004](https://github.com/ericsharma/etd/blob/main/plans/004-shared-agent-events.md) | Share transcript parsing between etd and EtLink |
| #359 | [etd 005](https://github.com/ericsharma/etd/blob/main/plans/005-pi-terminal.md) | Discover Pi and archive its active conversation branch |
| #360 | [et-ios 010](010-pi-read.md) | Use shared turns and open Pi in Read on iPhone, iPad and Mac |
| #361 | [etd 006](https://github.com/ericsharma/etd/blob/main/plans/006-live-agent-controls.md) | Stream agent state and route commands through the Pi extension |
| #362 | [et-ios 011](011-live-agent-controls.md) | Add steering, follow-ups and native questions to Home and Read |
| #363 | [etd 007](https://github.com/ericsharma/etd/blob/main/plans/007-managed-pi.md) | Run optional Pi RPC sessions under etd |
| #364 | [et-ios 012](012-managed-pi.md) | Choose managed Pi, switch models and fork a conversation |
| #365 | [etd 008](https://github.com/ericsharma/etd/blob/main/plans/008-pi-reports.md) | Offer Pi as an opt-in writer for Logbook reports |
| #366 | [etd 009](https://github.com/ericsharma/etd/blob/main/plans/009-pi-autopilot-evaluation.md) | Evaluate Pi for Board workers and crash recovery offline |

The main sequence runs from #337 through #358–364. #365 can proceed
independently after #359. #366 follows #364 and ends with an offline
evaluation. Pi remains optional on the host. Existing terminal sessions,
recording preferences and Claude dispatch stay in place. No rollout,
standing approval or provider spending change is included.

## Earlier plans

- 002 comes after 001: both change `App/Sources/SessionController.swift`.
- 003–009 were originally scheduled after #304. That task is done.
  Plans 005–009 still have explicit Board holds.
- 005 and 009 build on 003's `AppRoute` deep links.
- 007 shares 004's Logbook-backed `Copilot`.
- #289 and #288 shipped. Phase B of 004 shipped in #370 (etd #337). Phase B
  of 006 needs #318. #286 delivered retention and pagination. Phase B of 009
  still needs an actual full-text search API (etd #431). Check release holds separately.


## Found, not planned yet

- `SessionController.swift:638`: the chosen key row is saved by session name
  only, so two machines with a session of the same name share it. (Fixed in
  `PresetChoices.swift`, Board #197.)
- The phone connects only through its hub. The other machines cannot stand in
  when the hub is off. (Planned in 005; waits for etd #427: et-link does not
  say which members are managed, and a managed machine must never stand in.)

- Antigravity CLI 1.4.10 keeps its macOS login in the Keychain (zalando
  go-keyring). Its service name is not in the binary's strings, and the Mac
  mini has no agy login to look at, so the Agents page says "No usage report"
  there (Plan 004 step 3, Board #309). etd 0.0.49 reads it from the Keychain
  (service `gemini`, account `antigravity`), and the app shows it since #370.

## Findings considered and rejected

- "Agents add tasks for anyone, and Autopilot runs them": intended
  (docs/PLAN-autopilot.md).
