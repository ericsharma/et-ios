# Plan 007: Mac Command-Center Parity (`MenuBarExtra`, Sparkle, Revoke/Relay UI & Missing Tools)

> **Board #313 remains on release hold.** Read its notes before starting.
> Use shared turns from #360 and shared controls from #362 where available. Keep view-only sessions read-only, including agent dialogs. Phase A of 004 shipped.
> The Pi work adds no prerequisite to this plan.

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before you go to the
> next step. If something in "STOP conditions" occurs, stop and report. Do not
> improvise. When done, update the row of this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat 7affb90..HEAD -- App/Mac/Sources/ App/Sources/NetworkView.swift App/Sources/SettingsScreen.swift App/Sources/AppModel.swift App/HomeUI/Dictation.swift App/Sources/Vocabulary.swift App/Sources/Copilot.swift`
> Compare this baseline with current main and the Board notes. Skip completed
> work and preserve newer behavior. Stop and report unresolved conflicts.

## Status

- **Priority**: P2
- **Effort**: L
- **Risk**: MEDIUM
- **Depends on**: `#304` (release gate) and Plan `004` Phase A (#309, completed).
- **Category**: macos / parity / ops
- **Planned at**: commit `7affb90`, 2026-12-25

## Why this matters

`ET-mac` is already a great multi-window client and `etd` host, but key daily
desktop workflows and iOS capabilities are missing or drifted:

- No `MenuBarExtra` status icon: you have to switch to E.T.'s window just to
  see whether an agent is waiting or to click **Yes / Accept / Confirm**.
- `Fleet.swift:264-272` never received the R1 #5/#7 push-suppression shutdown
  fixes (`foreground(0)` on resign/quit, structured member tasks, heartbeat
  fallback).
- No Sparkle auto-update: every Mac release requires manually downloading and
  swapping the zip before `restartIfOld` updates bundled `etd`.
- No **device revocation UI** anywhere (not even on Mac, which holds the
  network key) and no **relay status/config UI** on iOS or Mac.
- Mac lacks `ClosedSessions` restore, `tasksForYou` row, view-only mode,
  `Vocabulary` (`soundsLike`, `@path`, `Learn` chips), and `Copilot` (whose
  draft also gets lost on disconnect per `plans/002-keep-composed-text.md:233-235`).
- iOS `DebugLog` is in-memory only (Mac persists to disk).

## Current state

- `App/Mac/Sources/ETMacApp.swift`: no `MenuBarExtra` scene; scenes are
  `MainWindow`, `Board`, `Logbook`, `Send Files`, `Debug Log`, `Settings`.
- `App/Mac/Sources/Fleet.swift:264-272`: unstructured
  `Task { try? await member.foreground(seconds: 60) }`, no heartbeat fallback,
  no `foreground(0)` in resign/terminate (`119-126`).
- `App/Mac/Sources/Sidebar.swift:193-271`: omits `ClosedSessions` restore UI,
  `tasksForYou` row, and **Open view-only**. `SessionTerminal.swift:227`
  hardcodes `readOnly: false`.
- `App/Mac/Sources/Fleet.swift:742-744` & `App/HomeUI/Dictation.swift:15-56`:
  Mac passes only `spokenNames` as `contextualStrings` with no `Vocabulary`
  matcher or `Learn` chips.
- `App/Sources/Copilot.swift`: iOS-only; `plans/002-keep-composed-text.md:233-235`
  notes draft loss on disconnect.
- `App/Sources/NetworkView.swift:5, 33` & `App/Mac/Sources/SettingsView.swift`:
  no device revocation UI (only local `Unpair E.T.…` on Mac) and no relay
  status/config UI.
