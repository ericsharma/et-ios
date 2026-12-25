# Plan 005: Autopilot Control Plane 2.0 & Peer Hub Failover

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before you go to the
> next step. If something in "STOP conditions" occurs, stop and report. Do not
> improvise. When done, update the row of this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat 7affb90..HEAD -- App/Shared/BoardTypes.swift App/BoardUI/BoardView.swift App/Sources/SessionController.swift App/Sources/AppModel.swift App/Shared/Iroh.swift Vendor/etd/crates/et-proto/src/board.rs Vendor/etd/crates/et-proto/src/autopilot.rs`
> If any listed file changed, compare the "Current state" excerpts with the
> live code. On a mismatch, STOP.

## Status

- **Priority**: P2
- **Effort**: L
- **Risk**: MEDIUM
- **Depends on**: `#304` (release gate) and Plan `003` (for `#N` task deep links).
- **Category**: autopilot / resilience
- **Planned at**: commit `7affb90`, 2026-12-25

## Why this matters

`etd` already sends richer Board/Autopilot state on the wire than the app
displays:

- `Task.after: Vec<u32>` (`board.rs:232`) and `Task.budget: Option<Budget>`
  (`board.rs:253`, `autopilot.rs:150-163`) are omitted from `BoardTask`.
- `Approval.on: Vec<String>` (`autopilot.rs:105`) is omitted from
  `AutopilotApproval` and `AllowSheet`, and `AllowSheet` hardcodes
  `forWho: nil` and restricts projects to `board.knownProjects`.
- `BoardOp.list(all: true)` exists but is never called, leaving closed tasks
  invisible and unsearchable.
- Meanwhile, `plans/README.md:27-28` flags a major architectural vulnerability:
  **iOS connects only through one saved hub.** Even though every machine is a
  peer on the iroh network, if the hub sleeps or reboots, the phone goes dark.

Separately, this plan also documents the exact `etd` gaps (`Op::Edit`,
wildcard `project: "*"`, `slots` control via `#287`, and scheduled routines)
that should be tracked in `etd` rather than faked on the client.

## Current state

- `App/Shared/BoardTypes.swift:63-97`: `BoardTask` does not decode `after` or
  `budget`; `AutopilotApproval` (`182-196`) does not decode `on`.
- `Vendor/etd/crates/et-proto/src/board.rs:232, 253` and
  `Vendor/etd/crates/et-proto/src/autopilot.rs:105, 139, 150-163`: wire fields
  already exist (`after`, `budget { calls, limit_calls, limit_secs, started,
  claude_session }`, `approval.on`, `autopilot.slots`).
- `App/BoardUI/BoardView.swift`:
  - `AllowSheet` (`824-864`) hardcodes `forWho: nil` (`809`), omits `on`, and
    only offers `board.knownProjects` (`837-839`).
  - `BoardModel.refresh()` (`330-349`) executes 5 sequential round-trips, calls
    `.list(all: false)` only (`333`), and swallows `.autopilot`/`.repos` errors
    with `try?` (`342-343`).
  - `AutopilotPage` (`769`) hardcodes *"at most 80 % of the 5-hour window and
    70 % of the weekly one"*.
  - `taskLink` (`165-169`), `ConfirmRow` (`40-50`), and `TaskPage` (`594-598`)
    have the swipe/child-task safety gaps noted below.
- `App/Sources/AppModel.swift:64-67` & `App/Sources/SessionController.swift`:
  only dials the single saved `server.irohEndpointId`.
- `plans/README.md:27-28`: open finding *"The phone connects only through its
  hub. The other machines cannot stand in when the hub off."*

## Commands you will need

Run on the Mac mini (Xcode 26.6), using the shared build folders (`~/et-ios/.build-ios-sim`, `~/et-ios/.build-mac-dev`, `~/et-ios/.spm` when in a worktree).

| Purpose | Command | Expected |
|---|---|---|
| Unit tests | `(cd ETCore && swift test)` | all pass, including new `HubFailoverTests` |
| iOS build | `xcodebuild -project App/ET.xcodeproj -scheme ET -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios-sim -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |
| Mac build | `xcodebuild -project App/ET.xcodeproj -scheme ET-mac -configuration Debug -destination 'generic/platform=macOS' -derivedDataPath .build-mac-dev -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |

## Scope

**In scope**:
- `ETCore/Sources/ETCore/HubFailover.swift` (create) and
  `ETCore/Tests/ETCoreTests/HubFailoverTests.swift` (create)
- `App/Shared/BoardTypes.swift`, `App/BoardUI/BoardView.swift`
- `App/Sources/AppModel.swift`, `App/Sources/SessionController.swift`,
  `App/Mac/Sources/Fleet.swift` (peer cache storage & failover)
- `plans/README.md`

