# Working on E.T.

For everyone who changes this repository, people and agents. Building: [README.md](README.md#build). The checks: [docs/CHECKS.md](docs/CHECKS.md). What the app does: [docs/GUIDE.md](docs/GUIDE.md). E.T. builds etd from its submodule `Vendor/etd`, and etd has a guide of its own: [etd's AGENTS.md](https://github.com/ericsharma/etd/blob/main/AGENTS.md). A change in both goes by both.

The plan and the state of the work are on the Board (`etd board`).

## Before a substantial change

Substantial: more than one file of behavior, a type of etd's JSON, a check, Vendor/etd, or anything the owner taps.

1. **Read the open tasks of both projects**, with their notes, what each comes after (`after #N` in `etd task show N`) and what is held for a release ("blocked: Held until …"). Held work stays held: `etd task reopen` is the owner's.

   ```sh
   etd task list --project et-ios
   etd task list --project etd
   ```

2. **Look for the same work on another branch**, and for the files you will touch:

   ```sh
   git fetch origin && git branch -r --no-merged origin/main
   ```

   For a delivered or running task, `etd task changes N` shows its diff.
3. **Look for what is there already**, the shared parts first: the request in etd's [PROTOCOL.md](https://github.com/ericsharma/etd/blob/main/docs/PROTOCOL.md#requests), its fixture in `Vendor/etd/crates/et-link/tests/fixtures`, the EtLink call (`Vendor/etd/apple/EtLink/Sources/EtLink/et_link.swift`, once built), the app's type in `App/Shared`, the state in `ETCore`. Does the pinned etd have it (`git ls-tree HEAD Vendor/etd`)? If etd lacks it, that is an etd task first.
4. **Claim the task and write down the plan** (`etd task claim N`, `etd task note N -m "…"`): the files, what is reused, what an older etd shows, the checks you will run.
5. **Another agent works in this folder?** `etd slot take` gives you a checkout of your own, with its builds.

**One fix, one place.** When your work needs a fix that another task has, wait for it or take over its commit, and say so on both tasks.

## Where a change goes

| What | Owner | Not there |
|---|---|---|
| What a transcript's lines say, the protocol, the Board's rules | etd, in Rust (`et-transcript`, `et-proto`) | Swift |
| etd's answers as the app's types | the EtLink boundary: `App/Shared/Iroh.swift`, `EtLinkTurns.swift` (EtLink's generated types), `BoardTypes.swift`, `LogbookTypes.swift` (etd's JSON) | Rules of their own |
| What a tap does, what a page shows and in which order, retries, ranks | `ETCore` (a Swift package: no UI, no EtLink binary, tested by `swift-tests`) | Views |
| Views, windows, gestures | `App` (`App/Mac` for the Mac only) | Logic that a test needs |
| The Mac's setup of etd (the bundled CLI, the login item) | `ETCore/Sources/ETOnboarding` | Views |

**No second implementation.** The Swift types of etd's JSON are the one copy that stays: the shared fixtures hold both sides to it. Any other duplicate is temporary. Say in the code and on the task why it is there, what replaces it, and which task removes it. `ee99eca` added 461 lines of transcript parsers in Swift (`AgentTranscripts.swift`) for four agents; `aa1b176` removed 444 of them a day later, when etd's reader came through EtLink, and had to compare both on etd's fixtures first.

## Compatibility

- The phone talks to the etd that each machine runs, older or newer than the pin. A new field is optional with a default; an unknown word shows as unknown, never as a known state. Say in the UI which etd a feature needs ("etd 0.0.52 or newer").
- E.T. for Mac bundles the etd of the pin, and EtLink is built from it: `scripts/etd-pin` says when a part is of another revision.
- A new type or field of etd's JSON comes with its fixture in etd, and the app's test of that fixture (`ETCore/Tests/AppTypesTests`, `Tools/EtLinkAdapterTests`) in the commit that moves the pin.

## Pinned and generated parts

| Part | In git | After a change |
|---|---|---|
| `Vendor/etd` (submodule, the pin) | the commit only | `git submodule update --init Vendor/etd`. A bump is its own commit, `deps: Vendor/etd v0.0.N (abc1234)`. A release needs the newest etd tag (`scripts/check-etd`). |
| EtLink (`EtLinkFFI.xcframework`, `et_link.swift` in `Vendor/etd/apple/EtLink`) | no | `scripts/check etlink-build` (or `scripts/build-link.sh`), again after the pin moves |
| `App/Generated/Info*.plist` | no | `cd App && xcodegen generate`. Without xcodegen a check copies them from the main checkout when `App/project.yml` is the same. |
| `App/ET.xcodeproj/project.pbxproj` | yes, as xcodegen writes it | A new file in `App`: `xcodegen generate`, or by hand next to a sibling file, then `plutil -lint` |
| `ETCore/Tests/AppTypesTests`, `Tools/EtLinkAdapterTests/Sources/AppShared` | links to `App` files | A new shared file that a test needs gets its link |

`git status` is clean after a build: nothing generated is committed by mistake, and `.build-*/` is ignored.

## Locks

- **Xcode**: one agent at a time on a machine (`<machine>/xcode` on the Board). `scripts/check` takes it for the names that need it. Run any other `xcodebuild` or `simctl` as `etd lock run xcode -- <command>`, and see who holds it with `etd lock list`.
- **The checkout**: a check holds it (`scripts/hold-checkout`), so etd does not move it to a newer commit meanwhile.

## Commits

One Board task is one outcome. Keep it together, and split a large one into commits that each build and have their tests: the ETCore state with its tests, then the views. The etd part is a commit in etd first; the app's commit moves the pin to it. The subject says what is different now and names the task: `feat: Find (⌘F) in the page, the terminal, Copilot and select mode, on iOS and Mac (Board #311)`.

On main, with an `etd slot take` checkout: `git fetch origin && git rebase origin/main && git push origin HEAD:main`.

## Tests

- Logic goes into `ETCore` with a test there. A type of etd's JSON is read from etd's own fixture, never from a copy. The adapters of EtLink's types run with the real library in `Tools/EtLinkAdapterTests`.
- **A defect found after its delivery** gets a test that fails without the fix, every time. You have seen it fail.
- **A UI result is not a build.** `ui-smoke` tries only a launch. For a change of what the owner sees or taps, say what you tried, where (simulator and its model, the Mac, a window width) and how (a screenshot in `.build-checks/`, the steps), apart from the checks. A flow you did not try is named as untried. A physical iPhone or iPad is the owner's.

## Checks

Run the [named checks](docs/CHECKS.md) on the final state, then commit exactly that. A result belongs to a tree: after one more edit of yours, run them again. A rebase that brings only others' commits, none of which changes a file that you changed, keeps your results: push, and say in the delivery which tree they ran on and onto which commit you rebased (the review shows them as of an earlier commit; et-ios has no CI, so the next check on main is the first to see the two together). One that changes a file of yours too, or moves Vendor/etd: run them again. Several commits pushed together: the whole checks on the last one; each earlier one builds. To see that a fix works, a focused run of the failing test is enough; the whole check runs once more on the tree you commit.

```sh
scripts/check all
scripts/check swift-tests ios-build macos-build
```

Which ones a change needs is in [`.etd/checks.json`](.etd/checks.json), by its files. With an etd after 0.0.52, `etd check --expected` lists them and how each stands on this state. After a change of `scripts/check`, also `etd check --name check-test -- scripts/check-test`. A focused run (`scripts/check swift-tests -- --filter LiveTests`) is recorded as `swift-tests (focused)` and does not stand for the suite. Is the commit what was checked?

```sh
git notes --ref etd-checks show 'HEAD^{tree}'
```

## The delivery

On main: push, then `etd task done N -m "…"`. Implemented, checked, tried in the UI, accepted, merged and released are six things: say only the ones that are true. A release (`scripts/mac-release`, `scripts/testflight`) is the owner's decision.

With an etd after 0.0.52, say the parts that the owner must not miss in options too (`--commit`, `--base`, `--depends`, `--ran`, `--skipped`, `--compat`, `--risk`, `--focus`; `etd task help`): the review shows them beside what etd finds. Up to 0.0.52, write them in the text, in this order:

```text
<commit> on main (tree <tree>), from <the commit before the first>.
Depends on: Vendor/etd <short> (<version>); the etd that the feature needs on a machine.
What: <what the owner can do now, in a few lines>.
Checks on that tree: <name>: <result>, … on <machine>.
UI tried: <flow>, on <simulator and model | the Mac>, <evidence>.
Not tried: <flows and devices: a physical iPhone or iPad, an older etd, …>.
Skipped: <tests or checks that did not run, and why>.
Compatibility: <what an older etd or app shows>.
Risk: <what could break, and where it would show>.
Look at: <the part to review first>.
```

By example (#402):

```text
c12c895 on main (tree feabd04), from bcb5b85.
Depends on: Vendor/etd afacc6a (0.0.52), unchanged.
What: Tools/EtLinkAdapterTests runs the app's own EtLink adapters (Iroh.swift,
EtLinkTurns.swift) with the real library, on this Mac and on the iOS Simulator.
Checks on that tree: all seven PASS on mac-mini (protocol-contract: AppTypesTests 41,
adapters 24 on macOS and on iOS 26.5, iPhone 17 Pro).
UI tried: a cold launch to the pairing screen, a quit and a second launch (iOS Simulator);
the Mac's onboarding Join screen, off screen.
Not tried: Home, Read, the live controls, a pairing, links; any physical device.
Skipped: reusing #395 and #396's transitions (Pi is frozen); LiveDesk's own wiring.
Compatibility: no change of the pin or of what an etd sees.
Risk: withhold() moved from LiveDesk to ETCore; Iroh.swift's conversions are internal now.
Look at: the known issues that the suite counts instead of hiding.
```

Write what you did not check or try as plainly as what you did. A check that is missing is found at review; one that is claimed is found after the release.