- `App/Sources/AppModel.swift:380-394`: iOS `DebugLog` lives in RAM only.
- `App/Sources/SessionController.swift:585-600`: `registerPushToken()` strips
  `'` without escaping `"` or `\`.
- No Sparkle dependency in `App/project.yml` or `scripts/mac-release`.

## Commands you will need

Run on the Mac mini (Xcode 26.6), using the shared build folders (`~/et-ios/.build-ios-sim`, `~/et-ios/.build-mac-dev`, `~/et-ios/.spm` when in a worktree).

| Purpose | Command | Expected |
|---|---|---|
| Unit tests | `(cd ETCore && swift test)` | all pass |
| Mac build | `xcodebuild -project App/ET.xcodeproj -scheme ET-mac -configuration Debug -destination 'generic/platform=macOS' -derivedDataPath .build-mac-dev -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |
| iOS build | `xcodebuild -project App/ET.xcodeproj -scheme ET -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios-sim -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |

## Scope

**In scope**:
- `App/Mac/Sources/MenuBarView.swift` (create), `ETMacApp.swift`,
  `Fleet.swift`, `Sidebar.swift`, `SessionTerminal.swift`, `SettingsView.swift`
- `App/Sources/NetworkView.swift`, `App/Sources/AppModel.swift` (persistent
  `DebugLog` + `registerPushToken` escaping fix), `App/Sources/SessionController.swift`, `App/Sources/Copilot.swift` (draft persistence + Mac target share)
- `App/Shared/VocabularyCore.swift` or moving platform-independent parts of
  `Vocabulary.swift` so Mac shares `soundsLike` / `VocabMatcher` / `Learn`
- `App/project.yml` & `scripts/mac-release` (Sparkle 2 appcast generation —
  require EdDSA key outside git)
- `plans/README.md`

**Out of scope**: Mac App Store sandboxing, Intel `x86_64` slice, `Speaker`
(can follow separately once Mac `Copilot` lands), `Stop being a machine` CLI
uninstall (optional follow-up noted in `docs/PLAN-macos.md:170`).

## Steps

1. **Fix Mac push-suppression shutdown & iOS push JSON escaping**:
   - Port R1 #5/#7 to `Fleet.swift`: wrap member `foreground(60)` calls in
     `withTaskGroup` child tasks, add heartbeat-file fallback on error, and send
     `foreground(0)` + heartbeat clear on `didResignActiveNotification` /
     `willTerminateNotification` (bounded wait).
   - Fix `registerPushToken()` (`SessionController.swift:585-600`) to encode
     the payload via `JSONSerialization` (never string interpolation!).
2. **Add `MenuBarExtra` command center (`App/Mac/Sources/MenuBarView.swift`)**:
   - `.menuBarExtraStyle(.window)` showing a compact badge count
     (`feed.asks.count + confirms.count + review.count`).
   - Popover lists waiting `AskCard`s (**Yes / Reply / Open**), `ConfirmRow`s
     (**Confirm / Deny**), `ReviewCard`s (**Accept / Read more**), **New Agent
     (⌘T)**, and **Open E.T.**
3. **Close Mac sidebar & terminal parity**:
   - Add `tasksForYou` row and `ClosedSessions` restore UI (`mm checkpoint show`
     / `restore` shared helper) to `Sidebar.swift`.
   - Add **Open view-only** to `Sidebar.swift` context menu and pass `readOnly`
     through `SessionTerminal.swift` (disabling typing and resize requests,
     showing `"View only · Open to type"` bar).
4. **Share `Vocabulary` matching & `Copilot` with Mac (with draft persistence)**:
   - Factor pure `Vocabulary` storage / `VocabMatcher` / `Learn` chips out of
     UIKit (`UITextChecker` guarded behind `#if canImport(UIKit)`, using
     `NSSpellChecker` on macOS) and enable inside Mac `Dictation`.
   - Move the Logbook-backed `CopilotView` and state to shared UI.
     Persist `instruction` + `draft` per session in
     `ETCore` `ReplyDraft` so disconnects never lose work (`plans/002`).
5. **Network management: Revoke UI (Mac) & Relay status UI (both)**:
   - In Mac `SettingsView` -> Network, add **Revoke…** on non-self members
     (destructive confirm explaining connections close everywhere) running the
     bundled `etd revoke <name>` CLI with `ETOnboarding` / process helper.
   - Display current active relay URLs (cached in `IrohLink`) and direct vs
     relay status per member in both iOS `NetworkView` and Mac `SettingsView`.
6. **Persist iOS `DebugLog` to disk & integrate Sparkle 2 (Mac)**:
   - Rotate `DebugLog` to `Caches/et-debug.log` (capped, e.g., 2 MB) on iOS so
     crash/reconnect logs survive background kills.
   - Wire Sparkle 2 SwiftPM package in `ET-mac` (`Settings → Check for
     Updates…` + optional auto-check), referencing an EdDSA public key and
     appcast URL hosted with GitHub Releases. Update `scripts/mac-release` to
     sign the appcast **only when the local Sparkle private key exists** (never
     commit private keys).
7. **Verify and update `plans/README.md`**.

## Verification & Tests

- `(cd ETCore && swift test)` passes, including JSON-escaping tests for device
  names containing quotes, backslashes, and apostrophes.
- Both `ET-mac` and `ET` builds succeed cleanly.
- Manual Mac checks: quit/resign sends `foreground(0)`, `MenuBarExtra` badge
  updates live and answers an agent, `Open view-only` blocks typing, `Dictation`
  rewrites `soundsLike` names, `Revoke…` asks confirmation before invoking
  `etd revoke`.

## STOP conditions

- Do NOT commit any Sparkle private key, signing cert, or `SUFeedURL` pointing
  at an unowned domain. If no GitHub Pages/release appcast URL is configured
  yet, STOP before enabling `SPUStandardUpdaterController` at launch and keep
  it ready behind a documented config check.
- Never allow iOS `NetworkView` to pretend it can revoke members (only machines
  hold the authority in `etd`).
- Do not break `etd`'s bundled LaunchAgent takeover flow in `Setup.swift`.
