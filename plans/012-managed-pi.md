# 012 · Choose managed Pi, switch models and fork a conversation

Board #364 · et-ios · after #363

Check `etd task show 364` and the prerequisite deliveries before starting.
Use the current interfaces on main. Keep existing release holds in place.

## Outcome

Offer an explicit managed Pi launch choice on capable machines. Retain terminal Pi and the other CLIs. One Read page serves both kinds of session.

## Work

1. Pin the merged etd 007 EtLink revision. Separate session identity from the existence of a manymux window in Home, navigation, restoration and PageHost. Label managed sessions clearly. Hide terminal-only actions when there is no terminal. Opening a stale link must never start another process.
2. Use existing live controls and dialogs. Expose available models, thinking levels, context and reported session usage. Show the provider and any billing change before switching. Leave unknown amounts unknown. Wait for confirmation from the host before changing displayed state. Offer recovery from an unavailable provider without auto-switching.
3. Allow Fork from a supported user turn. Preview inherited context and shared checkout, preserve the source, link both directions and open an editable draft. Make no automatic send, checkout, merge or cross-provider transfer. #352 owns the independent Second opinion flow with a selection preview, optional omission of the conclusion and side-by-side comparison. Reuse its navigation if available. Never silently substitute a history fork for the owner's selection.
4. Update the field guide for mode differences, privacy, user choices and failure recovery.

## Acceptance

Exercise a terminal and a managed session side by side, host restart, offline reopen, model rejection, a cancelled fork, wrong branch, missing usage and disabled recording. Verify no phantom terminal, double send, lost original or unintended disclosure. Confirm #352 still works for two non-Pi agents without managed support.

## Verification

Use a Mac with Xcode and the pinned EtLink sources. Run from the repository root.

```sh
scripts/build-link.sh
(cd ETCore && swift test)
xcodebuild -project App/ET.xcodeproj -scheme ET -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios-sim \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build
xcodebuild -project App/ET.xcodeproj -scheme ET-mac -configuration Debug \
  -destination 'generic/platform=macOS' -derivedDataPath .build-mac-dev \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build
```

Use the matching EtLink fixtures and fake sessions for deterministic tests.
Report simulator, device and Mac checks separately.

Record the tested revisions, any Pi version used, results and remaining gaps
in the delivery. Update [the plan index](README.md) on completion. No release
or fleet rollout is part of this task.
