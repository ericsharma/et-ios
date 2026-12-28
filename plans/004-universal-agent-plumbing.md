# Plan 004: Universal Agent Plumbing (Finish `PLAN-multi-agent` M2)

> **Done 2026-12-28.** Phase B landed in Board #370: `Agents.refresh` asks
> each machine's etd for `AgentStatus` (etd 0.0.49), and `Agents.script`
> with its `jq` and `curl` is gone. A machine on an older etd says
> "update etd here".

> **Remaining work under Board #337.** Phase A and the app readers shipped
> in #309 and #326. The original baseline and steps 1–4 below are historical.
> Start Phase B at step 5 against current main. #289 supplied Logbook readers.
> #358 and [010](010-pi-read.md) own shared parsing and the Swift migration.

> Review the implementation under `App/AgentsUI` and the current EtLink
> API before step 5. Run the verification checks after migration. Update the
> index when both the daemon inventory and the client migration have landed.

## Status

- **Priority**: P1
- **Effort**: L
- **Risk**: MEDIUM
- **Depends on**: `#304` (release gate) and the native agent API in #337 for Phase B.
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
- Phase B (Board #337) replaces the account and process script once EtLink
  exposes the native inventory API. Preserve permitted transcript fallback.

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
5. **Phase B · Switch to the native agent API from #337**
   - Pin a merged revision with that API and run `scripts/build-link.sh`.
   - Replace `Agents.script` in `Agents.load` for all five existing agents.
     Decode account, plan, limits, reset times, process and session IDs, model,
     context and distinct busy, waiting and idle states. Test unavailable
     credentials, unknown usage, offline hosts and an older daemon.
   - Retain #307 contract fixtures and keep credentials out of the app.
     Leave transcript decoding to #358 and #360.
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

- If the native inventory API is absent, keep Phase B pending on #337.
- Show “no usage report” when reliable quota information is unavailable.
- If EtLink fails to build or link, record the failing command and output.