**Out of scope (file as companion `etd` tickets instead of faking client-side)**:
- `Op::Edit` for mutating existing task title/body/project/refs/needs.
- `Approval.project == "*"` wildcard matching in `autopilot.rs:117`.
- `autopilot.slots` mutation endpoint (partly covered by `etd` `#287`).
- Scheduled routines (`docs/PLAN-autopilot.md` §3.8).
- Note: also keep `Board #303` (`shell` field on `BoardTask`) separate unless
  already merged before this plan starts.

## Steps

1. **Fix `BoardView` state-safety bugs encountered while editing it**:
   - Restrict `taskLink` swipe **Done** (`BoardView.swift:165-169`) to tasks
     that are not `closed`, not `review`, not `held` (`starting`/`doing`), and
     not `parentWaits`.
   - Hide `Accept`/`Revise` toolbar buttons in `TaskPage` (`594-598`) when
     `task.parentWaits == true`.
   - Guard `ConfirmRow` swipe actions against re-entry while `confirming` ID is
     in flight (`BoardView.swift:40-50`).
   - Run `BoardModel.refresh()` independent ops concurrently with
     `async let` and surface `.autopilot`/`.repos` errors as non-blocking
     inline banners instead of silently hiding sections via `try?`.
2. **Decode and render `after` and `budget`**:
   - Add `BoardBudget` (`calls`, `limitCalls`, `limitSecs`, `started`,
     `claudeSession`) and optional `after: [UInt32]?` and `budget: BoardBudget?`
     to `BoardTask` (with `CodingKeys` matching `limit_calls`, `limit_secs`,
     `claude_session`).
   - On `TaskPage`, show **Depends on** chips (`#N` links using Plan `003`)
     with done/open icons, and a **Budget** card (tool-call gauge + elapsed
     time gauge when `limit_calls > 0` or `limit_secs > 0`, `"Unlimited"` for
     child agents).
   - On `TaskRow`, show a small `"After #N"` badge when any dependency is not
     done.
3. **Complete `AllowSheet` for existing wire fields**:
   - Add `on: [String]?` to `AutopilotApproval` and `BoardOp.allow(...)`.
   - In `AllowSheet`: support entering a custom project name (not only
     `knownProjects`), choosing `forWho` (`anyone` / `you`), and selecting
     allowed machines (`on`, multi-select; empty = any machine).
   - Display machine restrictions on existing approval rows.
4. **Closed tasks & Board search**:
   - Add a **Show closed** toggle (lazy-calling `.list(all: true)` only when
     opened) and a `.searchable` filter matching `#id`, title, body, project,
     assignee, and status.
   - Add `needs` / `project` / `auto` / `priority` pickers to `NewTaskSheet`
     (sending existing supported fields via `BoardOp.add` + follow-up
     `BoardOp.change` for `auto`/`priority` if `add` doesn't carry them).
5. **Peer Hub Failover (`ETCore/Sources/ETCore/HubFailover.swift`)**:
   - Persist the verified non-managed machine peers (`endpointId`, `name`,
     `relays`) alongside `ServerConfig` whenever `loadNetwork(_:)` succeeds.
   - Pure helper `HubFailover.candidates(primary:peers:)` returns `[primary]`
     followed by sorted non-managed peers (deduplicated).
   - In `SessionController` connect flow: if `primary` fails to answer within
     a short probe window (e.g., 4 s) and peers exist, try reachable peers in
     order, mark the banner `"via <peer> (<primary> sleeping)"`, and keep the
     original `server.irohEndpointId` as preferred on the next foreground
     reconnect. Never persist a fallback peer over the user's saved hub ID.
   - Ensure `archiveHost()` and `boardHost` continue resolving normally across
     reachable peers, respecting Board `#297` (do not trust untrusted relays
     for unverified text once `#297` ships).
6. **Verify and update `plans/README.md`**.

## Verification & Tests

- `(cd ETCore && swift test)` passes, including `HubFailoverTests` (primary
  first, managed peers excluded, dedup, empty peers fallback).
- Both `ET` (iOS Simulator) and `ET-mac` builds succeed cleanly.
- Decoding check: decode real `BoardTask` JSON containing `after`, `budget`,
  and `Approval.on` (align with `#307` fixtures if already merged).
- Manual failover test: disconnect/stop `etd` on the primary test hub and
  verify E.T. connects via another non-managed peer machine and shows the
  fallback label without overwriting the saved primary ID.

## STOP conditions

- Do NOT attempt to alter `etd` protocol files or fake `Op::Edit`, `project: "*"`,
  or scheduled routines on the client. Stop after noting the companion `etd`
  ticket needed.
- Never include `managed` machines as failover hubs (`docs/SECURITY.md`).
- If `BoardModel` failover conflicts with `LiveActivities` token registration
  (currently hub-only), only write `activity_token` to the configured hub when
  connected to it directly.
