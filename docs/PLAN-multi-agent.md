# Plan: Multi-agent — E.T. for every terminal AI agent, not only Claude Code

> **Implementation update, 2026-12-26.** The five existing readers, Read pages
> and hook work shipped in #289, #309, #326 and #327. #337 owns account
> reporting. Follow the [current plan index](../plans/README.md#pi-and-agent-sessions)
> for shared parsing (#358), terminal Pi (#359–360), live actions (#361–362)
> and the separate optional RPC mode (#363–364). These supersede overlapping
> work below. D9 still excludes an ACP rewrite. Preserve the interactive
> terminal for the existing CLIs and terminal Pi. The numbers in the early
> protocol sketches below are historical. Append variants against current code.

Status: 2026-10-30. D1–D9 ACCEPTED (owner). M0 started (A: trigkey, B: mac-mini installs done); M0 part 2 DONE for Grok Build and Antigravity CLI (Codex and Gemini wait for login). M1 DONE: the apps use etd 653013a (`Vendor/etd`) for the profiles and the installed agents; the Swift stub is deleted. M1 step 3 (the phone test) waits for the owner.

Follows [PLAN-agents.md](PLAN-agents.md) (AG1 built: the **Agents page** with each machine's Claude login, usage limits and running Claude agents; AG2: the same data from etd, a proposal) and [PLAN-logbook.md](PLAN-logbook.md) (D5: "Claude Code only, behind a `Reader` trait so Codex / Gemini come later"). Work split as in that plan: **A** = the trigkey Claude session (etd, et-proto, et-link), **B** = the Mac agent (apps, builds), **C** = the owner (tests).

## 1. Goal

E.T. works for "any tmux user" (SPEC §1). It must also work for any **agent** user. A person who runs Gemini CLI on one machine, Codex on another and Claude Code on a third gets the same E.T.:

| Where | What the user does | Result |
|---|---|---|
| **+** (new session) | Picks a machine, then an agent from the list of agents **installed on that machine** | The agent starts in a manymux session and opens, with its own key set |
| Machines list | Looks at the list | Each agent session has the agent's mark and a live state: busy, idle, **needs you**, finished (not read) |
| Push | Leaves the app | "Gemini on gmktec needs you: allow `rm -rf build`?" is a different push from "Codex on trigkey finished" |
| Select mode, Copilot, Speaker | Same gestures as in a Claude session today | The agent's own transcript and last reply, for every supported agent |
| Logbook | Opens a project | Sessions of all agents in one project; one report across all agents |
| **Agents page** (AG1, exists) | Looks at what works | A new **What works** section: per machine and per agent, installed, transcript, live state, alerts. A missing part shows how to turn it on. Running agents of every vendor, not only Claude |

### 1.1 Principles (the app's ethos, applied to agents)

1. **The terminal stays the agent's UI.** E.T. does not rebuild each agent's chat. It adds native help around the terminal, as control mode does for tmux (SPEC §2).
2. **One agent = one profile.** Code never compares a command with `"claude"`. Every Claude-only place today reads the session's profile.
3. **Show what works, honestly.** An agent that has no live state shows no state. It does not guess and it does not show a wrong "idle".
4. **Never change a user's config silently** (as "never create a session silently", SPEC §2.1). E.T. shows the exact hook lines with Copy, or a "Set up" button that shows the change before it writes.
5. **Same gestures for every agent.** Two-finger swipe, key wheel, mic, select mode, Send to session: no agent-specific gestures.
6. **No vendor logos.** A one-letter mark on a Catppuccin accent color. It keeps the app's look and avoids trademark use.
7. **The owner's setup is the first real user, not the design.** Built-in profiles cover the common agents. A user can add an agent with a file, with no app release.

## 2. Facts that decide the design

### 2.1 Checked in the code (2026-10-29)

| Fact | Where | Effect |
|---|---|---|
| The Agents page (AG1) runs a shell script with `jq` + `curl` on each machine; Claude only; it also shows `waiting` as idle | `App/AgentsUI/Agents.swift:288`, PLAN-agents §3 | Extend this page, do not add a second one. AG2 (etd does it) and this plan's `Request::Agents` are **one** request |
| Claude detection is a string test on command, name and title | et-ios `SessionController.swift:1143` (`preset(for:)` → `.claude`) | One function to replace with "which profile matches" |
| Claude-only behavior hangs on that preset: key set, bracketed paste for multi-line text, `@path` dictation, select mode transcript, Overview sparkle | `KeyRow.swift`, `SessionController.swift:1506`, `VocabMatcher.swift:78`, `SelectMode.swift:170`, `Overview.swift:96` | Each reads a profile field instead |
| Speaker finds Claude's reply by its `⏺` marker on screen | `Speaker.swift` (`ClaudeReply`) | Reply marker is a profile field; with a transcript, use the transcript |
| Select mode and Copilot **guess** the transcript with a shell script over `~/.claude/projects` | `ETCore/Transcript.swift:57` | Replace with the Logbook's exact transcript (etd knows it), for every agent |
| **+** offers Shell / Claude / Command | `MachinesView.swift:151` | Becomes Shell / installed agents / Command |
| AI prompts say "Claude Code" | `Copilot.swift:8`, `KeyRow.swift:531` | Agent name goes into the prompt |
| Logbook wire format is already agent-aware: `LogMeta.agent` | et-proto `logbook.rs:15` | **No protocol break** for the Logbook list |
| etd has `trait Reader { agent(), live(), resumed() }`, one impl: `Claude` | etd `logbook/claude.rs:29` | Add one `Reader` per agent |
| `Reader::live()` finds Claude from `~/.claude/sessions/<pid>.json` (pid, session id, cwd, status) | `claude.rs` | Other agents have no pid file (check in M0): they need another way to find "this process writes this file" |
| Capture tails append-only JSONL by byte offset | `logbook/capture.rs`, PLAN-logbook §4.1 | An agent that rewrites one JSON file needs a converter on the source machine (D4) |
| Watcher command is set by `ETD_WATCHER_COMMAND`, default `claude -p` | PLAN-logbook §4.3 | A different agent can write the report (D7) |
| Claude's `waiting` (a question to the owner) becomes `idle` | etd `claude.rs:164` | Keep `waiting` as **needs you** (D5) |
| Postcard has no field names: a new field in an existing struct breaks installed apps | PLAN-logbook D6 (the `NetworkInfo` lesson) | New data only in **new** `Request` / `Response` variants, appended (next: 33) |

### 2.2 From the web, NOT checked (M0 checks each on a real install)

| Agent | Transcript | Live state / hooks | Headless | Source |
|---|---|---|---|---|
| Codex CLI (OpenAI) | `~/.codex/sessions/YYYY/MM/DD/rollout-<time>-<uuid>.jsonl`, append-only JSONL, first line `session_meta` with `cwd` | Hooks (SessionStart, UserPromptSubmit, PreToolUse, PostToolUse, Stop) behind `codex_hooks = true`; older `notify` key | `codex exec` | third-party blogs |
| Gemini CLI (Google) | `~/.gemini/tmp/<project hash>/chats/`; JSONL in new versions, one `session-*.json` in old ones; deleted after 30 days by default | Hooks incl. `Notification` (matcher may be `ToolPermission`); `GEMINI_SESSION_ID` in hook env | `gemini -p` | geminicli.com docs |
| Grok Build (xAI) | **Checked (M0 part 2):** `~/.grok/sessions/<url-encoded cwd>/<id>/updates.jsonl`, append-only JSONL | **Checked:** own state file `events.jsonl`; Claude-format hooks | `grok -p … --output-format json` | M0 part 2 |
| Antigravity CLI (Google) | **Checked (M0 part 2):** `~/.gemini/antigravity-cli/brain/<id>/.system_generated/logs/transcript.jsonl`, append-only JSONL | **Checked:** no state file; own hook format, no "needs you" event | `agy -p … --output-format json` | M0 part 2 |
| All three + Claude | — | Agent Client Protocol (ACP): Gemini native, Claude and Codex through Zed adapters, Grok native | — | agentclientprotocol.com |

## 3. Decisions

| # | Question | Proposal |
|---|---|---|
| D1 | Agents in v1 | **ACCEPTED (owner):** built-in profiles for Claude Code, Codex, Gemini CLI, Grok Build. Any other command works as today ("Command"), and a user profile file can add more (M5). |
| D2 | Where agent knowledge lives | **ACCEPTED (owner): in Rust** (et-link), one `AgentProfile` table shared by etd and both apps. The apps get data, not code. A machine can add or override profiles in `~/.config/etd/agents.toml`. |
| D3 | Who parses transcripts | **ACCEPTED (owner): Rust, one parser per agent** in et-link, to one `Turn` shape (prompt, reply text, tool calls). etd's watcher digests, the Mac app and iOS use the same parser. `ETCore/Transcript.swift` then only renders. The archive keeps raw bytes (PLAN-logbook D9). |
| D4 | Agents that rewrite a JSON file (old Gemini) | **ACCEPTED (owner):** the source `Reader` turns each new message into one synthetic JSONL line, so the archive stays append-only. If M0 shows current Gemini writes JSONL, drop this. |
| D5 | Live state | **ACCEPTED (owner): four states**: `busy`, `idle`, `needs-you`, `gone`. Source per agent, best first: (1) the agent's own state file (Claude), (2) hooks that call `etd hook <agent> <event>` (exact, also gives the question text), (3) the transcript's last event. No screen scraping. No state = no state shown (§1.1 rule 3). |
| D6 | Hook set-up | **ACCEPTED (owner):** `etd agents setup <agent>` prints the lines to add; the app's Agents screen shows them with Copy. An explicit "Set up" button shows the change, then writes it with a backup. Never automatic. |
| D7 | Who writes the Logbook report | **ACCEPTED (owner):** a setting on the archive, shown in the app ("Report written by"). Default: the first installed of Claude, Codex, Gemini, Grok. Each profile has its headless command. |
| D8 | Look | **ACCEPTED (owner):** one-letter mark on a Catppuccin Mocha accent: Claude **C** peach, Codex **X** green, Gemini **G** blue, Grok **K** mauve, user profiles **letter** on overlay. No vendor logos. |
| D9 | ACP (a protocol for driving an agent without its TUI) | **ACCEPTED (owner): not in v1.** It would replace the terminal with a native chat (against rule 1). Later, maybe as an optional "Chat" view for one session. |

## 4. Design

### 4.1 The profile (et-link, `agents.rs`)

```rust
#[derive(uniffi::Record)] pub struct AgentProfile {
    pub id: String,                 // "gemini"
    pub name: String,               // "Gemini CLI"
    pub mark: String,               // "G"
    pub accent: String,             // Catppuccin name: "blue"
    pub launch: Vec<String>,        // ["gemini"]
    pub processes: Vec<String>,     // exe names that mean "this agent runs": ["gemini", "node …gemini"]
    pub version_args: Vec<String>,  // ["--version"]
    pub keys: Vec<String>,          // key wheel set: ["esc", "⇧tab", "1", "2", "3", "↑", "↓", "enter", "^C"]
    pub multiline: String,          // "bracketed-paste" | "line-by-line"
    pub mention: Option<String>,    // "@": dictation "at <file>" → "@path"
    pub reply_marker: Option<String>, // screen fallback for Speaker: "⏺"
    pub headless: Vec<String>,      // ["gemini", "-p"]: watcher, digests
}
#[derive(uniffi::Record)] pub struct AgentOnMachine {
    pub id: String,
    pub version: Option<String>,    // None = not installed
    pub transcript: bool,           // a Reader exists and found its files
    pub state: String,              // "own" | "hooks" | "transcript" | "none"
    pub alerts: bool,               // needs-you reaches etd (state "own" or "hooks")
    pub setup_hint: Option<String>, // what to do for a missing part
}
pub fn agent_profiles() -> Vec<AgentProfile>;                        // built-ins
async fn agents(&self) -> Result<Vec<AgentOnMachine>, LinkError>;   // RemoteHost: Request::Agents (33)
fn parse_turns(agent: String, lines: Vec<String>) -> Vec<Turn>;     // D3
```

- `Request::Agents` (33) is **AG2, made multi-vendor**: one answer per machine with the installed agents (`Vec<AgentOnMachine>`), the running agents of every vendor, the machine's extra profiles from `agents.toml`, and AG1's Claude login + usage (other vendors' logins and limits: later, only where the vendor has an API). `Agents.refresh` moves from the script to it; the views stay. An old etd does not answer: the app then shows built-ins with "update etd for details", the same as the Logbook archive check.
- Session → profile: etd already knows each agent process under each manymux session (Logbook capture). Add `Request::SessionAgents` (42: 34–39 are PLAN-logbook-v2, 40 `Connect` and 41 `LanBookmarks` are [PLAN-lan](PLAN-lan.md), on etd main since d190a56; append after them, never before) → `[(mm session, agent id, state, question)]`. Fallback for an old etd: match `MmSession.command` against `processes`.

### 4.2 Screens

**New session (+)** — only what is installed on the chosen machine; versions show it is real:

```
New session on gmktec
  ○ Shell
  AGENTS
  ● (C) Claude Code     2.1.4
  ○ (G) Gemini CLI      0.12.0
  ○ (X) Codex           0.50.1
    Grok Build is not on gmktec
  ○ Command…
  Name (optional) [            ]
                         [Start]
```

**Machines row** — the mark replaces nothing; it goes before the title. State words, not only colors:

```
(G) fix login redirect                    gemini · 2 m · NEEDS YOU
(X) migrate store to sqlite               codex · busy ···
(C) PLAN-agents review                    claude · idle · ● new reply
    bash                                  shell · 14 m
```

- **needs you** = red, same red as the bell. **new reply** = blue dot (finished, not opened since). Both clear when the session is shown for 1 s.
- Sort option "Needs you first" (off by default).

**Agents page (AG1), new section "What works"** — answers "what works where". The running-agents list above it shows every vendor, each with its mark:

```
Agents                 trigkey     gmktec     mac-mini
(C) Claude Code        ✓ ✓ ✓       ✓ ✓ ✓      ✓ ✓ ✓
(X) Codex              ✓ ✓ ·       —          ✓ ✓ ·
(G) Gemini CLI         ✓ ✓ ·       ✓ ✓ ·      —
(K) Grok Build         —           —          ✓ · ·
                       installed · transcript · alerts
Tap a "·": what is missing and how to turn it on (Copy).
```

**Session page** — the header shows the mark next to the title. Key wheel set, bracketed paste and `@path` dictation follow the profile. Long-press ⋯ still changes the key set (remembered per session: machine and name, Board #197).

**Logbook** — filter chips at the top (All · Claude · Codex · Gemini · Grok, only agents that have sessions). Each session shows its mark. Report cards mix agents: "Codex on trigkey migrates the store; Claude on mac-mini updates the app."

**Logbook settings** — "Report written by: (C) Claude Code ▾" (D7), with the agents installed on the archive.

**Push** — title says the agent, machine and what it wants:
- needs you: "Gemini on gmktec needs you" / body: the question or the tool to allow.
- finished: "Codex on trigkey finished" / body: first line of the last reply.
- This also does SPEC §9 "separate needs input vs finished notifications".

### 4.3 etd

- `logbook/<agent>.rs`: one `Reader` per agent (`codex.rs`, `gemini.rs`, `grok.rs`), each a copy of the `claude.rs` shape.
- Find "process → transcript" for agents with no pid file, best first: (1) the file the process has open (`/proc/<pid>/fd` on Linux, `lsof -p` on macOS), (2) the newest transcript with the same `cwd`, written after the process started. M0 shows which works per agent.
- `etd hook <agent> <event>`: reads the hook's JSON on stdin and sends it to the local etd socket. etd keeps the last state per session, sends **needs you** / **finished** to `et-notify`, and answers `SessionAgents`.
- `etd agents` (CLI): the same table as the app's Agents screen. `etd agents setup <agent>`: the hook lines (D6).

## 5. Work

Times are for the agent that runs the step. ✅ = owner can see it work.

### Phase M0 — checks (A, ~2 h)

1. Install Codex, Gemini CLI and Grok Build on trigkey (nix or npm, user profile only) and on mac-mini (B). Log in to each (owner, C, ~10 min).
2. For each agent, run one short session in manymux and record: process name and tree, transcript path and format (JSONL or JSON, append-only or not), whether the process keeps the file open, how `/clear` and resume change the file, the terminal title it sets, the hook events and the exact JSON they get, the headless command, and the keys its TUI needs.
3. Replace §2.2 with a checked table. Change D4 and D5 if the facts say so.

**M0 results, part 1 (2026-10-29, A, trigkey, no login yet):**

| Check | Result | Effect on the design |
|---|---|---|
| Install | npm: Codex `@openai/codex` **0.166.0**, Gemini `@google/gemini-cli` **0.66.0**. Grok Build is not on npm; nixpkgs `grok-build` **0.2.11** (homepage x.ai/cli, binaries `grok` and `agent`). nixpkgs is far behind for the others (codex 0.92.0, gemini-cli 0.25.2). M0 install: `~/.local/share/agents-m0` (not in nixos-config). | Check facts on the npm versions. Version detection must handle npm, nix and other installs. |
| Codex storage | 0.166 has `codex migrate-rollouts` ("legacy local sessions to paginated thread history"), features `sqlite` (removed, on), `local_thread_store_compression` (in development), `background_paginated_rollout_migration` (in development). | The web facts (one append-only `rollout-*.jsonl` per session) may be **old**. D4 may need a Codex converter. Check after login. |
| Codex hooks | `codex features list`: `hooks` **stable, on**. | D5 source (2) works for Codex. |
| Codex sessions | `codex agents` (sessions on a "shared local app-server daemon"), `resume`, `fork`, `queue` (a message for an existing session), `archive`. | The app-server may give status and transcript without file reads: check it as a Codex `Reader` source. |
| Gemini headless | `-p`, `-o json|stream-json`, `--acp`, `--resume latest|<n>`, `--session-id <uuid>`, `--list-sessions`, `--approval-mode`. | `headless` = `gemini -p … -o json`. `--session-id` lets etd know the id when E.T. starts the session. |
| Grok headless | `grok -p` / `grok agent`, `--output-format`, `-r <session id>`, `-c` (continue for cwd), `sessions list|search`, `export` (Markdown), `import`. | `headless` = `grok -p`. `grok export` is a fallback transcript source. |
| Grok reads Claude's files | `grok inspect`: loads `~/.claude/CLAUDE.md`, permissions from `~/.claude/settings.local.json`, and all 26 Claude skills. Its flags name the Claude Code equivalents (`--allow` = `--allowedTools`). | Grok may accept Claude-format hooks: check. A Grok profile can reuse much of Claude's. |
| Logins (headless) | `codex login --device-auth`, `grok login --device-auth`, Gemini: login screen on first `gemini` run (or `GEMINI_API_KEY`). | Owner (C) logs in once per machine. The Agents page can show "not logged in" with the command. |

**M0 results, mac-mini (2026-10-29, B, no login yet):**

| Check | Result | Effect on the design |
|---|---|---|
| Install | All in `~/.local/share/agents-m0` (user profile, no nix-darwin change). Node 22.23.3 from nixpkgs (`node` link; the mini had no Node). npm: Codex **0.166.0**, Gemini **0.66.0**. Grok: nixpkgs here has `grok-build` **1.0.50**, not 0.2.11. trigkey's 0.2.11 is xAI's binary from `storage.googleapis.com/grok-build-public-artifacts/cli/grok-0.2.11-linux-x86_64`. On the mini: the same bucket's `grok-0.2.11-macos-aarch64`, built with `grok-build.nix` (`grok-result` link). `grok --version` = `grok 0.2.11 (3247ce8f833)`. | The npm installs need Node on PATH: a manymux command needs `env PATH=…` or a wrapper (as for `claude`, 2026-10-23). |
| Grok updates itself | The first run downloads **1.0.70** to `~/.grok/downloads/grok-1.0.70-macos-aarch64` and links `~/.grok/bin/grok` to it (`~/.grok/version.json`). The nix 0.2.11 stays in place. | A pinned Grok does not stay pinned. Version detection must ask the binary that runs, and `processes` must match `~/.grok/bin/grok` too. |
| Process tree, Codex (`mm new -d -n m0-codex env PATH=… codex`) | `63742 1 mm daemon --no-notify` → `74610 63742 …/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex`. No Node process stays: the native binary is the session leader's process. | `processes` = exe name `codex`. |
| Process tree, Gemini | `74625 63742 node …/agents-m0/bin/gemini` → `74645 74625 node --max-old-space-size=8192 …/agents-m0/bin/gemini` (it starts itself again with a bigger heap). | `processes` must match `node … gemini`, at two levels. The child is the one that works. |
| Process tree, Grok | `74640 63742 grok` (argv0 only, no path). | `processes` = exe name `grok`; the path is not in the command line. |
| Files, Codex | `~/.codex`: `config.toml`, `version.json`, `installation_id`, SQLite stores `state_5`, `logs_2`, `memories_1`, `queue_1`, `goals_1` (WAL), `skills/.system`, `tmp/`. No `sessions/` before login. | Supports part 1: Codex keeps state in SQLite. Check the transcript after login. |
| Files, Gemini | `~/.gemini`: `state.json` (+ `.bak`), `projects.json`, `installation_id`, `history/tmp`, `tmp/`. `--version` alone wrote two `projects.json.*.tmp` files. | No chats before login. |
| Files, Grok | `~/.grok`: `config.toml`, `version.json`, `agent_id`, `README.md`, `docs/`, `skills/`, `completions/`, `logs/`, `sessions/session_search.sqlite`, `bin/`, `downloads/`. | Sessions are in SQLite (search index); check the transcript after login. |

**M0 results, part 2: Grok Build and Antigravity CLI (2026-10-30, A, trigkey, logged in):**

Method: one session of each in an isolated tmux (`-S <socket>`, no `$TMUX`), in `~/.local/share/agents-m0/m0-grok` and `m0-agy`. Each run: a `date` command, a file write (permission prompt), a bracketed paste of three lines, an `@hel` mention, `/clear`, exit, then a headless resume. Logging hooks in the scratch folders only (`.grok/hooks/m0.json`, `.agents/hooks.json`). Versions: Grok **1.0.70**, agy **1.4.10**, both from nixos-config.

Correction to part 1: trigkey's `grok-build` is **not** from nixpkgs. It is the local package `nixos-config/pkgs/grok-build.nix` (xAI's binary), now 1.0.70 on trigkey, gmktec and (after its switch) the mini. nixos-config turns off agy's self-update (`AGY_CLI_DISABLE_AUTO_UPDATE`). On trigkey, Grok 1.0.70 made no `~/.grok/bin` (no self-update seen).

| Check | Grok Build 1.0.70 | Antigravity CLI 1.4.10 |
|---|---|---|
| Process | One process, `grok` (argv0, no path), child of the pane shell. | One process, `agy` (the nix wrapper `exec`s with argv0 `agy`). |
| Process → session | `~/.grok/active_sessions.json`: rows `{session_id, pid, pid_start, cwd, opened_at}`, as Claude's `sessions/<pid>.json`. `/clear` **adds** a row for the same pid; the old row stays until exit. Exit removes the pid's rows. Use the newest `opened_at` for a pid. | No pid file. The process keeps `presence/<id>.lock` **open** for the current conversation only (`/clear` moves it to the new id). The lock files stay after exit: the test is the open fd (`/proc/<pid>/fd` on Linux, `lsof -p` on macOS), not the file. `cache/last_conversations.json` = cwd → last id. |
| Transcript | `~/.grok/sessions/<url-encoded cwd>/<id>/updates.jsonl`: JSONL, append-only, one ACP `session/update` per line (`user_message_chunk`, `agent_message_chunk`, `tool_call`, `tool_call_update`, `turn_completed`, `hook_execution`). The docs call it "the authoritative conversation log". Also `chat_history.jsonl` (raw model messages), `summary.json` (title, counts, model). The process does **not** keep it open. | `~/.gemini/antigravity-cli/brain/<id>/.system_generated/logs/transcript.jsonl` (+ `transcript_full.jsonl`, same steps): JSONL, one line per step (`USER_INPUT`, `PLANNER_RESPONSE` with `tool_calls` and tokens, `GENERIC` tool result), written when the step is `DONE`. Append-only. Also one SQLite db per conversation (`conversations/<id>.db`, open). |
| `/clear` | New session id, new folder. Old folder stays. | New conversation id. Old one stays. |
| Resume | `grok -r <id>` appends to the same `updates.jsonl` (28 → 37 lines). | `agy --conversation <id>` appends to the same `transcript.jsonl` (6 → 9 lines, first 6 unchanged). |
| Title (terminal) | Sets it: `<title> - grok`; working: `⠼ - Waiting for response… - grok`; permission prompt: **`⚠ Action Required - … - grok`**. Session title in `summary.json` (`generated_title`, `title_is_manual`). | Sets **no** terminal title (the pane kept tmux's default). Conversation title is in its db. |
| Live state | **Own state file:** `<session>/events.jsonl` (append-only): `turn_started`, `phase_changed` (`waiting_for_model`, `streaming_text`, `tool_execution`, **`permission_prompt`**), `permission_requested` / `permission_resolved`, `turn_ended`. | **No state file.** Its log (`log/cli-<time>.log`, the process's stdout/stderr) has `Surfacing tool confirmation: "WriteFile" at step 2` and `Responding to tool confirmation: convID=<id>, stepIdx=2, approved=true`. A debug log, not an API. |
| Hooks | Claude format and Claude payload keys (`hook_event_name`, `session_id`, `transcript_path`, `tool_name`, …) next to Grok's camelCase ones. Grok also **runs the hooks in `~/.claude/settings.json`** (on by default; `[compat.claude] hooks = false` turns it off). Events seen: `SessionStart` (`source: new`), `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Notification` (**`notificationType: permission_prompt`**), `Stop` (`end_turn`, `shutdown`), `SessionEnd` (`shutdown`). Project hooks need folder trust (`--trust`). | Own format: `~/.gemini/config/hooks.json` (shared with the other Antigravity apps) or `<project>/.agents/hooks.json`, `{"<name>": {"<Event>": [...]}}`. Events: `SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation`, `PostInvocation`, `Stop`. camelCase payload: `conversationId`, `transcriptPath`, `workspacePaths`, `toolCall`, `stepIdx`. **No notification event.** `PreToolUse` fires **before** the permission prompt, so a hook cannot tell "needs you" from "tool runs". |
| Permission prompt keys | Menu 1–4; a digit picks **and** confirms. Tab, Ctrl+O (always approve), Ctrl+C, Esc. | Menu 1–2 (file) or 1–4 (command); a digit picks and confirms. ↑/↓, Enter, Tab (amend), Esc (cancel). |
| Other keys | Shift+Tab mode, Alt+Enter newline, Ctrl+X shortcuts. | `?` shortcuts. Shift+Tab not checked. |
| Multi-line | Bracketed paste: three lines in the composer, Enter sends. | Same. |
| Mention | `@hel` opens a file picker (`hello.txt`). | Same (`hello.txt  File  <path>`). |
| Reply marker | None: the reply is indented text. Tool lines start with `◆`. | None: indented text. Tool lines start with `●`. |
| Headless | `grok -p "<prompt>" --output-format json` → `{text, stopReason, sessionId, usage, total_cost_usd, …}`. ~2 s. | `agy -p "<prompt>" --output-format json` → `{conversation_id, status, response, duration_seconds, num_turns, usage}`. **Slow:** 87 s, 3 turns for "reply ok" (resumed). |
| First run | A "Help improve Grok" opt-in banner (data retention, off by default). Left for the owner. | A folder trust prompt (written to `settings.json` `trustedWorkspaces`). |

Effect on the design:

1. **D4:** neither needs a converter. Both write append-only JSONL. The capture tails it by byte offset as for Claude.
2. **Grok `Reader`:** a near copy of Claude's. `live()` reads `active_sessions.json` (pid → id, newest row per pid); the transcript path comes from the cwd and the id. State is **`own`**: the last `phase_changed` in `events.jsonl` (`permission_prompt` = **needs you**, `turn_ended` = idle). Hooks are a second source, and Claude-format hook lines work for both agents.
3. **agy `Reader`:** `live()` finds the conversation from the open `presence/<id>.lock`. Busy/idle from the transcript (a `USER_INPUT` with no later `PLANNER_RESPONSE` without `tool_calls` = busy). **Needs you** has no clean source: the choice is the debug log lines or nothing. Proposal: state = `transcript` (busy/idle only), no alerts, and the hint says so (§1.1 rule 3). Reading the log can come later if the owner wants it.
4. **Key sets (DONE in etd 653013a, with 5):** both need **4** (a fourth menu choice); Claude's set stops at 3. Grok: Claude's set + `4`. agy: Claude's set + `4` + `tab` (amend), and `⇧tab` only if a later check finds a use.
5. **Profiles:** `reply_marker` stays empty for both (Speaker uses the transcript). `headless` = `grok -p … --output-format json` and `agy -p … --output-format json`; agy is too slow for the watcher (D7): keep Claude or Grok for reports.

### Phase M1 — profiles, + and the session look (A ~½ day, B ~1 day)

1. A: `AgentProfile` table + `agent_profiles()`, `Request::Agents` (33) = AG2 + installed agents with versions, `etd agents`. **Installed agents DONE 2026-10-29** (etd f98347b, not released or deployed): `agent_profiles()`, `RemoteHost.agents() -> [AgentOnMachine]` as above; the answer is JSON (`Response::Agents { json }`), so AG2 fields (running agents, Claude login + usage) come later with no protocol break. On trigkey `etd agents` finds Claude 2.1.312, Codex 0.166.0, Gemini 0.66.0, Grok 0.2.11. B: bump `Vendor/etd` to f98347b (or later) and replace the stub. **B DONE 2026-10-30:** `Vendor/etd` is at 653013a, `AgentProfilesStub.swift` is deleted, and `IrohHost.agents()` (`Iroh.swift`) calls `RemoteHost.agents()`. An etd older than f98347b does not know `Request::Agents`; then the old `command -v` script gives the rows (on 2026-10-30 all machines had etd 0.0.12). The agy and Grok logins, quotas and running sessions on the Agents page still come from the Agents script.
2. B: replace `preset(for:)` with a profile lookup; key sets, multi-line paste, `@path`, Overview mark, prompts from the profile. **+** sheet with installed agents. Mark on rows and tabs.
   **B DONE (2026-10-29), on a stub.** `App/Shared/AgentProfilesStub.swift` has the §4.1 names (`AgentProfile`, `AgentOnMachine`, `agentProfiles()`, `IrohHost.agents()`). `agents()` runs `command -v <agent>` and `<agent> --version` through `IrohHost.run`, as AG1 does. When et-link has the API, the stub stops compiling (redeclarations): delete it and map `host.agents()` in `Iroh.swift`. `App/Shared/AgentProfiles.swift` stays: `AgentProfile.matching(…)` (program, command, name or title; the same rule as the old Claude test), the accent colors and `AgentMark`.
   - iOS: `KeyPreset` is "shell" or a profile id (saved choices "claude" still load). `preset(for:)` falls back to `agent(for:)`. Multi-line paste reads `multiline`, `@path` dictation reads `mention` (`VocabMatcher.correct(_:mention:)`), the compose sheet and Tighten read the profile, Copilot prompts use the agent's name. Select mode's transcript stays Claude only until M2.
   - Key sets come from the profile (etd 653013a): Grok = Claude's set + `4`; agy = Claude's set + `4` + `tab`. `4` types the digit only (a digit picks and confirms); `tab` sends a tab. Codex and Gemini CLI keep Claude's set until their M0 check.
   - Speaker: Grok and agy have no reply marker. The reply is indented text, and `◆` (Grok) and `●` (agy) lines start a new block. Speaker does not look for `⏺`. Grok's `╭ … ╰` input box at the bottom is cut off as Claude's two rules are.
   - mac-mini: `grok` 1.0.70 and `agy` 1.4.10 come from nixos-config (`/run/current-system/sw/bin`). No M0 link shadows them (`~/.local/share/agents-m0/bin` has only codex and gemini and is not on PATH).
   - **+** (iOS and Mac, shared `SpawnChoices`): Shell, the agents on the chosen machine with their versions, "X is not on <machine>", Command….
   - Mark: iOS Machines rows, tabs, iPad sidebar, session header, Overview; Mac sidebar rows and tabs.
   - Agents page: a **What works** section (installed · transcript · alerts per machine; tap a cell for the hint and Copy). Running agents stay Claude only until `Request::Agents`.
   - **Antigravity CLI** (`agy`, owner's ask 2026-10-29, not in D1): a fifth built-in, mark **A** on teal. The Agents script also reads agy's login (`~/.gemini/antigravity-cli/antigravity-oauth-token`: `id_token_email`) and its quota: POST `cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary` with agy's own token and a `User-Agent: antigravity/…` header (without it: 403), body `{"project": <cache/default_project_id.txt>}`. Answer: groups "Gemini Models" and "Claude and GPT models", buckets `gemini-5h`, `gemini-weekly`, `3p-5h`, `3p-weekly` with `remainingFraction` and `resetTime`. This is the call agy's `/usage` makes; it is **not** an official API. E.T. never refreshes agy's token: a 401 shows "open agy here to renew it". Running `agy` processes (`pgrep -x agy`, `MM_SESSION`) show on the Agents page and over the terminal, with no state (§1.1 rule 3). On macOS agy keeps its login in the Keychain: E.T. does not read it yet (owner to decide).
   - **Grok Build** on the Agents page too (owner's ask 2026-10-29): login from `~/.grok/auth.json` (first entry: `email`, `key`), its one **weekly** pool from GET `cli-chat-proxy.grok.com/v1/billing?format=credits` (headers `Authorization: Bearer <key>`, `x-xai-token-auth: xai-grok-cli`; answer `config.currentPeriod.type` = `USAGE_PERIOD_TYPE_WEEKLY`, `config.creditUsagePercent`, `config.billingPeriodEnd`), the tier from GET `…/v1/settings` (`subscription_tier_display`), and its sessions from `~/.grok/active_sessions.json` (`pid`, `session_id`, `cwd`) + `MM_SESSION`. Found in the pi-grok-cli package (0.9.4), not an official API. Grok has no 5-hour window. E.T. never refreshes Grok's token (401: "open grok here to renew it").
   - Usage API: each login is asked from one machine only; after "rate limited" that login waits 5 minutes; a failed or skipped ask keeps the last limits, shown "As of <time>".
   - Checked: both apps build; matching and version parsing (12 cases, then 17 with agy); on the headless Mac, the Agents page with What works, and a Claude session started with `claude` from the Mac app (mark on its tab and row). On 2026-10-29 no machine had Codex or Gemini on PATH (the M0 installs are in `~/.local/share/agents-m0`), so + shows "is not on" for them.
3. ✅ From the phone: + → gmktec → Gemini CLI. The session opens with Gemini's key set and its mark in the list.

### Phase M2 — transcripts (A ~1½ days, B ~1 day)

1. A: `parse_turns` per agent in et-link (port `Transcript.parse`), fixture tests per agent version. `Reader` for Codex, Gemini, Grok. Logbook captures them.
2. B: select mode, Copilot and Speaker take the transcript from the Logbook (exact), with the screen as fallback. Delete the guessing script in `Transcript.swift`.
3. ✅ Select mode in a Codex session shows the whole transcript; Logbook shows a live Gemini session.

### Phase M3 — live state and needs-you (A ~1 day, B ~½ day)

1. A: `etd hook`, state per session, `SessionAgents` (42), Claude's `waiting` → needs-you, pushes with agent + machine + question.
2. B: state words and dots on rows, "Needs you first" sort, the Agents page's What works section with set-up hints and Copy.
3. ✅ A Gemini permission prompt on gmktec gives "Gemini on gmktec needs you" on the locked phone; the tap opens that session.

#### Notes for M3 from p2pmux (read 2026-12-17)

[p2pmux](https://github.com/pelazas/p2pmux) (MIT, Rust, iroh) already ships this for Claude, Cursor and opencode. Read at `a710723`; paths are under `src/`. Take the design, and code with attribution if it fits. The rest of p2pmux (shared layout, coordinator failover, pairing codes) does not apply to etd.

- **The hook never hurts the agent** (`agent_notify.rs`). `etd hook` runs on the agent's critical path (`UserPromptSubmit` blocks the prompt; tool hooks fire on every call). Every failure is a silent exit 0, with one small write under a 2 s timeout and no waiting for a reader. A hook that errors gets disabled by the user.
- **Claude events → state** (`agent_notify.rs:109`): `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `SubagentStop` → working; `Notification` → needs you; `Stop` → done; `SessionEnd` → idle. No "error" from Claude: a failed tool call mid-turn is normal, and showing it red would be wrong.
- **A `Stop` that ends on a question is needs-you, not done** (`agent_notify.rs:223`). Rule: the last non-blank line of `last_assistant_message` ends in `?`. A question earlier in the text does not count. Without it, a plain prose question shows green and reads as safe to ignore. Use the question as the push text.
- **Drop Claude's generic placeholder text** for `Notification`. It says nothing about what is asked, so it makes no push (`GENERIC_PENDING`).
- **"Unknown", never "idle", when no hook has reported** (`agent_detect.rs:940`). p2pmux first guessed working/done from output silence, and dropped that: silence looks the same while thinking, while waiting on a permission prompt, and when finished.
- **Stale states die** (`agent_detect.rs:19`). No hook fires when an agent is killed. A pushed state is dropped once the pane has been back at its shell prompt for 20 s. For etd: the session's foreground process is the shell again.
- **Agents outside a session** (`agent_status.rs`). The hook writes one small file per agent PID in a private per-user directory. It is read only for a PID that is still running, and a sweep deletes the rest after 30 s. No listener has to be running when the hook fires.
- **Never report the prompt or the tool.** They reach the hook only to decide the state.
- **Setup is strict** (`agent_setup.rs`, `p2pmux setup` / `doctor`). An unknown `--status` value is refused, not folded to idle, so a typo in a hook registration shows up instead of quietly blanking rows. A `doctor` that says which agents are wired fits the Agents page's "What works" section.

### Phase M4 — Logbook across agents (A ~½ day, B ~½ day)

1. A: digests read `Turn`s for every agent; watcher command from the chosen profile (D7).
2. B: filter chips, marks, "Report written by".
3. ✅ One project card holds a Codex session on trigkey and a Claude session on mac-mini.

### Phase M5 — user profiles + iOS parity (A ~½ day, B ~1 day)

1. A: `~/.config/etd/agents.toml` (add or override a profile); `Request::Agents` sends them.
2. B: iOS / iPad screens for all of the above. TestFlight.
3. ✅ Add `aider` in `agents.toml` on gmktec; it shows in **+** with its mark, no app release.

Total: A ~4½ days, B ~4 days, C ~1 h of tests.

## 6. Tests (owner, C)

1. On one machine, start one session of each installed agent from **+**. Each opens with the right key set and mark.
2. Make Gemini and Codex each ask for a permission while the app is closed. Two different "needs you" pushes arrive; each tap opens the right session.
3. Let a Codex task finish while you look at another session: its row gets the blue dot; showing it clears the dot.
4. Refresh the Logbook report with "Report written by" set to Gemini: the report is made, and it groups a Claude and a Codex session on one goal into one project.
5. Remove the hooks of one agent: its alerts column on the Agents page shows "·" with the set-up hint, and no wrong state shows on its rows.

## 7. Risks

| Risk | Effect | Mitigation |
|---|---|---|
| Agent CLIs change transcript formats often (fast release cycles) | Parse errors, empty views | Raw bytes on the archive (re-parse later); fixture per seen version; parser errors show "Can't read this <agent> version (<version>)", not an empty view |
| An agent keeps no file open and has no pid file | Wrong transcript for a session | Match by `cwd` + start time only when exactly one file fits; else mark the session "transcript: unsure" and do not capture |
| Gemini deletes chats after 30 days | Archive keeps them, the source does not | Fine: the archive is the record. Doc it on the Agents screen |
| Hook set-up writes to user configs | A broken config breaks the agent | Never automatic (D6); backup + show the change; `etd agents setup --undo` |
| Headless report on another vendor's account | Cost or limits on that account | The setting names the agent; show which account the report uses before the first run |
| Transcripts of more vendors on the archive | More secrets in one place | Same as PLAN-logbook §7: mode 0600, members only, Do not record |
| Old apps or old etd in the network | New requests get no answer | Only new variants (33, 34); the app shows "update etd on <machine> for agent details" — and names the machine and its version (lesson from 2026-10-29: the MacBook Air ran etd 0.0.2) |
