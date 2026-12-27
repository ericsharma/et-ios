# Plan: Review the changes and the checks of a delivery (Board #350)

Status: 2026-12-26. Owner's idea, highest product priority. R1–R5 BUILT (etd df6c531..751901e on main, app f6362f6..f22c24d); live after an etd release on trigkey (R6). Work split: **A** = the etd agent (etd repository), **B** = the app agent (this repository), **C** = the owner.

## 1. Goal

A delivery card says Accept or Revise, and the task page shows the agent's own words. To check the work the owner still has to find a terminal. Here the owner sees, from the card on the phone:

- the base commit and the delivered commit of the task's branch, its commits, the changed files, each file's hunks;
- the checks that ran on exactly that commit, as etd recorded them, apart from what the agent says it ran; a check that has no result on that commit is **unknown**;
- for a second delivery, by default only what changed **since my review**;
- a warning before Accept when the branch is not at the commit they looked at.

Selecting a hunk, or one line of it, quotes its path and lines into the Revise draft, so one line can be revised from the card.

Scope: tasks with a branch (`task-<id>`, Autopilot and `etd task start`). A task on main has no branch to show.

## 2. Where the data comes from

The branch is in `~/<project>` on the machine of the agent that delivered it (its slots are worktrees of that checkout and share its refs). The app has no git: the Board machine's etd runs a read-only git script there (`exec_on`, as Accept's merge does) and answers with the diff.

### 2.1 Recorded checks: `etd check`

An agent runs each check as `etd check [--name <name>] -- <command> [args…]`. etd:

