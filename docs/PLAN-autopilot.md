# Plan: Autopilot — idle agents take Board tasks on their own

Status: 2026-12-18. D1–D7 ACCEPTED by the owner (all as proposed). P1 + P2 BUILT in etd (fa386a8, 5f44254; nixos-config 10f8d0d with et-notify's review pushes), live after the owner deploys trigkey. P3 BUILT in the app against §4.1 (unchanged names; additions in §4.1). Work split as in [PLAN-board.md](PLAN-board.md): **A** = the etd agent (trigkey), **B** = the app agent (mac-mini), **C** = the owner.

## 1. Goal

The owner pays for Claude subscriptions on several machines, and most of each 5-hour window goes unused: agents sit idle while tasks wait on the Board. Today an agent only works when the owner types to it or taps Start.

Autopilot: etd on the hub starts agents on Board tasks by itself, while there is unused capacity, inside limits the owner set once. The owner's part shrinks to two taps on the phone: **approve** what may run on its own, and **accept or revise** what comes back.

## 2. What Sailry Harness does (github.com/sailry/sailry-harness, ARCHITECTURE.md "Agent loop", read 2026-12-18)

Sailry runs its own model loop (Go), so most of it does not apply: we run Claude Code in manymux sessions and steer it with hooks. These parts of the design do apply:

| Sailry | What it does | Ours today |
|---|---|---|
| **Durable turn queue** per session; Tab queues "a task that starts automatically after the active task settles"; held items need a tap | One agent works through a queue with no one typing | None: an agent stops at the end of each task |
| **Guidance joins at the next boundary** in batches (≤16 messages), never mid-tool | Input during a run is not lost and does not break the run | Done: `UserPromptSubmit` and `Stop` hooks deliver Board messages (PLAN-board T2) |
| **Dispatch needs a one-time approval** unless a **standing approval** matches (user, operation, project, expiry, max uses) | Recording a task never starts work; the owner grants a scope once | Start is always a manual tap (T4) |
| **Execution contract**: the execution reports progress, a question, or a **delivery for review**; a revision is a follow-up against that delivery | Work ends in something to accept, not "the agent stopped" | `etd task done -m` (no review step) |
| **Budgets**: 12 model steps read-only, 200 otherwise; a cue halfway; the last step is a text-only handoff (done, checked, remaining) | A runaway agent stops with a useful summary | None |
| **Coordinator squad**: the coordinator handles small requests and delegates scoped tasks to members in parallel; child results return to the parent, which wakes when they are done | Big tasks split into parallel work | Agents can add tasks (`--after`), but nothing runs them or wakes the parent |
| **Concurrency limits**: ≤4 programs per user, ≤8 children per root, an adaptive queue that shrinks on rate limits; interactive work first | Background work never starves the owner's own sessions | None |
| **Scheduler (WakeProvider)**: durable schedules, missed runs `skip` or `coalesce`, deduplicated pending wakes, one job per topic at a time, retry with backoff | Recurring work runs once, survives restarts | The nightly Logbook/meta runs only |
| **Worktree isolation** for executions | Parallel agents in one repo do not collide | Agents share one checkout (the Board shows who is in which repo) |

## 3. Design

### 3.1 Capacity (the signal for "idle")

etd on each machine already has what PLAN-agents reads: the login's 5-hour and weekly usage (percent, reset time) and each Claude session's state (working, needs-you, done, idle). A machine has a **free slot** when:

- its running Autopilot agents < its slot count (D3; default 1 per machine), and
- the 5-hour window has headroom: used < 80 %, and the weekly window used < 70 % (D4), and
- the owner is not typing there: no `UserPromptSubmit` from an owner session on that login in the last 10 minutes.

"Use it or lose it": when a 5-hour window resets in under 90 minutes with more than 40 % left, the dispatcher may use a second slot.

### 3.2 What may run (standing approvals, D1)

A task runs on Autopilot only if **both**:

1. It is marked `auto` (owner tap, or an agent asked and the owner approved), **or** it matches a **standing approval**: `project`, optional `for` (anyone / an agent name), `max per day`, `until` date. Example: "et-ios: anything for anyone, 6 a day, until 2027-01-05".
2. Its `after` tasks are done.

Approvals are made only from the app or `etd autopilot allow` in an owner shell, never by an agent (the Board's rule 4: a message from an agent is not approval).

### 3.3 The dispatcher (A, in etd on the hub)

Every 2 minutes, and on each Board change (Sailry's wake, deduplicated):

1. List eligible tasks, oldest first, priority tasks first (D5).
2. For each free slot, best machine first (the task's project checked out there, most headroom): **Start** as T4 does — manymux session `task-<id>`, `claude` with the task as the first prompt — plus the Autopilot rules (3.5) and a git **worktree** (`~/<repo>-task-<id>`, branch `task-<id>`) when another agent is in the same repo (D6).
3. Record it on the task: `starting for <machine>/task-<id>`, a note "Autopilot started (5h: 34 % used)". The agent's first hook makes it `doing`.

**One agent per task** (etd, 2026-12-19). Autopilot started #23 on gmktec three times, and #38 and #41 hung at Claude Code's folder-trust question with no hook. So:

- `starting` holds the task like `doing`: no other agent claims, reopens, gives or blocks it; only that agent or the owner does.
- No hook in 10 min: `blocked`, and the hub **ends that manymux session**, so it cannot wake up later beside the next agent.
- Before a task's next agent starts (Autopilot, `etd task start`, a revision), etd ends every earlier `<machine>/task-<id>` session the Board does not know to have ended, and a leftover `task-<id>` session on the target machine. One that cannot be ended stops the start.
- The hooks of an Autopilot session check the Board: a new claude process whose task is not its own (blocked or held by another agent) gets "STOP" as context, its prompts are refused, and the session ends.

A rate-limit error or a usage window over the limit pauses that machine until the reset time.

### 3.4 The loop per agent (the queue)

The `Stop` hook is our "turn settled" boundary. When an Autopilot agent stops:

- it delivered (`etd task done` or `etd task deliver`, 3.5) → the hook ends the session (`/exit`), the slot frees, the dispatcher picks the next task;
- it asked a question (`etd task add --for you`, or `block`) → the session waits, the owner gets a push; the owner's reply (Board Reply) wakes it (T4);
- neither → the hook blocks once with "finish: deliver, ask, or block", then a second stop ends it with a handoff note (Sailry's text-only last step).

An owner's own sessions get the same queue on request: **Queue** on a task gives it to an agent; its `Stop` hook hands over the next queued task instead of stopping (no 3-an-hour limit for queued tasks, D6 of PLAN-board stays for messages).

### 3.5 Rules an Autopilot agent gets (SessionStart hook)

1. Work only on task #N. New work you find → `etd task add` (not done here).
2. Never deploy, delete, publish, pay, or push to another repo's main; those become a task for you.
3. Commit on your branch (worktree) or on main when you are the only agent in the repo; push.
4. End with exactly one of: `etd task deliver N -m "<what changed, commit, how it was checked>"`, `etd task add --for you "<question>" --after N` plus `block`, or `etd task block N -m why`.
5. Budget: at 50 % of the turn budget (D2) the hook says so; at 100 % it asks for the handoff.

### 3.6 Review (new Board state)

`deliver` puts the task in **review** (new status between doing and done). The owner gets a push "#12 delivered: …" with two actions, **Accept** (→ done) and **Revise** (opens a reply; the reply goes to the same session with the delivery as context, Sailry's revision follow-up). Accept on a worktree branch merges it to main (fast-forward or the agent rebases first).

### 3.7 Coordinator (later, D7)

A task marked **split** goes to a coordinator agent: it reads the repo, adds subtasks (`--after` for order, `auto` inherited), and blocks on them. When the last subtask is done, etd wakes the coordinator (T4 wake) to check the whole and deliver. Parallel subtasks run in worktrees.

Its mechanism is BUILT in etd (Board #119, 2026-12-23), for this and for the agent the owner talks to: **child agents**. `etd agent start "<prompt>" --project P [--on M]` makes a task with a `parent` and starts it; `etd agent wait N` gives the parent its answer. An agent does this without the owner's tap (PLAN-board D3), and with no limits (the owner's decision, 2026-12-23): no standing approval, no number, no budget, no usage ceiling, also while Autopilot is off, and a child starts its own children. A child's `deliver` goes to the parent, not to the review. When the parent ends first, its children come to the owner. A parent at its prompt is woken when a child ends, and the `Stop` hook lets an Autopilot parent wait for its children. What is left of the coordinator: the **split** mark, and the rules that agent gets.

### 3.8 Scheduled routines (Board #320)

#320 owns the scheduler. #312 owns the dashboard and #319 covers task edits
and wildcard matching. [Pi evaluation #366](../plans/README.md#pi-and-agent-sessions)
uses fake workers to test recovery inside one claimed task. It cannot change
the scheduling rules, convert existing approvals or authorize model spend.

BUILT in etd (Board #320, after 0.0.52; not released): `etd autopilot every "<cron>" "<task title>" --project P [-m body] [--needs A]`, times in UTC, and `etd autopilot routine <id> on|off|remove`. At its time the routine waits for a slot that no other task takes (an idle login, or the one more before a window resets, 3.1), and only then adds its task: under the project's standing approval, and counted there. One pending at most: while the last task is not closed, the time passes. The ops (`routine_add`, `routine_set`, `routine_remove`) and the `routines` of the answer `autopilot` are in etd's `docs/PROTOCOL.md`; the app has no screen for them yet (#312). Examples: "update dependencies and run the tests" weekly per repo, "read the Logbook findings and fix the top one" nightly.

## 4. App (B)

- **Board, top: Autopilot card** — on/off, slots in use per machine ("trigkey 1/1 · gmktec 0/1 · mac-mini 1/1"), each login's 5-hour and weekly use, the next eligible task.
- **Review section** above For you: deliveries with Accept / Revise; same actions in the push (notification actions, no app open needed).
- **Task page**: an **Auto** toggle; **Queue to…** (an agent); the budget used; the worktree branch.
- **Settings → Autopilot**: standing approvals (add, expiry, per-day count, revoke), slots per machine, usage limits.
- **Widget**: "2 to review · 3 running" next to For you; the Live Activity (T6) shows running Autopilot tasks.
- Mac: the same in the Board window.

### 4.1 Protocol (Board JSON; A may change names, then update this section)

Everything travels in the existing `Request::Board` JSON (no protocol change). New fields are optional, so an older etd or app ignores them.

- `Task`: `auto: bool` (default false), `priority: bool` (default false), `branch: String` (worktree branch, empty: main), `budget: {calls, limit_calls, started}` while running.
- `Status`: new `{"state":"review","by":<who>,"at":<u64>,"delivery":<text>}` between doing and done; new `{"state":"starting","by":<who>,"since":<u64>}` between open and doing (§3.3, one agent per task).
- `Change`: `{"do":"deliver","note":…}` (agent; → review), `{"do":"accept"}` (owner; → done, merges `branch`), `{"do":"revise","text":…}` (owner; → doing, the text goes to the same session as a message with wake), `{"do":"auto","on":bool}`, `{"do":"priority","on":bool}`.
- `Op::Autopilot` → `Reply::Autopilot { on, machines: [{machine, slots, running: [task ids], five_hour: {used, resets}, weekly: {used, resets}, paused_until, why}], approvals: [Approval], next: Option<task id> }`. Usage `used` in percent, `resets` seconds since 1970.
- `Op::AutopilotSet { on: bool }`, `Op::Allow { project, for: Option<Who>, per_day, until }` → `Reply::Added { id }`, `Op::Revoke { id }`. `Approval { id, project, for, per_day, until, used_today }`. Owner only; an agent gets an error.
- Overview: `review: [Task]` (tasks in review, for the owner) and `autopilot: {on, running, free}` so the widget and the Board's header need no second call.
- Pushes (D4 of PLAN-board): a task entering review pushes "#N delivered: <first line>". et-notify payload: `"aps": {"category": "review", …}`, top-level `"kind": "board"` and `"task": N` (a number). The app shows **Accept** and **Revise** (text input) on it and sends `{"do":"accept"}` / `{"do":"revise","text":…}` without opening.

As built (etd 5f44254), additions to the above; the names above are unchanged:

- `budget` also has `limit_secs` and `claude_session` (the delivery's Claude session, for a Revise after its session ended).
- `autopilot_set` answers `autopilot` (the new state), like `Op::Autopilot`.
- Two ops the app does not send: `capacity` (each machine's etd every 5 min: `five_hour`, `weekly`, `error`, `projects` = its `~/<name>/.git` folders; an agent may send only `limited_until`, a usage limit it hit) and `budget` (`calls`, an Autopilot agent's hook every 10 tool calls).
- `machines` lists the machines that sent a usage report (a machine with no Claude login sends none). `why` says why nothing starts there now: a ceiling (`5-hour window 83 % used`, with `paused_until`), `you typed there in the last 10 min`, `no usage report in the last 20 min`; empty when a slot is free or all are in use.
- Accept of a task with a `branch`: the answer comes after the merge (`changed`, status `done`). If main has moved on, the task goes back to `doing` by the same agent with a message "rebase … and deliver again" (woken, or started again).
- Revise when the agent's session has ended (Autopilot ends it after a delivery): etd starts the session `task-<id>` again with `claude --resume <claude_session>`.
- A delivery's push also has `ETD_TASK`; every Board push about a task now carries `"task": N` (the category only on deliveries).
- `allow` takes `on`: the machines its tasks may run on (absent: any), and each approval in `approvals` has it (etd c6c4270, Board #39). Auto-marked tasks of that project keep to the same machines. et-ios needs `on: ["mac-mini"]`: Linux machines cannot build it.
- Machine abilities (Board #118): each machine's etd probes its abilities once an hour (`os`, `cpu`, `cores`, `memory_mb`, `xcode`, `ios_simulator`, `gpu: [{name, memory_mb}]`, `docker`, `podman`, `nix`, `checked`) and sends them in `Op::Capacity` (`abilities`), also from machines with no Claude login (`error: "no Claude login"`, `slots: 0`). `Task` and `NewTask` add optional `needs: [String]` (`etd task add "…" --needs xcode`); the dispatcher starts a task only on a machine that has all of them. `MachineView` adds optional `abilities` and `abilities_text` (one-line summary, shown by `etd machines` and the app's Autopilot page). `Reply::Autopilot` adds optional `next_why` (e.g. `"no machine has xcode"`).
- Owner-only changes from a shell wait for the app (etd 079d3cd, Board #41). An agent could unset `CLAUDECODE` and be the owner (D1). The owner-only changes are `autopilot_set`, `allow`, `revoke`, `start`, `tell` with `wake: true`, and `accept`, `revise`, `auto`, `priority`. From the app (a device over iroh): as before. From a shell (local socket or another machine): answer `{"reply":"pending","id":N,"what":"<what> (from a shell on <machine>)"}`, and a push "Confirm: <what>?" with `"aps": {"category": "confirm", …}`, `"kind": "board"`, `"confirm": N` (a number) and, when the change is about a task, `"task": N`. The app shows **Confirm** and **Deny** and sends op `{"op":"confirm","id":N,"yes":true|false}`: Confirm answers with the change's own answer (`changed`, `started`, `told`, `autopilot`, `added`, `ok`); Deny answers `ok`; an unknown, answered or expired `id` is an error. Only a device may send `confirm`. No answer in 10 minutes: nothing happens. The overview adds `confirms: [{id, what, asked}]` (owner only; absent when none), so the Board can show the waiting changes with the same two buttons when the push was missed. The shell polls op `{"op":"pending","id":N}` (the app does not need it). etd sets `ETD_CONFIRM=N` and `ETD_CATEGORY=confirm` for the push command; et-notify must add `"confirm": int(ETD_CONFIRM)` to the payload. App: BUILT 2026-12-21 (bb707a2, Board #52): push category `confirm` with Confirm / Deny (a failure comes back as a notification), a "To confirm" section above To review with Deny / Confirm buttons and swipes, and waiting confirms count as for you (widget, ⋯ badge, Mac sidebar). Each confirm can have `text` (etd 40441d7, Board #237), the whole text when `what` cuts it: the row and the Home card show `what` in full and `text` above Confirm and Deny, and a message or note with `shell` (etd dffd535, Board #236) shows "a shell on <machine>, not confirmed" in place of `you` (Board #299); a task with `shell` (etd 82991f5, Board #300) shows it on its page (Board #303).
- Child agents (etd, Board #119): `Task` adds optional `parent: {by, task, ended}` (`by`: the agent that started it; `task`: the task it was doing, absent if none; `ended`: its session ended first, so the child is the owner's). `{"op":"show"}` adds `children: [{id, title, state}]` (absent when none; `state` is the status in one word). A delivered child has the status `review`, but the overview's `review` lists it only when `parent.ended`. App: a child stands below its parent's task on the Board, and the task page shows the parent and the children.

## 5. Decisions (ACCEPTED 2026-12-18)

| # | Decision | Proposed |
|---|---|---|
| D1 | What may run on its own? | Only tasks marked Auto or matched by a standing approval the owner made; nothing by default |
| D2 | Turn budget per Autopilot task | 2 hours wall time and 150 tool calls, cue at half, handoff at the end |
| D3 | Slots | 1 per machine with a Claude login; a second only in the "use it or lose it" case |
| D4 | Usage ceilings | Start nothing above 80 % of the 5-hour window or 70 % of the weekly window |
| D5 | Order | Priority flag first, then oldest; tasks for a named agent wait for that agent |
| D6 | Parallel work in one repo | A git worktree and branch per task when another agent is in the repo; merged on Accept |
| D7 | Coordinator and routines | After phases P1–P4 work for a week |

## 6. Phases

| # | Work | Who | Time | Status |
|---|---|---|---|---|
| P0 | Owner accepts or changes D1–D7 | C | 5 min | DONE 2026-12-18: all accepted as proposed |
| P1 | etd: capacity per machine (usage + slots + owner activity) in the Board's `Agent` records; `review` status and `etd task deliver`; Autopilot rules in the hook; `Stop` hook ending/blocking as in 3.4; budgets | A | 1½ days | BUILT 2026-12-18 (Board #27; etd fa386a8 + 5f44254): `capacity.rs` reports usage + repositories; `review`, `deliver`, Accept/Revise; rules at SessionStart; PostToolUse budget; Stop loop; live after the trigkey deploy |
| P2 | etd: standing approvals (`etd autopilot allow/list/revoke`, Board ops), the dispatcher (3.3) with worktrees, pause on limits; tests with a fake clock | A | 1½ days | BUILT 2026-12-18 (Board #28; same commits): `etd autopilot [on\|off\|allow\|revoke]`, dispatcher every 2 min and after changes, worktrees, merge on Accept, ceilings and hit limits pause; et-proto tests with a fake clock, an end-to-end test (start → deliver → Accept → merge) |
| P3 | App: Autopilot card, Review section with Accept/Revise, Auto toggle, standing approvals screen, push actions; Mac Board window | B | 1½ days | BUILT 2026-12-18 (et-ios), hidden until etd answers `autopilot`: Board → Autopilot card (machines, usage, next) → page with the on/off switch, machines, standing approvals (Allow a project…, swipe to revoke); To review section (swipe Accept); task page: delivery, Accept / Revise, Autopilot and Priority switches, branch; push category `review` with Accept / Revise actions; widget shows the review count. iPhone and Mac. Ships with the first etd that has P1 |
| P4 | Owner turns it on for one project (et-ios) for 3 days, reviews deliveries from the phone | C | 3 days | todo |
| P5 | Queue for the owner's own agents (3.4), coordinator (3.7; its child agents are built, Board #119). Scheduled routines are built (3.8, Board #320) | A, B | 2 days | todo |

## 7. Risks

- **Quality**: unattended work can be wrong. The review gate (3.6) and the per-day count limit it; nothing reaches main in a shared repo without Accept.
- **Cost**: Autopilot spends the same subscription the owner uses. The ceilings (D4) keep headroom for the owner's own work; "use it or lose it" only spends what would expire.
- **Collisions**: two agents in one repo. Worktrees (D6) and the Board's "who is in this repo" check.
- **Safety**: an agent could treat another agent's message as approval. Rule 2 (3.5) and the Board's rule 4; approvals only from owner surfaces.
