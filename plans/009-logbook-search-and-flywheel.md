# Plan 009: Logbook Full-Text Search, Bug Fixes & Friction-to-Action Flywheel

> **Board #314 remains on release hold.** Read its notes before starting.
> Reconcile deleted keys after pruning and replace caches on archive switch. Keep the last good snapshot on partial failure. Index durable turns only and respect branch scope. #365 owns the optional writer.
> The Pi work adds no prerequisite to this plan.

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before you go to the
> next step. If something in "STOP conditions" occurs, stop and report. Do not
> improvise. When done, update the row of this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat 7affb90..HEAD -- App/LogbookUI/ App/Shared/LogbookTypes.swift App/HomeUI/ReadPage.swift App/HomeUI/ReadView.swift`
> Compare this baseline with current main and the Board notes. Skip completed
> work and preserve newer behavior. Stop and report unresolved conflicts.

## Status

- **Priority**: P2
- **Effort**: M–L
- **Risk**: LOW–MEDIUM
- **Depends on**: `#304` (release gate), Plan `003` (for task deep links), and `etd` `#286` (pagination and retention, delivered). Phase B needs a separate server search API.
- **Category**: logbook / meta / search
- **Planned at**: commit `7affb90`, 2026-12-25

## Why this matters

Logbook and Findings already surface high-value signal (friction ticks, drift,
auto-applied config proposals), but several sharp bugs and missing workflows
keep them from closing the loop:

- `ArchiveSearch` (`LogbookPlaces.swift:71-79`) filters client-side only on
  `headline`, `asked`, `said`, `title`, and `machine`—it misses `cwd`, `repo`,
  `branch`, `mmSession`, `agent`, and transcript body text.
- `LogbookFindings.done` (`45-48`) calls `Array(newValue.suffix(500))` on an
  unordered `Set` (random eviction, risking re-applying old targets), `retry`
  (`183-191`) never records `done`, `makeSame` (`281-321`) leaves `run.drift`
  stale, and `undoTargets` (`234-243`) drops Undo buttons as soon as a new
  `MetaRun` arrives.
- `LogbookTranscriptView` uses inline-only markdown (`339-342`) instead of
  `ReadView`'s full `Markdown.blocks` (no headings, lists, tables, or fenced
  code blocks with Copy).
- There is no **Export** button (Markdown/JSONL) and no one-tap **"Create Board
  task"** directly from a `LogbookFindings` card.

## Current state

- `App/LogbookUI/LogbookFindings.swift`:
  - `done` persistence (`45-48`): `Array(newValue.suffix(500))` on a `Set`.
  - `retry` (`183-191`): sends `metaDecision("applied")` without adding to
    `done`.
  - `undoTargets` (`234-243`): inspects only `run?.findings` of the latest run.
  - `makeSame` (`281-321`): writes local `syncs[drift.id]` without reloading.
  - `agent` proposal selection (`391-393, 454-456, 517-521`): targets whole
    finding instead of individual proposal.
- `App/LogbookUI/LogbookPlaces.swift:44-47, 71-79`: `ArchiveSearch` is
  metadata-only client filtering.
- `App/LogbookUI/LogbookViews.swift`:
  - `LogbookTurnView.markdown` (`339-342`) uses `.inlineOnlyPreservingWhitespace`.
  - `frictionMenu` (`152-154`) calls `loadEarlier()` once instead of setting
    `logbook.pendingTurn`.
  - `LogbookInspector` (`380`) shows `session.status` instead of
    `logbook.state(session)`.
- `App/LogbookUI/LogbookReportViews.swift:29-32, 82`: `LogbookEditSheet` omits
  new sessions absent from last report and always defaults `target` to
  `projects.first?.id`.
- `App/LogbookUI/Logbook.swift:133-137, 192-195`: `reloadOverview()` /
  `reloadSignals()` swallow errors silently.

## Commands you will need

Run on the Mac mini (Xcode 26.6), using the shared build folders (`~/et-ios/.build-ios-sim`, `~/et-ios/.build-mac-dev`, `~/et-ios/.spm` when in a worktree).

| Purpose | Command | Expected |
|---|---|---|
| Unit tests | `(cd ETCore && swift test)` | all pass, including new `LogbookExportTests` / `DoneHistoryTests` |
| iOS build | `xcodebuild -project App/ET.xcodeproj -scheme ET -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios-sim -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |
| Mac build | `xcodebuild -project App/ET.xcodeproj -scheme ET-mac -configuration Debug -destination 'generic/platform=macOS' -derivedDataPath .build-mac-dev -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |

## Scope

**In scope**:
- `ETCore/Sources/ETCore/LogbookExport.swift` (create) + tests
- `ETCore/Sources/ETCore/OrderedCap.swift` (create, or inside existing helper)
  + tests for FIFO capping replacing `Set.suffix(500)`
