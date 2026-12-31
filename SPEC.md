# E.T. — the sessions and agents of every machine you own, on iPhone, iPad and Mac

One tap opens a terminal session or a coding agent on any machine you own. Each session fills the screen, an agent as a page to read or as its terminal; Home ranks them by who needs you. Pushes say when an agent asks or a long command ends.

User guide: [docs/GUIDE.md](docs/GUIDE.md) (every button, gesture and shortcut) · Bundle IDs `xyz.ericsharma.et` (`.share`, `.widget`, `.mac`) · repo `github.com/ericsharma/et-ios` · status: spec v4 (describes the app as built), 2026-12-30.

## 1. Scope

**Replaces:** `ssh machine` → a terminal multiplexer → switching windows, on a phone, an iPad or a Mac; and keeping watch on coding agents spread over several machines.

**Works for anyone.** Nothing assumes a host name, user, session name or install path. The owner's machines are the first real user, not the design.

**Built:** E.T. for iPhone and iPad (`ET`), its share extension (`ETShare`), the Home Screen and Lock Screen widget with the Live Activities (`ETWidget`), and E.T. for Mac (`ET-mac`), which also runs etd on that Mac.

**Not built (by choice, for now):** tmux sessions and SSH servers (removed in PLAN-ui-cleanup U9: etd pairings and manymux sessions only), a general SSH client, Mosh, split panes, Android, Windows, and pushes for a build other than the owner's (§6).

## 2. How it works

