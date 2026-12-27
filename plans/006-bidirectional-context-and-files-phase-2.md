# Plan 006: Bidirectional Context & File Flow (Files Phase 2 + URL/Text Share)

> **Board #310 remains on release hold.** Read its notes before starting.
> Keep #318 for Inbox. Preserve outbox items through staging and listing failures. Managed sessions have no terminal. Stage an editable draft only on supported targets.
> The Pi work adds no prerequisite to this plan.

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before you go to the
> next step. If something in "STOP conditions" occurs, stop and report. Do not
> improvise. When done, update the row of this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat 7affb90..HEAD -- App/FilesUI/ App/Sources/FilesView.swift App/ShareExtension/ App/ShareKit/ App/Sources/SessionController.swift App/project.yml docs/PLAN-files.md`
> Compare this baseline with current main and the Board notes. Skip completed
> work and preserve newer behavior. Stop and report unresolved conflicts.

## Status

- **Priority**: P2
- **Effort**: M–L
- **Risk**: MEDIUM
- **Depends on**: `#304` (release gate) and `etd` `#288` (streaming `upload_file` + `MAX_UPLOAD` check). Phase B also needs `etd` Files Phase 2 G1 (`Inbox`, `Done`, `NotifyFile`/`ETD_TARGET`).
- **Category**: files / share
- **Planned at**: commit `7affb90`, 2026-12-25

## Why this matters

Sending files *to* machines works well over `iroh-blobs`, but two everyday flows
are still broken or one-way:

- `ETShare` ignores web links and selected text (`public.url`,
  `public.plain-text`), so you cannot share an error snippet, GitHub issue, or
  article straight into an agent's prompt or a new Board task.
- iOS has no in-app send Cancel or progress bar (unlike Mac `FileSendViews.swift`),
  and tapping **Open** on a directory from the context menu passes a folder URL
  straight to Quick Look.
- Files Phase 2 (`docs/PLAN-files.md` §4.6) is unbuilt: agents still cannot send
  screenshots, built PDFs, recordings, or logs *back* to your phone/iPad's
  Inbox with **Save to Files**.

## Current state

- `App/project.yml:111-114`: `NSExtensionActivationRule` matches only
  `public.data` and `public.file-url`.
- `App/ShareExtension/ShareModel.swift:87-92, 248-250`: `copy` handles only
  `fileURL` and `.data`; `describe` returns raw `String(describing: error)`.
- `App/Sources/SessionController.swift:715-763, 2117-2152`: text-only `%`
  `uploadStatus`, no in-app Cancel button, failed outbox jobs skipped for the
  entire run (`shareJobsFailed`) until restart.
- `App/Sources/FilesView.swift:24` vs `App/FilesUI/SharedFilesViews.swift:47`:
  tap ignores directories, yet context menu shows `"Open"` -> `files.open(item)`
  -> Quick Look on a directory URL (`SharedFiles.swift:108-114`).
- `docs/PLAN-files.md:98-103, 166-172`: Phase 2 (G1 `etd` + G2 iOS) unbuilt.
- `App/Sources/SessionController.swift:748, 2097, 2126`: stale `"reached by ssh"`
  messages for non-direct routes.

## Commands you will need

Run on the Mac mini (Xcode 26.6), using the shared build folders (`~/et-ios/.build-ios-sim`, `~/et-ios/.build-mac-dev`, `~/et-ios/.spm` when in a worktree).

| Purpose | Command | Expected |
|---|---|---|
| Unit tests | `(cd ETCore && swift test)` | all pass, including new `SharePayloadTests` |
| iOS build | `xcodebuild -project App/ET.xcodeproj -scheme ET -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios-sim -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |
| Mac build | `xcodebuild -project App/ET.xcodeproj -scheme ET-mac -configuration Debug -destination 'generic/platform=macOS' -derivedDataPath .build-mac-dev -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |

## Scope

**In scope**:
- Phase A (app-only + `etd` `#288` streaming upload when ready):
  - `ETCore/Sources/ETCore/SharePayload.swift` (create) + tests
  - `App/project.yml` (`ETShare` activation rule), `App/ShareExtension/ShareModel.swift`, `App/ShareExtension/ShareView.swift`, `App/ShareKit/ShareStore.swift`
  - `App/FilesUI/SharedFiles.swift`, `App/FilesUI/SharedFilesViews.swift`, `App/Sources/FilesView.swift`, `App/Sources/SessionController.swift`, `App/Sources/Views.swift`
