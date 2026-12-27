# Plan 008: Reading, Search & Terminal Essentials (Find, Font Size, iPad Split, App Store-Safe Select Mode)

> **Board #311 remains on release hold.** Read its notes before starting.
> Reuse #360 turn IDs and #362 controls if present. Search only the active branch. Attach a background terminal only to sessions that have one.
> The Pi work adds no prerequisite to this plan.

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before you go to the
> next step. If something in "STOP conditions" occurs, stop and report. Do not
> improvise. When done, update the row of this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat 7affb90..HEAD -- App/HomeUI/ReadView.swift App/HomeUI/ReadPage.swift App/Sources/TerminalHost.swift App/Mac/Sources/SessionTerminal.swift App/Sources/SelectMode.swift App/Sources/VolumeButtons.swift App/Sources/SessionController.swift App/Sources/Views.swift App/Sources/Copilot.swift`
> Compare this baseline with current main and the Board notes. Skip completed
> work and preserve newer behavior. Stop and report unresolved conflicts.

## Status

- **Priority**: P2
- **Effort**: L
- **Risk**: MEDIUM
- **Depends on**: `#304` (release gate).
- **Category**: reader / terminal / app-store
- **Planned at**: commit `7affb90`, 2026-12-25

## Why this matters

Several everyday power-user essentials and one major App Store blocker remain:

- **No Find (`⌘F`)** in `ReadView`, `TerminalHost` / `SessionTerminal`,
  `CopilotView`, or `SelectModeView` (only Logbook has metadata search).
- **No iOS terminal font-size control** (hardcoded `13`/`14 pt` in
  `TerminalHost.swift:198`), whereas Mac already has `⌘+`/`⌘-`/`⌘0` (8–32 pt).
- **Cached previous session attaches writable** (`mmAttachedPages` cap 2,
  `SessionController.swift:1805-1808`), so swiping away can briefly leave a
  shared desktop session clamped to phone width.
- **No iPad dual-session workspace** on regular width (you can only view one
  session next to Home).
- **`VolumeButtons.swift` hijacks hardware volume buttons** using a hidden
  offscreen `MPVolumeView` + KVO parking volume at `0.5`—a classic App Store
  rejection risk, and if iOS suspends/kills the app while `SelectMode` is open,
  system volume stays stuck at `0.5`. Also `TerminalHost.swift:202` uses
  deprecated `UIScreen.main.bounds`.

## Current state

- `App/Sources/TerminalHost.swift:198-202`: static `fontSize` (`14` iPad / `13`
  iPhone); deprecated `UIScreen.main.bounds`.
- `App/Mac/Sources/SessionTerminal.swift:201-208` &
  `App/Mac/Sources/MainWindow.swift:481-498`: Mac `@AppStorage("fontSize")`
  clamped `8...32` with `⌘+`/`⌘-`/`⌘0`.
- `App/Sources/SessionController.swift:1805-1808, 1821`: `mmAttachedPages`
  keeps 2 attached pages (both non-read-only); iOS attaches with `history: 1000`
  vs Mac `5000` (`SessionTerminal.swift:227`).
- `App/Sources/VolumeButtons.swift:1-82` & `App/Sources/SelectMode.swift:118-130, 236-240`:
  hidden `MPVolumeView` (`frame: (-100, -100)`, `alpha: 0.01`), parks volume at
  `0.5`, sets `AVAudioSession` to `.ambient, .mixWithOthers`, never restores on
  termination.
- `App/Sources/Views.swift:215-249`: iPad uses single `NavigationSplitView`
  with Home sidebar + 1 session pane.
- `App/HomeUI/ReadView.swift:438-458`: `CodeBlock` has horizontal scroll + Copy,
  no syntax highlighting or in-page find.

## Commands you will need

Run on the Mac mini (Xcode 26.6), using the shared build folders (`~/et-ios/.build-ios-sim`, `~/et-ios/.build-mac-dev`, `~/et-ios/.spm` when in a worktree).

| Purpose | Command | Expected |
|---|---|---|
| Unit tests | `(cd ETCore && swift test)` | all pass, including new `TextFindTests` |
| iOS build | `xcodebuild -project App/ET.xcodeproj -scheme ET -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios-sim -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |
| Mac build | `xcodebuild -project App/ET.xcodeproj -scheme ET-mac -configuration Debug -destination 'generic/platform=macOS' -derivedDataPath .build-mac-dev -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |

## Scope

**In scope**:
- `ETCore/Sources/ETCore/TextFind.swift` (create) + `TextFindTests.swift`
- `App/HomeUI/ReadView.swift`, `App/HomeUI/ReadPage.swift`,
  `App/Sources/Copilot.swift`, `App/Sources/SelectMode.swift`
