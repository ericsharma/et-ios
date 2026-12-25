# Plan 004: Universal Agent Plumbing (Finish `PLAN-multi-agent` M2)

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before you go to the
> next step. If something in "STOP conditions" occurs, stop and report. Do not
> improvise. When done, update the row of this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat 7affb90..HEAD -- App/Sources/Copilot.swift App/Sources/SelectMode.swift App/Sources/ReadVisit.swift App/Sources/SessionController.swift App/Sources/Speaker.swift App/AgentsUI/ App/LogbookUI/LogbookWindow.swift ETCore/Sources/ETCore/Transcript.swift`
> If any listed file changed, compare the "Current state" excerpts with the
> live code. On a mismatch, STOP.

## Status

- **Priority**: P1
- **Effort**: L
- **Risk**: MEDIUM
- **Depends on**: `#304` (release gate) and `etd` `#289` (multi-agent Logbook readers & secret redaction) for Phase B.
- **Category**: multi-agent / architecture
- **Planned at**: commit `7affb90`, 2026-12-25

## Why this matters

Home and `ReadView` already know about multiple agent profiles via
`AgentProfiles.swift`, yet the rest of the app still assumes Claude Code:

- `Copilot`, `SelectMode` transcripts, and `ReadVisit.awaitsPage` are all
  Claude-only (`~/.claude/projects/*/<sessionId>.jsonl`).
- `Agents.script` (`App/AgentsUI/Agents.swift:560-682`) still shells out with
  `jq` and `curl`, has **no** Codex or Gemini login/quota/process support,
  reads Antigravity OAuth tokens on Linux only, collapses `waiting` into `idle`,
  and drops Grok's `plan` when `SKIP_GROK_USAGE=1`.
- UI copy across `Speaker`, `Copilot`, `Views`, `AgentStrip`, and `MoveSheet`
  hardcodes `"Claude"` even for Grok or Antigravity sessions.
- `LogbookWindow` lacks agent filter chips and `AgentMark` badges.

Finishing `PLAN-multi-agent` M2 removes these seams and unifies every agent
behind `LogbookTranscript` and `etd`'s native agent APIs.

## Current state

- `App/Sources/SessionController.swift:844-847`: `copilotAgent` falls back to
  `agentProfiles()[0]` with comment *"Copilot reads Claude's transcripts only
  until PLAN-multi-agent M2."*
- `App/Sources/Copilot.swift:155, 166, 374` and
  `ETCore/Sources/ETCore/Transcript.swift:66-76, 196`: `fetchScript` searches
  only `~/.claude/projects/*/<id>.jsonl`; `Transcript.render` hardcodes
  `"Claude:\n"`.
- `App/Sources/SelectMode.swift:170-172, 223, 251-266`: transcript mode gated on
  `isClaude`.
- `App/Sources/ReadVisit.swift:40`: `awaitsPage` checks
  `agent(for: page)?.id == "claude"`.
- `App/AgentsUI/Agents.swift`: `script` (`560-682`) requires `jq`/`curl`;
  `parse` (`515-520`) collapses `waiting` into `idle`; `keepLimits` (`409-414`)
  preserves `limits`/`limitsFetched` but drops `plan`; `modelName` (`114-122`)
  formats Claude only; Antigravity (`607-614`) ignores macOS Keychain; Codex &
  Gemini are absent.
- `App/AgentsUI/AgentsViews.swift`: dead `AgentRow` (`241-294`) and unused
  `@State private var unknown` (`685`); `AgentStrip` (`642`) falls back to
  `"Claude"`; `MoveSheet` (`788`) copy says Claude only.
- `App/Sources/Speaker.swift:307, 328-329` and `App/Sources/Views.swift:706`:
  hardcoded `"Claude"` copy. `Speaker.swift:6-99` scrapes terminal output with
  heuristics (missing Codex/Gemini markers).
- `App/LogbookUI/LogbookWindow.swift:260`: prints raw
  `(entry?.agent ?? "claude").capitalized` instead of `AgentMark` +
  `AgentProfile.shortName`, with no agent filter chips.
- `App/Sources/SessionController.swift:916-932, 1050-1053`: `complete()` sends
  `chat_template_kwargs: ["enable_thinking": false]` even for `.custom`
  providers; `speech()` hardcodes `"mlx-community/Kokoro-82M-bf16"`.

## Commands you will need

Run on the Mac mini (Xcode 26.6), using the shared build folders (`~/et-ios/.build-ios-sim`, `~/et-ios/.build-mac-dev`, `~/et-ios/.spm` when in a worktree).

| Purpose | Command | Expected |
|---|---|---|
| Unit tests | `(cd ETCore && swift test)` | all pass |
| iOS build | `xcodebuild -project App/ET.xcodeproj -scheme ET -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios-sim -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |
| Mac build | `xcodebuild -project App/ET.xcodeproj -scheme ET-mac -configuration Debug -destination 'generic/platform=macOS' -derivedDataPath .build-mac-dev -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |

## Scope

