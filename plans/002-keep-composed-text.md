# Plan 002: A composed message is sent, or it stays on the screen

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before you go to the
> next step. If something in "STOP conditions" occurs, stop and report. Do not
> improvise. When done, update the row of this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat bd5d489..HEAD -- App/Sources/SessionController.swift App/Sources/KeyRow.swift App/Sources/Views.swift App/Sources/Copilot.swift`
> Plan 001 changes `startManymux` in `SessionController.swift`; that is
> expected. If other parts changed, compare the "Current state" excerpts with
> the live code. On a mismatch, STOP.

## Status

- **Priority**: P1
- **Effort**: S
- **Risk**: LOW
- **Depends on**: plans/001-start-without-sleeping-machines.md (same file; do 001 first)
- **Category**: bug (data loss)
- **Planned at**: commit `bd5d489`, 2026-12-22

## Why this matters

The compose sheet is where the owner writes or dictates long messages to an
agent. If the connection is gone at the moment of Send, the text goes nowhere:
the sheet closes, and only the debug log says "Input dropped". The app closes
the connection each time it goes to the background, so this can happen after
every look at another app. After this plan, text that was not sent stays in the
sheet, and the sheet says so.

## Current state

- `App/Sources/SessionController.swift:672-682`: with no connection,
  `link.input` is nil (`closeConnection()` releases every page, and
  `releaseMm` sets `input = nil`), so the bytes are dropped:

  ```swift
  func send(_ bytes: [UInt8], to page: WindowPage) {
      // Anything typed after dictation means the dictated text is no
      // longer at the end of the input line, so Edit can't take it back.
      page.terminal.dismissDictationPrompt()
      guard let link = page.mm, !page.readOnly else { return }
      guard let input = link.input else {
          log.add("Input dropped: \(page.name) not attached")
          return
      }
      input.yield(bytes)
  }
  ```

- `SessionController.swift:892-901`: `sendComposed(_:to:pressEnter:)` builds the
  bytes and ends with `send(bytes, to: page)`. It returns nothing.
- `App/Sources/KeyRow.swift:552-556`, in `ComposeSheet`:

  ```swift
  private func send(pressEnter: Bool) {
      tightenTask?.cancel()
      session.sendComposed(text, to: page, pressEnter: pressEnter)
      dismiss()
  }
  ```

- `App/Sources/Copilot.swift:343-346`: the "Send to …" button calls
  `sendComposed`, plays the success haptic, and sets
  `session.copilotMode = false`, also when nothing was sent.
- `App/Sources/Views.swift:611-614`: the sheet hangs on `terminalArea`:

  ```swift
  .sheet(item: $session.composeRequest) { request in
      ComposeSheet(session: session, page: request.page, text: request.text,
                   dictated: request.dictated ? request.text : nil)
  }
  ```

  `terminalArea` is used in three different branches of the `switch
  session.state` in `stateContent` (`Views.swift:534-553`). SwiftUI treats each
  branch as another view. So when the state goes from `.connected` to
  `.connecting`, the view with the sheet is replaced, and the text in the
  sheet's `@State` is lost. This follows from SwiftUI's identity rules; the
  advisor did not see it on a phone.
- The body of `SessionView` (`Views.swift:211-303`) already carries other sheets
  on a view that stays, for example `.sheet(isPresented: $session.showNewWindow)`.
- `session.flash(_:)` shows a short notice. `session.state` is observable;
  `page.mm` is not (`@ObservationIgnored`), so views cannot watch `link.input`.

## Commands you will need

Run these on the Mac mini, in the root of the repository.

| Purpose | Command | Expected |
|---|---|---|
| Unit tests | `(cd ETCore && swift test)` | all pass |
| iPhone build | `xcodebuild -project App/ET.xcodeproj -scheme ET -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios-sim -clonedSourcePackagesDirPath .spm -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build` | `** BUILD SUCCEEDED **` |

The advisor did not run this build. The agent of Board #69 built this target on
2026-12-22, for arm64. Use the existing build folder, and do not `git add` it.

**If your folder is a git worktree** (`~/et-ios-task-N`): it has no EtLink
library, no project files that are not in git, and no build folders. Prepare it
once, before step 1 (`cp -c` makes APFS clones, which use almost no disk):

```sh
git submodule update --init Vendor/etd
test "$(git -C Vendor/etd rev-parse HEAD)" = "$(git -C ~/et-ios/Vendor/etd rev-parse HEAD)" && echo same
cp -Rc ~/et-ios/Vendor/etd/apple/EtLink/EtLinkFFI.xcframework ~/et-ios/Vendor/etd/apple/EtLink/Sources Vendor/etd/apple/EtLink/
(cd App && xcodegen generate -q)
```

If the second command does not print `same`, run `scripts/build-link.sh` in the
worktree in place of the first `cp`. In the build commands, use
`~/et-ios/.build-ios-sim` and `~/et-ios/.spm`. If
xcodegen changed `App/ET.xcodeproj` or `App/Generated/Info.plist`, do not commit
that. The advisor did not try these four commands.

## Scope

**In scope**: `App/Sources/SessionController.swift` (`send`, `sendComposed`),
`App/Sources/KeyRow.swift` (`ComposeSheet`), `App/Sources/Views.swift` (move one
sheet), `App/Sources/Copilot.swift` (the Send button), `plans/README.md`.

**Out of scope**:
- A queue that sends the text later. The owner must see what an agent gets and
  when, so the text waits for a second tap.
- Keys typed directly into the terminal: it takes no touches while the app is
  not connected.
- The paste markers (`ESC[200~`), and the Mac app.

## Git workflow

Commit on `main` and push after the commit, as the owner wants. If your session
gave you a task branch, use that. Messages are plain sentences.

## Steps

### Step 1: `send` says whether the session took the bytes

Mark `send(_:to:)` with `@discardableResult`, let it return `Bool`: `false` in
both guards, `true` after `input.yield(bytes)`. Give it a doc comment:
`/// False: nothing was sent (no attachment, or view only).` Do the same for
`sendComposed(_:to:pressEnter:)`: `return send(bytes, to: page)`.

**Verify**: the iPhone build succeeds with no new warning about an unused
result.

### Step 2: The sheet stays when nothing was sent

In `ComposeSheet`, add `@State private var notSent = false`, and:

```swift
private func send(pressEnter: Bool) {
    tightenTask?.cancel()
    guard session.sendComposed(text, to: page, pressEnter: pressEnter) else {
        notSent = true
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        return
    }
    dismiss()
}
```

At the top of the sheet's `VStack(spacing: 0)`, before `tightenBar`, show this
while `notSent` is true:

```swift
Label(page.readOnly ? "View only: nothing was sent." : "Not connected: nothing was sent. Your text is still here.",
      systemImage: "exclamationmark.triangle")
    .font(.caption).foregroundStyle(.orange)
    .padding(.horizontal, 12).padding(.vertical, 8)
```

Clear it when the app is connected again:
`.onChange(of: session.state) { _, state in if state == .connected { notSent = false } }`

**Verify**: the iPhone build succeeds.

### Step 3: Move the sheet to the view that stays

Cut the `.sheet(item: $session.composeRequest) { … }` block from
`terminalArea`. Paste it unchanged in the body of `SessionView`, directly after
`.sheet(isPresented: $session.showNewWindow) { … }`.

**Verify**: `grep -n 'composeRequest) { request' App/Sources/Views.swift` → one
line, with a line number below the one of `@ViewBuilder private var content`.
The iPhone build succeeds.

### Step 4: Copilot

In the "Send to …" button of `Copilot.swift`, run the haptic and
`session.copilotMode = false` only if `sendComposed` returned true. Else call
`session.flash("Not connected: nothing was sent")` and keep the draft.

**Verify**: the iPhone build succeeds, and `(cd ETCore && swift test)` passes.

### Step 5: Commit and push

Do not release. The owner makes one build with plan 001 and this plan.

## Test plan

The app has no UI test target, so do not add one for this. The owner tests the
real thing on the phone, in about 1 minute:

1. Open a session, open the compose sheet, and type a line.
2. Go to another app for 10 seconds, then come back.
3. The sheet is still open, with the text in it.
4. Turn on airplane mode, wait until the banner shows, and tap Send. The orange
   line shows, and the text stays.
5. Turn airplane mode off, wait until the banner is gone, and tap Send. The
   text arrives once.

Put these steps on the Board as a task for the owner after the release.

## Done criteria

- [ ] The iPhone build ends with `** BUILD SUCCEEDED **`
- [ ] `grep -c 'session.sendComposed' App/Sources/KeyRow.swift App/Sources/Copilot.swift` → 1 in each file, and each result is used
- [ ] `terminalArea` has no `.sheet(item: $session.composeRequest)`
- [ ] `git status` shows no changed file outside the scope
- [ ] The row in `plans/README.md` is updated

## STOP conditions

- The code does not match the excerpts.
- After step 3 the sheet does not open from the key row, from ⌘K, or from
  select mode (all three set `session.composeRequest`).
- A caller needs `send` to queue bytes: that is out of scope.

## Maintenance notes

- Known limit: when the network drops with no notice, the app sees it only
  after up to 30 s (`IDLE_TIMEOUT` in etd's `et-link`). Text sent in that time
  is still lost. A fix needs an answer from the machine for each write.
- The Copilot screen itself still goes away when the connection drops
  (`Views.swift`, `session.copilotMode … state == .connected`), with its draft.
  It is the same kind of problem, and it is not part of this plan.
- Review point: Send must never send the same text two times.