1. Takes the **tree of the working state** before the command starts: a copy of the checkout's index (`git rev-parse --git-path index`), `git add -u` into that copy, then the untracked files that are not ignored (`git ls-files -o --exclude-standard --directory`), but no untracked folder with more than 200 files or 10 MB (build folders), then `git write-tree`. Through `GIT_INDEX_FILE`: the checkout's own index does not change.
2. Runs the command with no shell, its output on the terminal as usual, and keeps the last 20 lines (at most 2000 characters) of stdout and stderr.
3. Appends one JSON line to the git note of that tree, ref `refs/notes/etd-checks` (`git notes --ref=etd-checks append`; a few tries when another process holds the ref's lock):
   `{"name":"cargo test","cmd":"cargo test -p etd","code":0,"at":1766650000,"secs":42,"by":"hub/task-7","tail":"test result: ok. 12 passed"}`
   `name`: `--name`, else the command line, at most 80 characters. `cmd`: at most 500. `code`: the exit code, 128 + the signal when it was killed. `by`: the agent (`<machine>/<session>`) or `you`.
4. Exits with the command's exit code. Outside a git checkout it runs the command and records nothing (one line on stderr says so).

A commit **has** a check when the commit's tree is a tree with that note. So a check run before `git commit` counts for the commit when the commit has exactly what was checked; a commit with one more change, an amend or a rebase that changes the tree has none. Notes stay on the machine (never pushed).

The Board's rules for every agent, and the Autopilot rules, say: run each check (build, tests, lint) as `etd check -- <command>`, and commit exactly what you checked.

## 3. Wire format (etd ↔ app)

All new fields are optional with a default: an old app reads the new JSON, an old etd ignores them. Each goes into `crates/et-link/tests/fixtures/board.json` with every field (the app's AppTypesTests read it).

### 3.1 Task fields

- `status.tip` (review only): the branch's tip when it was delivered, full hash. `etd task deliver N` fills `Change::Deliver.tip` with `git rev-parse -q --verify refs/heads/task-N` in its folder; empty when there is none.
- `task.reviewed`: the tip the owner last revised: `Change::Revise.tip` if given, else the review's `status.tip`; empty: never revised.

### 3.2 Changes

```json
{"do":"accept","tip":"<hash>"}
{"do":"revise","text":"…","tip":"<hash>"}
{"do":"deliver","note":"…","tip":"<hash>"}
```

`tip` is optional everywhere. Accept with a `tip`: the merge script checks first that `refs/heads/<branch>` is that commit; if not it changes nothing and answers an error: `#7 stays in review: task-7 moved after you looked (it is at abc1234 now, you looked at def5678): look again`. Accept without `tip` (a push's Accept, an older app) merges as before.

### 3.3 Op `changes`

```json
{"op":"changes","id":7,"since":"<hash or empty>"}
```

Read-only; any caller. The task must have a branch and an agent that has it (`status.by` of a review, or the holder). The script runs in `~/<project>` on that agent's machine, without a fetch, at most 30 s. Answer:

```json
{"reply":"changes","changes":{
  "id":7,"machine":"hub","project":"etd","branch":"task-7","main":"main",
  "fork":"<hash>","from":"<hash>","tip":"<hash>",
  "delivered":"<hash>","reviewed":"<hash>","since_why":"",
  "commits":[{"id":"<hash>","at":1766650000,"subject":"fix: the build"}],
  "files":[{"path":"src/a.rs","from":"src/old.rs","added":3,"removed":1},{"path":"logo.png","added":null,"removed":null}],
  "diff":"diff --git a/src/a.rs b/src/a.rs\n…","cut":false,
  "checks":[{"commit":"<hash>","name":"cargo test","code":0,"at":1766650000,"secs":42,"by":"hub/task-7","tail":"…"}],
  "usual":["cargo test","cargo clippy"]
}}
```

- `main`: origin's main branch there (its default, else `main`, else `master`). `fork`: `git merge-base refs/remotes/origin/<main> <tip>`.
- `from`: where the diff starts: `since` when it is an ancestor of the tip, else `fork`; then `since_why` says why `since` was not used (`not on task-7 any more: it was rebased`).
- `tip`: `refs/heads/<branch>` now. `delivered`: `status.tip`. `reviewed`: `task.reviewed`.
- `commits`: `from..tip`, newest first, at most 100.
- `files`: `git diff --numstat -M from tip`, all of them; `from` only for a rename; `added`/`removed` null for a binary file.
- `diff`: `git diff --no-color --no-ext-diff --no-textconv -M -U3 from tip`, at most 512 KiB, cut at the start of a file (`cut`: true); `files` still lists every file.
- `checks`: the recorded checks (§2.1) of every commit in `fork..tip` (not only `from..tip`), so the app can say "passed on an older commit".
- `usual`: the names of the checks recorded on origin's main's last 100 commits: what this project usually runs.

`etd task changes N [--since <hash>]` prints the same: files, checks, then the diff.

## 4. The app

- **Delivery card** (Home) and the task page's **Delivered** section: a "Changes" row with `N files · +a −b` and the checks in one line (`2 passed · 1 unknown`). It opens the changes page. Accept on the card sends `tip: status.tip` when there is one.
- **Changes page**: base → delivered commit (short hashes, commit subjects), a banner when `tip` ≠ `delivered` ("task-7 moved after the delivery"), a picker **Since my review | All changes** (Since my review is the default when `task.reviewed` is set; with `since_why` it says why it shows all).
- **Checks**: one row per check name in `usual` ∪ the names in `checks`: passed / failed (exit code, tail) on this commit; **unknown** when it has no result on the tip (with "passed on abc1234" when an older commit has one). Below, apart: **The agent says**: the delivery text.
- **Files**: each file a disclosure row (`+a −b`, renamed from); open: its hunks, monospaced, red and green lines with old and new line numbers. Tap a hunk's header: its path and lines go into the Revise draft as `path:12-18` and the hunk's lines quoted (`> `). Tap a line: `path:14` and that line. Files after the cut: "Too long for the phone".
- **Revise** field at the bottom of the page, the same draft as the task page's reply (`KeptReply`), and Accept / Revise. Both send the `tip` shown. When etd answers that the branch moved, the page loads again and says so.
- A pure parser in ETCore (`UnifiedDiff`) splits `diff` into files and hunks with line numbers; the quoting lives there too, with tests.

## 5. Steps

| Step | What | Who | Status |
|---|---|---|---|
| R1 | etd: `etd check`, notes on trees; rules text | A | BUILT (etd ce8cbac, Board #354) |
| R2 | etd: `status.tip`, `task.reviewed`, `tip` on Deliver/Accept/Revise, Accept refuses a moved branch | A | BUILT (etd df6c531): a tip is hex or empty; `reviewed` keeps its value when Revise and the review have no tip |
| R3 | etd: op `changes`, `etd task changes`, fixture, PROTOCOL.md | A | BUILT (etd 751901e): every field always present; errors for a task on main, a gone branch, a machine that is off |
| R4 | app: types, `UnifiedDiff` parser + quoting, tests | B | BUILT (f6362f6, d4d6494) |
| R5 | app: changes page, card row, Since my review, moved banner, Accept/Revise with tip | B | BUILT (d4d6494, f22c24d); seen in the iPhone 17 simulator with a real diff |
| R6 | etd release with R1–R3, the Board machine runs it | C | todo |
| R7 | iPhone: a task with two revisions, each revised from the card | C | todo |

## 6. Try it

1. On Home, open the delivery's card and tap **Changes**.
2. Check the files, their hunks and the checks. A check with no result is **unknown**.
3. Tap one line. Under the quote, write what to change. Tap **Revise**.
4. On the next delivery the page opens on **Since my review**. Check that only the change you asked for is there. Then tap **Accept**.
