# Plan 001: E.T. is ready at once, also when a machine is asleep

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before you go to the
> next step. If something in "STOP conditions" occurs, stop and report. Do not
> improvise. When done, update the row of this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat bd5d489..HEAD -- App/Sources/SessionController.swift App/Mac/Sources/Fleet.swift ETCore`
> If one of these files changed, compare the "Current state" excerpts with the
> live code. On a mismatch, STOP.

## Status

- **Priority**: P1
- **Effort**: S
- **Risk**: LOW
- **Depends on**: none. Do it before plan 002 (both change `SessionController.swift`).
- **Category**: perf
- **Planned at**: commit `bd5d489`, 2026-12-22

## Why this matters

The app closes its connection in the background, so every return to the app is
a new start. A start waits until every other machine has answered, for at most
5 seconds. A machine that is asleep never answers, so one closed laptop costs
the full 5 seconds, and typing is off during that time. Measured in trigkey's
etd log from 2026-12-19 to 2026-12-22: 36 of 74 clean iPhone connects took
4.5 s or more from "connected" to the first session list, with a cluster at
5.3 to 5.4 s. Accept and Confirm from the lock screen wait for the same moment
(`AppModel.boardHost()`).

## Current state

- `App/Sources/SessionController.swift:973-990`, the iPhone and iPad app:

  ```swift
  private func startManymux(_ host: IrohHost) async throws {
      state = .connecting("Loading machines…")
      let hostName = try await host.hostName()
      hubHostName = hostName
      await loadNetwork(host)
      hubName = network?.members.first { $0.endpointId == server.irohEndpointId }?.name ?? hostName
      // Give the network machines a moment, so the first list has them.
      connectNetworkMachines()
      for _ in 0..<25 where !mmConnecting.isEmpty {
          try? await Task.sleep(for: .milliseconds(200))
      }
      await refreshMachines()
      guard connection === host else { return }
      state = .connected
  ```

- `App/Mac/Sources/Fleet.swift:170-183`, the Mac app: the same loop in
  `start(_:)`, then `phase = .ready`.
- `mmConnecting: Set<String>` has the names of the machines that are still
  being connected. `connectNetworkMachines()` adds a name, and removes it when
  the attempt succeeds or fails. An attempt to a machine that is off takes
  much longer than 5 s.
- **Why the wait cannot simply go.** At the end of `startManymux`,
  `if let page = currentWindow, page.mm != nil { attachMm(page) }` attaches the
  session on the screen. If its machine is not connected yet, `route()` throws
  "Connecting…", and `attachMm` sets `currentWindowID = nil`: the user is
  thrown back to the Machines screen. A tapped notification
  (`Push.shared.pendingManymux`, opened by `openPendingWindow()`) has the same
  problem.
- **Why a late machine is fine.** When a machine connects later,
  `connectNetworkMachines()` calls `scheduleMmRefresh(name)` (Mac:
  `scheduleRefresh(name)`), which lists that machine again. Until then its row
  shows "Connecting…".
- `ETCore` is a Swift package with no I/O. Both apps import it. Its tests use
  Swift Testing (`import Testing`, `@Suite`, `@Test`, `#expect`); see
  `ETCore/Tests/ETCoreTests/ManymuxTests.swift`. A new file in
  `ETCore/Sources/ETCore` needs no Xcode project change.
- Comments in this code are short and say why. Match that.

## Commands you will need

Run these on the Mac mini (Xcode 26.6), in the root of the repository.

| Purpose | Command | Expected |
|---|---|---|
| Unit tests | `(cd ETCore && swift test)` | all pass (13 tests at `bd5d489`; checked) |
| iPhone build | `xcodebuild -project App/ET.xcodeproj -scheme ET -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios-sim -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |
| Mac build | `xcodebuild -project App/ET.xcodeproj -scheme ET-mac -configuration Debug -destination 'generic/platform=macOS' -derivedDataPath .build-mac-dev -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |

The advisor tried `StartWait` and its tests on a copy (14 tests pass), but did
not run the two build commands. The agent of Board #69 built both targets on
2026-12-22, for arm64. Without `ARCHS=arm64` the
iPhone build fails at the link step, because the EtLink library has only arm64
code for the simulator. The disk of the Mac mini is almost full: use these
existing build folders, do not make new ones, and do not `git add` them.

**If your folder is a git worktree** (`~/et-ios-task-N`): it has no EtLink
library, no project files that are not in git, and no build folders. Prepare it
once, before step 1 (`cp -c` makes APFS clones, which use almost no disk):

```sh
git submodule update --init Vendor/etd
test "$(git -C Vendor/etd rev-parse HEAD)" = "$(git -C ~/et-ios/Vendor/etd rev-parse HEAD)" && echo same
cp -Rc ~/et-ios/Vendor/etd/apple/EtLink/EtLinkFFI.xcframework ~/et-ios/Vendor/etd/apple/EtLink/Sources Vendor/etd/apple/EtLink/
cp -Rc ~/et-ios/Vendor/etd/target Vendor/etd/
(cd App && xcodegen generate -q)
```

If the second command does not print `same`, run `scripts/build-link.sh` in the
worktree in place of the first `cp`. In the build commands, use
`~/et-ios/.build-ios-sim`, `~/et-ios/.build-mac-dev` and `~/et-ios/.spm`. If
xcodegen changed `App/ET.xcodeproj` or `App/Generated/Info.plist`, do not commit
that. The advisor did not try these five commands.

## Scope

**In scope**: `ETCore/Sources/ETCore/StartWait.swift` (create),
`ETCore/Tests/ETCoreTests/StartWaitTests.swift` (create),
`App/Sources/SessionController.swift` (`startManymux` and one new function),
`App/Mac/Sources/Fleet.swift` (`start` and one new function),
`plans/README.md`.

**Out of scope**: `connectNetworkMachines`, `route`, `attachMm`, reconnect
delays, the 20 s wait in `AppModel.boardHost()`, `Vendor/`. Do not connect the
phone to another machine when trigkey is off: that is a separate idea.

## Git workflow

Commit on `main` and push after the commit, as the owner wants. If your session
gave you a task branch, use that. Messages in this repository are plain
sentences, for example: `Live Activity per working agent: BoardAgentAttributes, push-to-start token`.

## Steps

### Step 1: Baseline

Run the three commands above before any change.

**Verify**: the tests pass and both builds succeed. If a build fails, STOP and
report the first `error:` line.

### Step 2: The rule, with tests

Create `ETCore/Sources/ETCore/StartWait.swift`:

```swift
/// How long a start waits for machines that are still connecting, before the
/// app shows its first list. A machine that is asleep never answers, so only
/// a machine the user looks at is worth the long wait.
public enum StartWait {
    /// Seconds for a machine on the screen, or one a notification opens.
    public static let neededLimit: Double = 5
    /// Seconds for all the others: they join the list when they connect.
    public static let othersLimit: Double = 1

    public static func keepWaiting(waited: Double, connecting: Set<String>, needed: Set<String>) -> Bool {
        guard !connecting.isEmpty else { return false }
        return waited < (connecting.isDisjoint(with: needed) ? othersLimit : neededLimit)
    }
}
```

Create `StartWaitTests.swift` in the style of `ManymuxTests.swift`, with these
cases: nothing connecting → false at 0 s; only other machines connecting → true
at 0.9 s and false at 1 s; a needed machine connecting → true at 4.9 s and
false at 5 s; the needed machine is connected and another one is not → false
at 1 s.

**Verify**: `(cd ETCore && swift test)` → all pass, with the new tests.

### Step 3: The iPhone app

In `SessionController.swift`, replace the `for _ in 0..<25 …` loop in
`startManymux` with `await waitForMachines()`, and correct the comment above
it. Add next to `startManymux`:

```swift
/// Machines answer in well under a second; one that is asleep never does.
/// The session on the screen (or the one a notification opens) needs its
/// machine, or `attachMm` goes back to the Machines screen.
private func waitForMachines() async {
    var needed: Set<String> = []
    if let machine = currentWindow?.mm?.machine { needed.insert(machine) }
    if let target = Push.shared.pendingManymux { needed.insert(mmMachineName(for: target.machine)) }
    let started = Date()
    while !Task.isCancelled,
          StartWait.keepWaiting(waited: Date().timeIntervalSince(started), connecting: mmConnecting, needed: needed) {
        try? await Task.sleep(for: .milliseconds(100))
    }
}
```

Keep the `Task.isCancelled` test: after a cancel, `Task.sleep` returns at once,
and the loop would use the main thread until the limit.

**Verify**: the iPhone build succeeds, and
`grep -c '0\.\.<25' App/Sources/SessionController.swift` → `0`

### Step 4: The Mac app

In `Fleet.swift`, make the same change in `start(_:)`. There, `needed` is the
machines of the visible terminals:

```swift
let needed = Set(terminals.values.filter(\.isVisible).map(\.ref.machine))
```

A hidden terminal attaches again when it is shown (`terminal(for:)`), so it
does not need the wait.

**Verify**: the Mac build succeeds, and
`grep -c '0\.\.<25' App/Mac/Sources/Fleet.swift` → `0`

### Step 5: Commit and push

Do not release. The owner makes one build with this plan and plan 002.

## Test plan

- Unit: the `StartWait` cases of step 2.
- Real: the owner opens the app with one laptop closed. The sessions show in
  about 1 to 2 seconds, and the laptop's row says "Connecting…".
- Numbers, after some days with the new build, on trigkey: in
  `journalctl --user -u etd -o cat`, measure the time from
  `iPhone (…) connected` to the next `mm agent on this machine started`. Skip a
  connect that has another `mm agent` start in the 10 s before it. Before this
  plan: 36 of 74 were 4.5 s or more.

## Done criteria

- [ ] `(cd ETCore && swift test)` passes, with at least 4 new checks
- [ ] Both builds end with `** BUILD SUCCEEDED **`
- [ ] `grep -rn '0\.\.<25' App/Sources App/Mac/Sources` has no match
- [ ] `git status` shows no changed file outside the scope
- [ ] The row in `plans/README.md` is updated

## STOP conditions

- The code does not match the excerpts.
- `attachMm` no longer returns to the Machines screen for a machine that is not
  connected: the reason for `needed` is gone, so ask before you simplify.
- A step needs a change in an out-of-scope file.

## Maintenance notes

- After 1 s, the pages of machines that are not connected yet leave the swipe
  ring, and come back when the machine connects. If the owner sees that on slow
  mobile data, raise `othersLimit` to 2; do not add a second mechanism.
- Review point: a tap on a notification while its machine is slow must still
  open the session.
