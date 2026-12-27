# 011 · Add steering, follow-ups and native questions to Home and Read

Board #362 · et-ios · after #361

Check `etd task show 362` and the prerequisite deliveries before starting.
Use the current interfaces on main. Keep existing release holds in place.

## Outcome

Use the same SwiftUI pages for terminal and structured sessions. Let a phone user see what is running and choose when an instruction should reach it. The terminal stays one tap away for interactive Pi.

## Work

1. Pin the merged etd 006 EtLink revision. In the shared AgentDesk, Reader and PageHost paths, consume snapshot and sequence updates scoped to the current instance. Reconcile completed entries with Logbook by stable ID. Prevent duplicate bubbles on replay. Detach hidden views and recover gaps or background changes via snapshot. Live-only content must follow privacy settings and stay out of durable caches.
2. Show tool progress, pending work and context when available. Use Send when idle. While busy, explain Steer (before the next model call after the current tools) and Queue next (after current work). Show only advertised actions. Stop must describe what happens to queued input. Preserve MessageField drafts and distinguish submitted, queued, rejected, uncertain and finished. A timed-out structured send must never fall through to terminal input.
3. Render supported choice, confirm and text requests in Home and Read with origin and full details. Deep-link a notification to the current request. Refresh before acting and mark superseded requests stale on all devices. Require the existing owner checks for sensitive operations. Keep agent dialogs distinct from Board Confirm and ordinary transcript questions. Fall back to the terminal for unsupported menus where one exists.
4. Share controls with Mac. Coordinate with #311 for reading layouts, #313 for menu-bar actions, #351 for catch-up and #353 for terminal milestones. Avoid duplicate completion pushes.

## Acceptance

Simulate a slow tool, two queued prompts, interrupted send, background and replay, simultaneous iPhone and Mac replies, expiration and reused session names. Test VoiceOver labels, dictation, hardware keyboard, view-only, denied access, paused recording, absent capability and ordinary Claude/Codex terminal fallback. A steering request must never accidentally select a terminal menu.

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
