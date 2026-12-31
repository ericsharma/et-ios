# E.T.

Your terminal sessions on iPhone, iPad and Mac. Every machine you own, one tap away. No VPN, no open port, no ssh keys.

| Part | What it is |
|---|---|
| **E.T. for iPhone and iPad** | The client. Each manymux session is a full-screen terminal, with voice input, push when a command or Claude is done, and file sharing. No public TestFlight link yet: [build it](#build). |
| **E.T. for Mac** | A client too, and it runs etd for you. One app makes the Mac a machine of your network. [Download](https://github.com/ericsharma/et-ios/releases/latest) |
| **[etd](https://github.com/ericsharma/etd)** | The daemon on each machine (Linux or macOS). It connects your devices over [iroh](https://iroh.computer). |

## Try it in 2 minutes

**On a Mac:**

1. Download [E.T. for Mac](https://github.com/ericsharma/et-ios/releases/latest), move it to Applications, and open it.
2. Click **Make this Mac a machine**, then **Start a new network**.
3. Scan the QR code with the iPhone camera.

**On Linux (or a Mac without the app):**

```sh
curl -fsSL https://raw.githubusercontent.com/ericsharma/etd/main/install.sh | sh
~/.local/bin/etd invite    # scan this QR code with the iPhone camera
```

Then run `mm new -n hello` on the machine. The session shows on the phone.

More machines: run `etd invite --machine` on one machine of the network, then the printed `etd join <link>` on the new one. In E.T. for Mac, click **Join a network** and paste the link.

## Requirements

iOS 18, macOS 15, or Linux (aarch64 or x86_64).

Push notifications need a machine that sends them to Apple (`ETD_NOTIFY_COMMAND` in etd's [PROTOCOL.md](https://github.com/ericsharma/etd/blob/main/docs/PROTOCOL.md#pushes-notify-foreground)) with the APNs key of the app's Apple team. The owner's machines have one (`et-notify`); nobody else does yet. A push gateway that would send them for everyone ([docs/PLAN-iroh.md §10.3](docs/PLAN-iroh.md#103-push-for-other-people)) is not built. Without one, everything works except push: the app shows a question, a bell or a finished agent when it is open.

## Docs

- [Field guide](docs/GUIDE.md): every button, gesture and shortcut in the app
- [etd](https://github.com/ericsharma/etd): commands, security, Nix install

## Build

Needs Xcode and rustup (`stable-aarch64-apple-darwin`).

```sh
git clone --recursive git@github.com:ericsharma/et-ios.git && cd et-ios
scripts/build-link.sh       # builds EtLink from Vendor/etd
open App/ET.xcodeproj       # targets: ET (iOS), ET-mac
```

The first build fetches Sparkle (E.T. for Mac's updates, a SwiftPM package) from GitHub. On a headless Mac pass `-packageAuthorizationProvider netrc` to `xcodebuild`, as the scripts do: else a keychain prompt that nobody answers stops its download.

Checks: `scripts/check all`, or one name of `scripts/check list` ([docs/CHECKS.md](docs/CHECKS.md)): what each covers, what it needs, and what it leaves out.

Changing E.T.: [AGENTS.md](AGENTS.md), for people and agents.

### Your own build

The project signs with the owner's Apple team. To sign with yours, change these:

| What | Where | Note |
|---|---|---|
| Team | `DEVELOPMENT_TEAM` in `App/project.yml`, `teamID` in `App/ExportOptions.plist`, `ASC_TEAM_ID` in `scripts/asc.env` | |
| Bundle ids | `bundleIdPrefix` and the four `PRODUCT_BUNDLE_IDENTIFIER`s in `App/project.yml` (`xyz.ericsharma.et`, `.share`, `.widget`, `.mac`) | The push record takes the app's own (`Bundle.main`). |
| App Group | `group.xyz.ericsharma.et` in `App/ET.entitlements`, `App/ShareExtension/ETShare.entitlements`, `ShareStore.group` (`App/ShareKit`) and `relayDefaults` (`App/Shared/Iroh.swift`) | Register it for the app and the share extension. |
| Keychain group | `$(AppIdentifierPrefix)xyz.ericsharma.et` in the three iOS entitlements and in `ETKeychainGroup` (`App/project.yml`) | The code reads `ETKeychainGroup`; it takes a group that starts with `xyz.` as unsigned (`DeviceKey`, `HomeSnapshotStore`). |
| App Store Connect | `ASC_KEY_ID`, `ASC_ISSUER_ID` in `scripts/asc.env`; your `.p8` in `~/.appstoreconnect/private_keys/` | Identifiers only; the key is never committed. |
| Home's greeting | `ET_GREETING_NAME` in `scripts/asc.env` (empty in `App/project.yml`: "Hi 👋") | |
| Mac updates | `ET_SPARKLE_FEED_URL`, `ET_SPARKLE_PUBLIC_KEY` in `App/project.yml` | Empty: no updates. |

The other `xyz.ericsharma.*` names (Keychain item services, the background refresh task, the Mac's login item `xyz.ericsharma.et.etd`, queue labels) work under any team; changing one loses what is saved under it. Push needs your own APNs key on a machine (Requirements, above).