- Phase B (gated on `etd` Files Phase 2 G1 existing in `Vendor/etd`):
  - iOS `Received` section, Quick Look, Share sheet, **Save to Files**
    (`.fileExporter`), and push tap routing for `ETD_KIND=file`.
- `plans/README.md`

**Out of scope**: implementing `etd` G1 (`Inbox`/`Done`/`NotifyFile`/`ETD_TARGET`)
in Rust inside this repo; general remote filesystem browsing outside
`~/etd-downloads/` and `Inbox`.

## Steps

1. **Fix `FilesView` folder Open bug & stale error text**:
   - In `SharedFilesViews.swift:47`, hide `"Open"` on iOS when `item.isDir` (keep
     `"Reveal in Finder"` on Mac) and guard `SharedFiles.open(_:)` on iOS to
     refuse directories cleanly.
   - Replace raw `String(describing: error)` in `ShareModel.describe` (`248-250`)
     with concise user-facing messages (offline, not paired, cancelled, too
     large, relay error).
   - Clean up stale `"reached by ssh"` wording in `SessionController.swift`.
2. **Add URL & text sharing to `ETShare`**:
   - Add pure `ETCore` helper `SharePayload.format(urls:text:)` (strips ANSI /
     bracketed-paste markers via `BracketedPaste`, formats cleanly for prompts
     or Board tasks).
   - Update `ETShare` `NSExtensionActivationRule` in `App/project.yml` to also
     accept `public.url` and `public.plain-text` (keep `xcodegen` output
     unstaged unless intentionally regenerated).
   - In `ShareModel` / `ShareView`: when the payload is URL(s) or text (no
     files), offer **Send to agent** (writes as a prompt draft or typed text
     without Enter via `BoardOp.tell` or session paste, never creating junk
     files) or **New Board task** (`BoardOp.add`).
3. **Add iOS in-app send progress, Cancel, and outbox retry**:
   - Track active upload `Task` + progress (`bytesDone`, `bytesTotal`,
     `direct`/`relay`) in `SessionController`, mirroring Mac `FileSendViews.swift`.
   - Render a compact progress bar + **Cancel** button over the session / Home
     toast while sending.
   - On `FilesView`, surface queued/failed `ShareStore` outbox jobs with a
     manual **Retry** button and **Discard** swipe, instead of silently skipping
     them for the rest of the run.
4. **Adopt `et-link` streaming `upload_file` (`#288`)**:
   - Once `Vendor/etd` includes `#288`, replace buffered `Vec<u8>` upload calls
     with streaming `upload_file(path, remotePath, progress)` and surface
     client-side `MAX_UPLOAD` failures immediately.
5. **Phase B — Files Phase 2 Receiver UI (only once `etd` G1 ships)**:
   - Check `EtLink` for `inbox()` / `done(hash:)` before coding.
   - Write the phone/iPad's iroh `endpointId` into its device record JSON in
     `registerPushToken()`.
   - Add a **Received** segment/section in `FilesView` listing incoming device
     items; fetch on tap (or on push tap for `kind == "file"`), mark `Done`,
     and offer **Quick Look**, **Share**, and **Save to Files**.
6. **Verify and update `plans/README.md`**.

## Verification & Tests

- `(cd ETCore && swift test)` passes, including `SharePayloadTests`
  (bracketed-paste stripping, URL normalization, empty text rejection).
- Both `ET` (iOS Simulator) and `ET-mac` builds succeed cleanly.
- Verify on iOS: sharing a Safari URL and selected text to **E.T.** opens
  `ETShare` with **Send to agent** / **New Board task**; starting a large upload
  shows a progress bar and **Cancel** aborts cleanly; long-pressing a folder in
  Files does not open Quick Look.

## STOP conditions

- If `etd` G1 (`inbox` / `done` / `NotifyFile`) is not present in `Vendor/etd`
  when reaching Step 5, STOP after Phase A and open/link an `etd` ticket for G1
  rather than mocking server endpoints.
- Do not bypass `ShareStore.extensionLimit` (25 MiB) inside the share
  extension; iOS kills extensions that buffer large uploads in memory.
- Keep `ShareModel.close` awaiting `task?.value` before deleting temp files
  (R1 #4).
