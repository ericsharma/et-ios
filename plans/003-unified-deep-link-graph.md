# Plan 003: Unified Deep-Link Graph Across Home, Board, Logbook, Terminal, Push, and Mac

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before you go to the
> next step. If something in "STOP conditions" occurs, stop and report. Do not
> improvise. When done, update the row of this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat 7affb90..HEAD -- App/Sources/Push.swift App/Sources/AppModel.swift App/Sources/BoardScreen.swift App/Sources/LogbookScreen.swift App/BoardUI/BoardView.swift App/HomeUI/AgentCards.swift App/Mac/Sources/ETMacApp.swift App/Mac/Sources/BoardWindow.swift App/LogbookUI/LogbookViews.swift`
> If any listed file changed, compare the "Current state" excerpts with the
> live code. On a mismatch, STOP.

## Status

- **Priority**: P1
- **Effort**: M
- **Risk**: LOW
- **Depends on**: `#304` (release gate). Unblocks `005` (`#N` links) and `009` (finding -> task link).
- **Category**: navigation / integration
- **Planned at**: commit `7affb90`, 2026-12-25

## Why this matters

Every cross-feature jump in E.T. currently drops the owner at a root screen or
renders dead plain text:

- `Push.request(from:)` discards `"task"` and `"confirm"` IDs, so tapping a
  Board push opens the Board root instead of `#N`.
- `ReviewCard`'s **Read more** opens the Board root instead of that task.
- `MessageRow`, `AutopilotCard` (`Next: #N`), `AutopilotPage` (`Running #N`),
  and `TaskPage.status.by` (`<machine>/<session>`) are non-tappable text.
- `Logbook.open(_:)` already exists in `LogbookPlaces.swift` but is only
  called from `DebugHooks.swift`; `LogbookTranscriptView` has no **Show
  Terminal** toolbar button.
- iOS `LogbookScreen` creates a brand-new `Logbook` on every open instead of
  sharing state with `AgentFeed`.
- Mac `ETMacApp.application(_:open:)` routes *every* `et://` URL to
  `Setup.receive(link:)`, ignoring session/Board/Logbook URLs, and Mac
  `BoardScene` omits `onOverview:` so Board updates never refresh `fleet.feed`.
- `AppModel.boardAction` (push Accept/Revise/Confirm/Deny) does not call
  `session.feed.refresh()`.

Unifying all routes into one pure-Swift `ETCore` type turns five separate
screens into one seamless graph on iPhone, iPad, and Mac.

## Current state

- `App/Sources/Push.swift:169-179`: `request(from:)` returns
  `OpenRequest(server:manymux:board:)` and ignores `info["task"]` and
  `info["confirm"]`. Same for `actionFailed` (`Push.swift:147`).
- `App/HomeUI/AgentCards.swift:254-270`: `ReviewCard` calls `openBoard()` with
  no task ID.
- `App/BoardWidget/HomeWidget.swift:123`: links Board count to `et://board`.
- `App/BoardUI/BoardView.swift`: `MessageRow` (`1087-1097`), `AutopilotCard`
  (`739-742`), `AutopilotPage` (`778-780`), and `TaskPage` `status.by` render
  IDs/sessions as plain `Text`.
- `App/Sources/LogbookScreen.swift:13`: constructs a fresh `Logbook(...)` per
  appearance.
- `App/LogbookUI/LogbookPlaces.swift:107-117`: `Logbook.open(_ key:)` exists
  and jumps directly to a session; only `App/Mac/Sources/DebugHooks.swift:82`
  calls it.
- `App/LogbookUI/LogbookViews.swift`: `Show Terminal` lives only in the card
  `.contextMenu` (`LogbookWindow.swift:159-161`), not the transcript toolbar.
- `App/Mac/Sources/ETMacApp.swift:127-135, 148-160`: sends all `et://` URLs to
  `AppDelegate.setup?.receive(link:)`; notifications only check `machine` +
  `session`.
- `App/Mac/Sources/BoardWindow.swift:28`: creates `BoardModel` without
  `onOverview:`.
- `App/Sources/AppModel.swift:292-303`: `boardAction` omits
  `session.feed.refresh()`.

## Commands you will need

Run on the Mac mini (Xcode 26.6), using the shared build folders (`~/et-ios/.build-ios-sim`, `~/et-ios/.build-mac-dev`, `~/et-ios/.spm` when in a worktree).

| Purpose | Command | Expected |
|---|---|---|
| Unit tests | `(cd ETCore && swift test)` | all pass, including new `AppRouteTests` |
| iOS build | `xcodebuild -project App/ET.xcodeproj -scheme ET -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios-sim -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |
| Mac build | `xcodebuild -project App/ET.xcodeproj -scheme ET-mac -configuration Debug -destination 'generic/platform=macOS' -derivedDataPath .build-mac-dev -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |

## Scope

**In scope**:
- `ETCore/Sources/ETCore/AppRoute.swift` (create) and
  `ETCore/Tests/ETCoreTests/AppRouteTests.swift` (create)
- `App/Sources/Push.swift`, `App/Sources/AppModel.swift`,
  `App/Sources/Views.swift`, `App/Sources/BoardScreen.swift`,
  `App/Sources/LogbookScreen.swift`, `App/Sources/MachinesView.swift`