**In scope**:
- Phase A (app-only, no new `etd` RPC needed):
  - `App/Sources/Copilot.swift`, `App/Sources/SelectMode.swift`,
    `App/Sources/ReadVisit.swift`, `App/Sources/SessionController.swift`,
    `App/Sources/Speaker.swift`, `App/Sources/Views.swift`
  - `ETCore/Sources/ETCore/Transcript.swift` (+ tests)
  - `App/AgentsUI/Agents.swift`, `App/AgentsUI/AgentsViews.swift`
  - `App/LogbookUI/LogbookWindow.swift`, `App/LogbookUI/LogbookPlaces.swift`
- Phase B (after `etd` `#289` lands and `Vendor/etd` is bumped):
  - Remove `Agents.script` `jq`/`curl` path once `etd` exposes unified
    account/quota/process data, plus wire any normalized multi-agent transcript
    parsing from `EtLink`.
- `plans/README.md`

**Out of scope**: writing Rust readers inside `Vendor/etd` (tracked by `#289`),
changing `etd` secret-redaction rules (`#289`), `Copilot` on Mac (Plan `007`).

## Steps

1. **Unify `Copilot`, `SelectMode`, and `awaitsPage` on `LogbookTranscript`**:
   - Parameterize `Transcript.render` with the agent display name (default
     `"Agent"` instead of `"Claude"`), with unit tests in `ETCoreTests`.
   - Switch `Copilot` (`Copilot.swift` + `SessionController.swift`) to load
     turns from `LogbookTranscript` using the session's `LogbookKey` when
     present (falling back to `fetchScript` only if Logbook lacks the key and
     the agent is Claude).
   - Switch `SelectMode` transcript loading off `isClaude` onto any session with
     a `LogbookKey` transcript (preserving screen-only fallback when paused /
     `"Do not record"`).
   - Generalize `ReadVisit.awaitsPage` to poll for any agent whose
     `AgentProfile` supports transcripts, not just `id == "claude"`.
2. **Fix `Speaker` & LLM/TTS copy + provider payloads**:
   - Replace hardcoded `"Claude"` labels/errors in `Speaker.swift`,
     `Copilot.swift`, `Views.swift:706`, `AgentStrip`, and `MoveSheet` with
     the session's `AgentProfile.shortName` (fallback `"Agent"`).
   - When `ReadView` / `LogbookTranscript` has the last assistant turn, let
     `Speaker` read from that structured text first before falling back to
     terminal screen scraping (automatically fixes Codex/Gemini read-aloud).
   - Gate `chat_template_kwargs: ["enable_thinking": false]` strictly to the
     local Mac-mini llama-server provider (not `.custom`). Allow an optional
     `ET_TTS_MODEL` override in `summary.env` before falling back to
     `"mlx-community/Kokoro-82M-bf16"`. Fix `ReadAloudSettingsView` copy to say
     *"the hub's"*.
3. **Fix `Agents.swift` bugs & clean dead code**:
   - Keep `waiting` distinct from `idle` in `Agents.parse` (`515-520`).
   - Preserve `plan` inside `Agents.keepLimits` (`409-414`).
   - Add macOS Keychain lookup for Antigravity OAuth tokens when present, plus
     clean fallback messages when `jq` is missing.
   - Delete dead `AgentRow` (`AgentsViews.swift:241-294`) and unused `unknown`
     state (`:685`).
4. **Upgrade `LogbookWindow` for multi-agent filtering**:
   - Render `AgentMark` + `AgentProfile.shortName` on `LogbookCard`,
     `LogbookTranscriptView`, and `LogbookInspector`.
   - Add agent filter chips (`All` + installed/present agents) in
     `LogbookWindow` backed by `LogbookPlaces.swift` (with unit tests if pure
     filter logic moves to `ETCore`).
5. **Phase B — Switch to `etd` `#289` multi-agent APIs (once merged & bumped)**:
   - Bump `Vendor/etd` to include `#289` (and `#307` fixture decoding if
     landed) and rebuild `EtLink`.
   - Swap `Agents.script` and Swift `Transcript.fetchScript` to `etd`'s native
     endpoints covering Claude, Codex, Gemini, Grok, and Antigravity.
6. **Verify and update `plans/README.md`**.

## Verification & Tests

- `(cd ETCore && swift test)` passes, including `Transcript.render` agent-name
  tests.
- Both `ET` (iOS Simulator) and `ET-mac` builds succeed cleanly.
- Verify on a non-Claude session (e.g., Grok or Antigravity) that: `ReadView`
  auto-opens after the first prompt, `Copilot` reads turns and labels them with
  the agent's real name, `SelectMode` offers the transcript, `Speaker` reads
  the last reply without saying *"Claude"*, and `LogbookWindow` filters by it.

## STOP conditions

- If `#289` has not merged when starting Phase B, STOP and report Phase A as
  complete (or wait for `#289` per the Board `--after` gate).
- Do not silently fake Codex/Gemini quota endpoints if no documented token/API
  exists on the machine—show `"no usage report"` cleanly instead.
- If `Vendor/etd` bump requires a separate `build-link.sh` run or causes link
  errors on iOS Simulator, STOP and report exact output.