- **etd** runs on each machine, Linux or macOS ([etd](https://github.com/ericsharma/etd)). Devices and machines reach each other over [iroh](https://iroh.computer): no VPN, no open port, no ssh keys. E.T. pins the machine's `EndpointId`, etd knows the paired devices, and iroh's TLS checks both keys. The requests and replies are in etd's [PROTOCOL.md](https://github.com/ericsharma/etd/blob/main/docs/PROTOCOL.md).
- **EtLink** is etd's bridge to Swift (UniFFI, `Vendor/etd/crates/et-link`), built from the pinned submodule. The app's Swift types of etd's JSON are in `App/Shared`; the rules of what a tap does and what a page shows are in `ETCore` ([AGENTS.md](AGENTS.md#where-a-change-goes)).
- **Pairing:** `etd invite` on a machine shows a QR code for `et://pair?t=<ticket>`. The iPhone's camera, E.T.'s scanner or **Paste pairing link** opens it; E.T. shows the machine's name and the first 8 characters of its `EndpointId` before it pairs. E.T. for Mac pairs in its onboarding: **Start a new network** or **Join a network**.
- **The hub and the network:** the paired machine is the hub. Its signed network document (`network()`) lists the other machines; E.T. connects to each directly, and a machine that does not answer shows its error and holds up no other. When the hub sleeps, another machine stands in (plans/005).
- **Sessions** are [manymux](https://github.com/rayfish/manymux) sessions on each machine (`mmList`, `mmAttach`, `mmSpawn`, …): the visible one and the one before it are attached; the others show their last screen.
- **The Logbook** is etd's archive of the agents' transcripts: an agent's page, Copilot, search and the Archive read it. A session set to **Do not record** has no page.
- **The Board** is etd's task list for the owner and every agent: tasks, questions, reviews of delivered work, Autopilot.
- **Live and managed Pi** go through etd's live requests: words reach Pi as messages, never as keys ([etd's PI.md](https://github.com/ericsharma/etd/blob/main/docs/PI.md)).

## 3. Stack

| Part | Choice |
|---|---|
| Language / UI | Swift 6 (strict concurrency), SwiftUI, UIKit and AppKit where needed |
| Minimum OS | iOS / iPadOS 18, macOS 15 (built with Xcode 26.6) |
| Terminal | SwiftTerm 1.20.0, vendored without its build plugin (`Vendor/SwiftTerm/PATCHES.md`) |
| Network | EtLink (Rust, iroh), an xcframework built by `scripts/build-link.sh` (not in git) |
| Mac updates | Sparkle 2.11.0; off until the build names its feed and key |
| Speech | `SFSpeechRecognizer`, on the device only, with a custom language model of the names on your machines |
| Push | APNs, sent by a machine's push command (§6) |

## 4. Code layout

```
ETCore/                  Swift package, no UI and no EtLink binary
  Sources/ETCore         the rules: ranking, routes, live controls, transcripts as pages, retries
  Sources/ETOnboarding   the Mac's setup of etd (the bundled CLI, the login item, updates)
  Tests/                 ETCoreTests, AppTypesTests (etd's own fixtures), ETOnboardingTests
App/                     xcodegen project (project.yml)
  Shared                 EtLink boundary (Iroh, EtLinkTurns, BoardTypes, LogbookTypes), AppInfo
  Sources                iOS app: SessionController, HomeView, TerminalHost, Push, WidgetRefresh, …
  HomeUI                 Home, an agent's page (ReadView), live and managed Pi, Copilot, the start sheet
  BoardUI, LogbookUI, AgentsUI, FilesUI   the Board, the Logbook, agents and tokens, files
  ShareKit, ShareExtension                the share sheet's E.T.
  BoardKit, BoardWidget                   the widget and the Live Activities
  Mac                    E.T. for Mac: windows, the sidebar, the menu bar, Setup
Tools/                   EtLinkAdapterTests (the app's adapters with the real library), MacOnboardingTest
Vendor/                  etd (submodule, the pin), SwiftTerm
scripts/                 check, build-link.sh, testflight, mac-release, signing, etd-pin
```

## 5. Features

[docs/GUIDE.md](docs/GUIDE.md) describes every feature as the owner meets it. The designs and their decisions are in `docs/PLAN-*.md` and `plans/`: Home and the agent's page in [PLAN-focus.md](docs/PLAN-focus.md), sessions in [PLAN-manymux.md](docs/PLAN-manymux.md), machines in [PLAN-network.md](docs/PLAN-network.md), the Board in [PLAN-board.md](docs/PLAN-board.md), the Logbook in [PLAN-logbook-v2.md](docs/PLAN-logbook-v2.md), files in [PLAN-files.md](docs/PLAN-files.md), the Mac in [PLAN-macos.md](docs/PLAN-macos.md), the home LAN in [PLAN-lan.md](docs/PLAN-lan.md), and the later work in [plans/README.md](plans/README.md).

Rules that hold across features:

- **Nothing starts or sends by itself.** An old link, a notification or a restart never starts a process; a draft, a fork or a Copilot answer waits for **Send**.
- **Unknown stays unknown.** When etd does not say (a price, whether a message arrived), the app says so instead of guessing. A message that may or may not have arrived is sent again only by a tap.
- **Older etd, newer etd.** Each machine runs its own etd version. A new field is optional; a feature that needs a newer etd says which ("etd 0.0.53 or newer").
- **Not recorded means no words.** A session set to **Do not record** has no page of words and no Copilot; a managed Pi on it shows no words and no Fork, and still takes a message.

## 6. Notifications

- **Sending:** a machine with `ETD_NOTIFY_COMMAND` runs it for a bell, a notification request or a failed exit in a session nobody is attached to, and for an agent's question, a Board change or a file for a device ([PROTOCOL.md, Pushes](https://github.com/ericsharma/etd/blob/main/docs/PROTOCOL.md#pushes-notify-foreground)). On the owner's machines that is `et-notify` (nixos-config), with the owner's APNs key. `ETD_ACTIVITY_COMMAND` starts and updates the Live Activities.
- **Devices:** after each attach, E.T. writes this device's record (APNs token, environment, bundle ID, Live Activity token, `EndpointId`) to `~/.config/et/devices/` on the saved hub, never on a machine that stands in.
- **While E.T. is open** it sends `foreground(seconds: 60)` every 20 s to every connected machine, and no push comes; the app shows a banner instead.
- **Answers:** a question's push has **Yes** and **Reply** (Face ID); the answer goes to the agent's machine, which types it only while the agent still waits at that question.
- **Other people:** the APNs key cannot go on their machines, so their builds get no pushes. A push gateway that the app's publisher runs would fix this ([docs/PLAN-iroh.md §10.3](docs/PLAN-iroh.md#103-push-for-other-people)); it is not built. Everything else works without it.

## 7. Storage and security

- **The hub:** `ServerConfig` (name, host, `irohEndpointId`, relay URL) as JSON in Application Support. Settings and per-session choices in UserDefaults.
- **The device key:** one iroh key (32 bytes) for all machines. iOS: Keychain, `AfterFirstUnlockThisDeviceOnly`, in the Keychain group shared with the share extension. Mac: the data-protection keychain, or a 0600 file in the app's Application Support folder for a Developer ID build without a provisioning profile. Any machine can remove a device (`etd revoke <name>`); etd closes connections from devices that are not paired or were removed.
- **App Group** (`group.xyz.ericsharma.et`, app and share extension): the share sheet's outbox and agent list, and the relays of the last start.
- **The widget's snapshot** is in the shared Keychain group: the widget has no App Group.
- **A managed Pi's login** stays on its machine: the app gets model names and providers, never a key.

## 8. Build and release

- **Build:** [README.md](README.md#build). Checks: [docs/CHECKS.md](docs/CHECKS.md) (`scripts/check all`).
- **EtLink:** `scripts/build-link.sh` builds it from the pin in `Vendor/etd` (rustup, `stable-aarch64-apple-darwin`); `scripts/etd-pin` says when a part is of another revision. Never `cargo update` there.
- **Signing:** an App Store Connect API key (`scripts/asc.env`, the `.p8` in `~/.appstoreconnect/private_keys/`) and a dedicated keychain (`scripts/setup-signing`, `scripts/unlock-signing`). Another Apple team: [README.md, Your own build](README.md#your-own-build).
- **Releases** are the owner's: `scripts/testflight` archives (build number = UTC time) and uploads to TestFlight; `scripts/mac-release` builds E.T. for Mac Developer ID signed and notarized, with etd of the pin inside, and publishes it as a GitHub release. Both hold the checkout still while they build (`scripts/hold-checkout`).

## 9. Later

Ideas and planned work are on the Board (`etd board`) and in [plans/README.md](plans/README.md).
