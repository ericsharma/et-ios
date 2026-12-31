# E.T.'s checks

Seven names, one script: `scripts/check <name>`. Each is recorded by
`etd check --name <name>` on the tree it ran on, so the owner's review shows
the same names on every commit (Board #398). A build never stands in for a
test, and a test never stands in for a UI run.

```sh
scripts/check swift-tests          # one
scripts/check ios-build macos-build # several, each recorded on its own
scripts/check all                  # all seven, their output in the order below
scripts/check swift-tests -- --filter LiveTests  # focused: recorded as "swift-tests (focused)"
scripts/check list                 # the names and their scope
```

Several names: those that need no Xcode lock (`swift-tests`,
`macos-onboarding`) start at once, beside the others, which take the lock in
turn (Board #466). Each one's output is still one block, in the order asked:
live when every block before it is out, else whole once it ends. The checkout
stays held until the last one ends, and the last line says how long all of
them took.

Which names a change needs, by its files: [`.etd/checks.json`](../.etd/checks.json),
which the owner's review reads as the required checks (etd after 0.0.52;
`etd check --expected` lists them before a commit). Its `cmd` is what
`scripts/check` records for a whole suite, `scripts/check --run <name>`, the
same in every checkout.

A focused run (`<name> -- <arg>…`) is a diagnostic: it is recorded as
`<name> (focused)`, never as the suite. Its arguments: `swift test`'s for
`swift-tests` and `protocol-contract`, the parts (`ios`, `mac`) for
`ui-smoke`; the builds take none. The exit codes are etd's
(`scripts/check.sh` there, Board #397).

Nothing here signs with a real identity, publishes, uploads, or changes a
real login item or service. Releases stay `scripts/mac-release` and
`scripts/testflight`.

## What each one covers

| Name | Covers | Leaves out | Needs | Xcode lock | Takes |
|---|---|---|---|---|---|
| `swift-tests` | `swift test` of ETCore: ETCoreTests, ETOnboardingTests, AppTypesTests | EtLink, the apps, anything with a UI | Swift (Xcode or its command line tools), Vendor/etd checked out (fixtures) | no | 10 s built, 2 min cold |
| `protocol-contract` | Vendor/etd is the pin and unchanged in et-link and et-proto; etd's JSON fixtures read by the app's own types (AppTypesTests); the app's EtLink adapters (App/Shared/Iroh.swift, EtLinkTurns.swift) with the real library and the live state Home and Read build on them (Tools/EtLinkAdapterTests), on this Mac and on a simulator device made for the run; which fixtures no app test reads | etd's own side of the fixtures (etd's checks); LiveDesk's own wiring (its Logbook, connections and retries) | as `swift-tests`, and EtLink built, Xcode with an iOS Simulator runtime (else that part says it did not run) | yes | 1 min built, 4 min cold |
| `etlink-build` | `scripts/build-link.sh`: et-link built for iOS, the simulator and macOS, the XCFramework, the generated Swift API (both stamped with Vendor/etd's revision), the EtLink package's tests on this Mac; `scripts/etd-pin-test` |
 the apps | rustup with the toolchain `Vendor/etd/scripts/build-ios.sh` names, cargo, Xcode | yes | 10–25 min cold |
| `ios-build` | E.T. for iPhone and iPad, its share extension and widget, built for the iOS Simulator (Debug, unsigned) | install, launch, a device build | Xcode with the iOS Simulator SDK, EtLink built, App/Generated | yes | 1 min built, 8 min cold |
| `macos-build` | E.T. for Mac (Debug, ad-hoc signed `-`), with etd and etd-ssh built by cargo from Vendor/etd and bundled; prints the bundled etd's version and revision | launch, Release, Developer ID | Xcode, cargo, EtLink built, App/Generated | yes | 1 min built, 10 min cold |
| `macos-onboarding` | `scripts/mac-onboarding-test`: onboarding without the UI against temporary etds (hub, join, pair, ExecOn, takeover, Logbook, an older etd's update, the login item's restart between two builds of one version); before and after, that no launchd job, LaunchAgent, process or folder of a run is left | the app's UI, the real login item | mm, with the Mac's node answering at `/tmp/manymux-<uid>/manymux.sock`; cargo; Swift; python3; EtLink built | no | 3–7 min (the first time, two etd builds in target folders of its own: the pin's and another revision's) |
| `ui-smoke` | E.T. launched for real, each part on its own line: **ios-simulator** (a simulator device made for the run, then deleted: cold launch to the pairing screen, still running after 10 s, quit and launched again, no crash, screenshots) and **macos-app** (the Debug build with its own empty home: the onboarding Join screen drawn, no setup step run, nothing saved, a snapshot) | **device**: never a physical iPhone or iPad (that needs signing); the owner tries builds there | Xcode, an iOS Simulator runtime with an iPhone, python3, EtLink built, App/Generated | yes | 2 min after the builds |

`ui-smoke` builds what it launches (incrementally, in `.build-ios-sim` and
`.build-mac-dev`), so it tests the same tree; its result is still its own,
apart from `ios-build` and `macos-build`.

UI flows actually tried (Board #402): on the iOS Simulator, a cold launch to
the pairing screen, and a quit and a second launch; on the Mac, the
onboarding Join screen drawn off screen. What `ui-smoke` does not try: a
pairing, a session, Home, Read or the live controls, any tap or typing.
Home's and Read's live state is checked below the UI instead
(`protocol-contract`'s InteractionTests).
 A link from `xcrun simctl openurl` stops at
iOS's own "Open in E.T.?" prompt, so links are not tried either. Those
flows are the owner's on a device.

A page's layout without a Board (Board #406): a Debug build launched with
`--review <file.json>` (a `task` and a `changes` answer, as etd's board.json
has them) shows only that changes page; `--review-at <said|needed|stages|extra|commits>`
scrolls to a section. On the iOS Simulator: `xcrun simctl launch <device>
xyz.ericsharma.et --review <file>`, then `xcrun simctl io <device> screenshot`.
On the Mac: `E.T. --stage join --offscreen --size 393x2600 --review <file>
--snapshot <file.png>`. That draws the page; it taps nothing.


## Reading a result

The last two lines of each check are its footer, the part the Board keeps:

```
== protocol-contract: PASS · 5s · fixtures read: 8 of 10 · AppTypesTests: 41 tests, 0 skipped
   d48b3f3 · Vendor/etd afacc6a (the pin) · Xcode 26.6 (17F113)
```

- **PASS**, **FAIL (exit N)**: the check's code; a failure prints the errors above the footer.
- **NOT RUN (prerequisites missing)**, exit 3: a tool or input is missing. The `NOT RUN` lines above say each one and how to get it. It is not a pass.
- **CHECKOUT CHANGED**, exit 4: a file, the commit or Vendor/etd changed while it ran, so the result is of no one tree. Run it again.
- Skipped tests are listed and counted (`1 skipped`), so a pass with skips does not look like a full pass.
- A part or section that could not run says so: `ui-smoke`'s `NOT RUN` lines, `macos-onboarding`'s "12. An older etd: not checked (no OLD_ETD_BIN)".
- Several names: a line each at the end; the exit is the first failure, else 3 if one did not run.

- The second line names the commit (and "+ uncommitted changes"), Vendor/etd's commit and whether it is the pin, and Xcode.
- `etd-pin: of the pin`, or `etd-pin: N warnings` (`etlink-build`, `ios-build`, `macos-build`): EtLink's stamps and the bundled etd's revision against the pin (`scripts/etd-pin`). A warning is a local etd or a stale EtLink: the build is not of the pin.


Full logs: `.build-checks/<name>.log`; screenshots: `.build-checks/ui-smoke/`.

## Inputs a fresh checkout needs

- `git submodule update --init Vendor/etd`
- EtLink: `scripts/check etlink-build` (or `scripts/build-link.sh`), again after Vendor/etd moves.
- App/Generated's Info.plists: `cd App && xcodegen generate`. Without xcodegen (the Mac mini has none), a check copies them from the main checkout when its `App/project.yml` is the same.

## Locks

- **Xcode**: `protocol-contract`, `etlink-build`, `ios-build`, `macos-build` and `ui-smoke` wait for this machine's Xcode lock (`scripts/xcode-lock`, `<machine>/xcode` on the Board). `scripts/check` takes it before `etd check` starts, so the recorded time is the check's own.
- **The checkout**: every check holds it (`scripts/hold-checkout`), so etd does not move it to a newer commit while the check runs.

## Isolation

- `macos-onboarding`: every etd gets its own ETD_HOME, socket and HOME; `mm` goes to a temporary node. `scripts/onboarding-leftovers` runs before (a leftover of an earlier run stops it, with the command that removes it) and after (what this run left is removed, and the check fails: 24798ce left a launchd job that ran from the test's folder). `scripts/onboarding-leftovers-test` checks it against stand-ins for launchd.
- `ui-smoke`: the simulator device is new and deleted after; the Mac app gets `CFFIXED_USER_HOME` (its Application Support, defaults and iroh key file in a temporary folder) and `--stage join`, which runs no setup step, so no login item and no connection to the owner's machines.
- `scripts/check-test` checks `scripts/check` itself: names, footers, skips, failures, locks and records, against stand-ins.

Builds before a commit: run the checks on exactly the tree you commit (an
edit during a check gives another tree).