- `App/Sources/TerminalHost.swift`, `App/Mac/Sources/SessionTerminal.swift`,
  `App/Mac/Sources/MainWindow.swift`, `App/Sources/SessionController.swift`,
  `App/Sources/SettingsScreen.swift`, `App/Sources/Views.swift`
- `App/Sources/VolumeButtons.swift` (remove from active path or gate behind
  non-default opt-in)
- `plans/README.md`

**Out of scope**: inline diff/image rendering in `ReadView` (separate feature
#2), arbitrary multi-pane tmux-style splits inside a single session, removing
ObjC dictation swizzling unless SwiftTerm exposes a public hook.

## Steps

1. **Pure-Swift find engine (`ETCore/Sources/ETCore/TextFind.swift`)**:
   - Case-insensitive substring/word search returning match ranges, current
     index wraparound (`next` / `prev`), and snippet preview, plus tests in
     `TextFindTests.swift`.
2. **Wire Find (`⌘F` + toolbar button) across reading & terminal views**:
   - `ReadView` (iOS & Mac): compact top/bottom find bar, highlight matching
     blocks, `ScrollViewProxy.scrollTo` active match, count (`3 / 12`), Next /
     Previous, Done.
   - `SelectModeView` (iOS): native highlight + scroll on `UITextView`.
   - `CopilotView` (iOS): filter/jump matching turns.
   - `TerminalHost` (iOS) & `SessionTerminal` (Mac): search SwiftTerm's
     scrollback buffer snapshot (reusing `frozenText()` / `getBufferAsData()`),
     showing match count and jumping line offsets with highlight overlay.
   - Add `⌘F` command on Mac (`ETCommands`) and iPad hardware keyboard.
3. **iOS terminal font size & `UIScreen.main` cleanup**:
   - Add `@AppStorage("terminalFontSize")` (default `13` iPhone / `14` iPad,
     clamped `9...24`), exposed in `SettingsScreen` with live preview +
     two-finger pinch-to-zoom gesture on `TerminalHost` (guarded so it doesn't
     fight two-finger scroll/swipe).
   - Propagate font size to `SelectTextView` and replace deprecated
     `UIScreen.main.bounds` with view geometry/window scene bounds.
   - Raise iOS default `history` attach parameter from `1000` to `2500` (or
     configurable `1000...5000`) to narrow parity with Mac's `5000`.
4. **Stop background-attached page from resizing shared sessions**:
   - On `SessionController.swift:1805-1808`, when keeping the previous page
     attached in the background cache, send it as read-only (no resize claim)
     or detach its resize claim immediately upon leaving view, reclaiming write
     mode cleanly when swiped back. (Verify `mmAttach` behavior in `etd`.)
5. **App Store–safe `SelectMode` cursor controls**:
   - Add an on-screen **precision scrub bar** inside `SelectModeView`'s toolbar
     (tap-and-drag left/right to nudge the active `Start | End` selection handle
     by character/word, with haptic ticks) — works on every device without
     touching system volume or `AVAudioSession`.
   - Disable `VolumeButtons.swift` by default (remove `MPVolumeView` / KVO from
     the default build; if kept at all for local testing, put it behind an
     explicit `#if ET_DEV_VOLUME_KEYS` compile flag so App Store/TestFlight
     builds contain zero volume-hijacking code).
6. **iPad dual-session split workspace**:
   - On regular-width iPad (`horizontalSizeClass == .regular`), add a **Pin
     Beside** action in the session menu (`MachinesView` / header `⋯`) that
     splits the detail column into two side-by-side session panes (with drag
     divider or 50/50 toggle and easy **Unpin**), preserving Home sidebar
     collapse (`⌘\`).
7. **Verify and update `plans/README.md`**.

## Verification & Tests

- `(cd ETCore && swift test)` passes, including `TextFindTests`.
- Both `ET` (iOS Simulator) and `ET-mac` builds succeed cleanly.
- Verify no `MPVolumeView` or `outputVolume` KVO executes in default builds.
- Verify pinch-to-zoom / Settings font size updates terminal and `SelectMode`
  immediately, `⌘F` finds text across `ReadView` and `SessionTerminal`, and
  iPad landscape pins two sessions cleanly without clipping `KeyRow`.

## STOP conditions

- If pinch-to-zoom conflicts noticeably with SwiftTerm's two-finger vertical
  scroll or horizontal session swipe, keep the Settings stepper and drop the
  pinch recognizer rather than degrading core gestures.
- If `mmAttach` does not support switching an existing attachment between
  read-only and writable without re-attaching, re-attach read-only on swap or
  keep cap at 1 active + peek cache (do not invent a new `etd` opcode here).