- `App/HomeUI/AgentCards.swift`, `App/BoardUI/BoardView.swift`,
  `App/BoardWidget/HomeWidget.swift`, `App/LogbookUI/LogbookViews.swift`
- `App/Mac/Sources/ETMacApp.swift`, `App/Mac/Sources/BoardWindow.swift`,
  `App/Mac/Sources/Sidebar.swift`
- `plans/README.md`

**Out of scope**: `etd` changes, `Vendor/`, push payload changes on the
server (`et-notify` already emits `task` and `confirm` per Board #20/#54),
redesigning `BoardView` or `LogbookWindow` layouts.

## Steps

1. **Create `AppRoute` in `ETCore`** (`ETCore/Sources/ETCore/AppRoute.swift`):
   - Cases: `.home`, `.board`, `.boardTask(UInt32)`, `.boardConfirm(UInt32)`,
     `.session(machine: String, session: String)`,
     `.logbook(machine: String, session: String)`, `.pair(URL)`.
   - `init?(url: URL)` parsing `et://` strictly (reject non-`et` schemes,
     empty/invalid IDs, `..` or `/` inside `machine`/`session` segments) and
     leaving `et://pair?...` untouched as `.pair(url)`.
   - `var url: URL` round-tripping every navigation case.
   - Add thorough `AppRouteTests` covering round-trips, percent-encoding,
     malformed IDs, traversal rejection, and `et://pair` preservation.
2. **Route push payloads and widget links through `AppRoute`**:
   - Extend `OpenRequest` in `Push.swift` with `route: AppRoute?` (mapping
     `info["task"]` as `Int`/`NSNumber`/`String` -> `.boardTask(id)`,
     `info["confirm"]` -> `.boardConfirm(id)`, `kind == "board"` -> `.board`,
     `manymux` -> `.session(...)`). Keep `actionFailed` passing the task ID
     when a `revise`/`accept` fails.
   - Update `AppModel.receive(_ url:)` and `AppModel.open(_ request:)` to
     dispatch all `AppRoute` cases. Call `session.feed.refresh()` after
     `AppModel.boardAction` succeeds.
   - Update `HomeWidget.swift` so review/confirm rows link to
     `AppRoute.boardTask(id).url` / `.boardConfirm(id).url` while the count
     badge keeps `.board`.
3. **Wire Board deep links & outbound jumps**:
   - Accept optional `initialTask: UInt32?` / `initialConfirm: UInt32?` (or a
     binding) in `BoardView` and `BoardScreen` so opening from Push, Widget, or
     `ReviewCard` pushes `TaskPage(id)` or scrolls/highlights the `ConfirmRow`.
   - Change `ReviewCard.openBoard` closure to accept `UInt32?` (passing
     `task.id`).
   - Make `#N` references tappable `NavigationLink(value: id)` in `MessageRow`,
     `AutopilotCard`, and `AutopilotPage`.
   - On `TaskPage`, make `status.by` (when it contains `/`) a menu or action
     buttons for **Open Session** and **Open in Logbook**.
4. **Wire Logbook <-> Terminal <-> Home**:
   - Reuse `AgentFeed`'s `Logbook` (or share a single `Logbook` owned by
     `SessionController`) in `LogbookScreen.swift` so opening Logbook on iOS
     keeps cursors, sessions, and transcripts warm.
   - Add **Open in Logbook** to `SessionActions.menu` (`MachinesView.swift`)
     and Mac `Sidebar.swift`, calling `Logbook.open(_:)`.
   - Add a **Show Terminal** toolbar button inside `LogbookTranscriptView`
     whenever `entry.mmSession` is non-empty.
5. **Bring Mac routing into parity**:
   - Update `AppDelegate.application(_:open:)` (`ETMacApp.swift`) to parse
     `AppRoute(url:)`: route `.pair` to `Setup`, `.session` to
     `showInMainWindow`, `.board`/`.boardTask`/`.boardConfirm` to the Board
     window, and `.logbook` to the Logbook window.
   - Update `userNotificationCenter(_:didReceive:)` to handle `kind == "board"`
     with `task`/`confirm` IDs.
   - Pass `onOverview: { fleet.feed.take($0) }` into `BoardModel` inside
     `BoardWindow.swift:28`.
6. **Verify and update `plans/README.md`**.

## Verification & Tests

- `(cd ETCore && swift test)` passes, including all new `AppRouteTests`.
- Both `ET` (iOS Simulator) and `ET-mac` builds succeed with zero new warnings.
- Manual check list (note for owner): tap a `review` push, a `confirm` push,
  `ReviewCard` **Read more**, `#N` inside `AutopilotPage`/`MessageRow`,
  **Open in Logbook** from a session menu, **Show Terminal** from Logbook
  header, and `et://board/task/<id>` on Mac.

## STOP conditions

- If `BoardModel` or `Logbook` lacks a stable host reference when opened from a
  cold-launch deep link, do not fake IDs—defer the route in a single pending
  property until connected, mirroring `pendingOpen`.
- If `App/ET.xcodeproj` or `App/Generated/Info.plist` gets dirty after
  `xcodegen`, do not commit it.
- Do not change `etd` wire formats or `Vendor/`.
