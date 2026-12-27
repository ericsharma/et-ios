# 010 · Use shared turns and open Pi in Read on iPhone, iPad and Mac

Board #360 · et-ios · after #359

Check `etd task show 360` and the prerequisite deliveries before starting.
Use the current interfaces on main. Keep existing release holds in place.

## Outcome

A Pi user can open a terminal session, read the active branch, dictate, select text and use Copilot and Speaker. Other agents keep their behavior. The terminal remains available throughout this phase.

## Work

1. Pin a merged Vendor/etd revision with etd 004 and 005. Regenerate EtLink with scripts/build-link.sh. Consume its shared decoder in App/LogbookUI/LogbookTranscript.swift through an injectable adapter. ETCore must remain testable without Apple binaries. Compare old and new fixtures before retiring redundant production parsers. Preserve the deliberate Claude fallback where recording is allowed.
2. Update App/Shared/AgentProfiles.swift and the launch, key and session paths on both platforms. Match Pi only by an exact executable token or verified session identity. Test "pipeline", "Copilot", a shell discussing pi and a prompt mentioning another agent. Avoid a second list of supported agents. Derive availability from the profile and machine evidence.
3. Reuse Home, Read, Logbook, Select, Speaker and Copilot. Key caches by machine, conversation and active branch. Keep a pending draft on reconnect, but never silently retarget it when a branch or session changes. Preserve #343–345, case-specific terminal menu fallback, view-only mode and Do not record.
4. Keep account collection with #337, archive search with #314, Mac tool parity with #313, and reading and split layout with #311. Preserve #351 and #352 turn references. Current terminal typing remains the send path until et-ios 011.

## Acceptance

Run the five existing profiles and Pi through shared fixture tests. Cover same-name sessions on two hosts, branch switches, background/reconnect, older daemon, missing extension, consent off, a terminal permission menu and a retained draft. Verify a branch change cannot leak a sibling into Copilot or speech. Test the iPhone and iPad layouts and Mac keyboard shortcuts.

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