- `App/LogbookUI/LogbookFindings.swift`, `App/LogbookUI/LogbookPlaces.swift`,
  `App/LogbookUI/LogbookViews.swift`, `App/LogbookUI/LogbookReportViews.swift`,
  `App/LogbookUI/Logbook.swift`, `App/LogbookUI/LogbookWindow.swift`
- `App/HomeUI/ReadView.swift` (extract/share `Markdown.blocks` view if needed
  so `LogbookUI` renders identical blocks)
- `plans/README.md`

Leave daemon search, storage and `meta` scheduling to the etd repository.

## Steps

1. **Fix `LogbookFindings`, `LogbookViews`, `LogbookReportViews`, and `Logbook` bugs**:
   - Replace `done: Set<String>` + `Set.suffix(500)` with an ordered capped list
     (FIFO eviction at 500 entries) backed by a pure `ETCore` helper + unit
     test.
   - Insert into `done` inside `retry(...)` after `metaDecision("applied")`
     succeeds.
   - Reload findings after `makeSame` succeeds.
   - Target individual `agent` proposals (key by `findingId` + `proposalKey`)
     when sending from a finding with multiple proposals.
   - Update `frictionMenu` to assign `logbook.pendingTurn` so unloaded signals
     loop `loadEarlier()` until found.
   - Update `LogbookInspector` to display `logbook.state(session)` (showing
     `needs-you` accurately) and include the agent profile name.
   - Update `LogbookEditSheet` to include all live/archived sessions and
     default `target` to the session's current project.
   - Expose lightweight non-blocking error text when `reloadOverview()` or
     `reloadSignals()` fails repeatedly (instead of logging once silently).
2. **Full Markdown parity in `LogbookTranscriptView`**:
   - Share `ReadView`'s `Markdown.blocks` renderer (`CodeBlock` with Copy,
     `TableBlock`, headings, lists, blockquotes) with `LogbookTurnView` so
     archived and live transcripts render identically.
3. **Transcript Export (Markdown & JSONL)**:
   - Add pure `ETCore` `LogbookExport.markdown(session:turns:)` and
     `LogbookExport.jsonl(turns:)` (preserving user/assistant/tool summaries
     and timestamps, unit-tested).
   - Add **Export…** menu (`ShareLink` / `.fileExporter`) in
     `LogbookTranscriptView` toolbar on iOS and Mac.
4. **Persistent Undo history across `MetaRun`s**:
   - Persist recent applied `undo` records (with `runId`, `proposalKey`,
     `machine`, `path`, `base`, `content`, `appliedAt`, capped FIFO e.g. 50)
     instead of deriving `undoTargets` only from the latest `run?.findings`.
   - Show an **Earlier Applied Changes** disclosure in `LogbookAppliedSection`
     so owners can still revert after a nightly run replaces `run`.
5. **Friction-to-Action flywheel**:
   - Add a **Create Board Task…** action on `LogbookFindings` cards (and on
     selected friction turns) prefilling `NewTaskSheet` with the finding title,
     evidence summary, repo/project, and a deep link reference (Plan `003`),
     calling `BoardOp.add` without leaving Logbook.
   - Make the created task link jump straight to `TaskPage(id)` via Plan `003`.
6. **Upgrade `ArchiveSearch` (Phase A first, Phase B once the server supports full-text search)**:
   - Phase A: broaden client-side `ArchiveSearch` to match `cwd`, `repo`,
     `branch`, `mmSession`, and `agent` alongside headline/asked/said/title.
   - Phase B (once EtLink exposes paginated full-text search):
     query `etd`'s paginated/FTS search endpoint from `ArchiveSearch` with
     debounced input and snippet highlights.
7. **Verify and update `plans/README.md`**.

## Verification & Tests

- `(cd ETCore && swift test)` passes, including `OrderedCapTests` and
  `LogbookExportTests`.
- Both `ET` (iOS Simulator) and `ET-mac` builds succeed cleanly.
- Manual check: verify FIFO `done` eviction, `LogbookTranscriptView` renders
  tables/fenced code blocks with Copy, Export produces valid Markdown/JSONL,
  and **Create Board Task…** creates a linked task cleanly.

## STOP conditions

- If the server lacks FTS when reaching Step 6 Phase B, do
  NOT attempt to scan all raw transcript files from iOS over iroh; complete
  Phase A (metadata + export + flywheel) and note Phase B waits on a search endpoint.
- Do not re-enable automatic writes for proposals marked `route: "agent"`.
- Preserve `R1 #1` and `R1 #2` cursor semantics (archive-clock cursor reset on
  host switch).
