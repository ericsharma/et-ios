# Plan: open home LAN web pages from E.T.

Status: 2026-12-18. DONE (L1–L5; owner checked every LAN page over LTE). Phase 2 of nixos-config `docs/plans/own-iroh-network.md` (Tailscale is gone; etd on our own relays is the way in). Work split as in [PLAN-files.md](PLAN-files.md): **A** = the trigkey Claude session (etd, et-link, nixos-config), **B** = the Mac agent (apps, builds), **C** = the owner (tests).

## 1. Goal

From the phone, anywhere, open the web UIs on the home LAN by the names they have at home (`http://seerr.local`, `http://adguard.local`, `http://nam-shub.local`, `http://cam.local`, …) in a browser inside E.T. No VPN, no public route, no change to the services.

Path: phone → iroh (our relays, or direct) → etd on a machine at home → TCP to the LAN target.

Not in v1: other apps (the Jellyfin or Home Assistant app) and UDP. Those need a Network Extension (a packet tunnel and a user-space TCP stack, plus an Apple entitlement): weeks, not days.

## 2. Facts that decide the design (checked 2026-12-17)

| Fact | Where | Effect |
|---|---|---|
| The app's deployment target is iOS 18.0 | `App/project.yml` | `WKWebsiteDataStore.proxyConfigurations` (iOS 17+) with `ProxyConfiguration(httpCONNECTProxy:)`: every request of one web view goes to a proxy inside the app |
| trigkey resolves every portless name by mDNS, gmktec's too (`getent hosts seerr.local` → 192.168.0.51, `adguard.local` → 192.168.0.202) | trigkey | One machine can open every LAN name; no DNS work in the app |
| etd requests are frames on an iroh bi-stream; after `Control` the stream carries raw bytes | `et-proto` `Request` | A `Connect` request can do the same: frame, answer, then bytes |
| et-link gives Swift byte streams as uniffi objects (`ControlStream::next`, `write`) | `et-link` | A `LanStream` of the same shape |
| The names and ports are already in one place | nixos-config `inventory.nix` `portlessAliases` | The start page of bookmarks comes from there |
| etd is a public project | — | Off unless the owner of a machine turns it on, with a list of what may be reached |

## 3. Design

### 3.1 etd: `Request::Connect { host, port }`

A member of the network (a device or a machine) opens a bi-stream and sends `Connect`. etd checks the forward list (3.2), resolves `host` with the system resolver (so `.local` works through mDNS), opens TCP with a 10 s timeout, answers `Response::Connected` or `Response::Error`, then copies bytes both ways until either side closes. A stream idle for 10 minutes is closed. `etd status` shows the forward list and the open LAN streams.

### 3.2 The forward list (D1)

`ETD_FORWARD` (Home Manager: `services.etd.forward`): patterns `host:port`, `*` allowed in either part, CIDRs allowed for the host, separated by commas. Empty: the feature is off and `Connect` is refused.

Loopback (`127.0.0.0/8`, `::1`, `localhost`) and link-local are refused unless a rule names them exactly (`127.0.0.1:5435`): many services bind to loopback on purpose (pgweb, Grafana, Prometheus), and a wildcard or a network must not open them.

Proposed for trigkey: `*.local:*,192.168.0.0/24:*`.

### 3.3 Bookmarks (D2)

`ETD_LAN_BOOKMARKS`: `name=url` pairs. etd hands them to the app (`Request::LanBookmarks`). nixos-config fills trigkey's from `inventory.portlessAliases` of every host, so a new alias appears in E.T. on the next deploy.

### 3.4 et-link

- `RemoteHost::connect_lan(host, port) -> LanStream`
- `LanStream::read() -> bytes` (empty: closed), `write(bytes)`, `close()`
- `RemoteHost::lan_bookmarks() -> [LanBookmark { name, url }]`

### 3.5 The app (B)

- A Browser screen per machine that forwards: the bookmarks, and an address bar.
- A proxy inside the app: `NWListener` on `127.0.0.1`, a free port. **It must require a password.** Other apps on the phone can reach E.T.'s loopback port while E.T. runs; an open proxy would give any of them a way into the home LAN through etd. Make a random username and password per launch, refuse any request without `Proxy-Authorization` that matches (answer `407`), and give them to the web view with `ProxyConfiguration.applyCredential(username:password:)`. Rayfish's rootless proxies do the same for the same reason (rayfish `src/rootless/proxy.rs`, design only: MPL-2.0).
- The rest of the proxy: It answers HTTP `CONNECT host:port` (and, if L0 shows it is needed, plain `GET http://host/…` requests) by opening `connect_lan` and pumping bytes.
- `WKWebView` with its own persistent `WKWebsiteDataStore` per machine (cookies, so a Seerr login stays) and `proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: 127.0.0.1:<port>)]`.

## 4. Decisions

| # | Question | Proposed |
|---|---|---|
| D1 | What may a phone reach through etd? | Only what `ETD_FORWARD` lists; loopback and link-local never. trigkey: `*.local:*,192.168.0.0/24:*` |
| D2 | Where do the bookmarks come from? | `ETD_LAN_BOOKMARKS`, filled by nixos-config from `portlessAliases` |
| D3 | In-app browser or Network Extension? | In-app browser (decided in the nixos-config plan) |
| D4 | Which machines forward? | trigkey only (it resolves every LAN name); others off |

## 5. Phases

| # | What | Who | Size | Status |
|---|---|---|---|---|
| L0 | Spike: a `WKWebView` with `ProxyConfiguration(httpCONNECTProxy:)` and a tiny proxy. Does a plain `http://` page go through `CONNECT`, or as a plain proxy request? | B | 2 h | Folded into L4: the proxy takes both, and the debug log says which WebKit used (`LAN proxy: CONNECT …` or `LAN proxy: plain http …`, once each). Answer from L5 |
| L1 | etd `Connect` + `ETD_FORWARD` + the refusals + tests (an allowed target echoes; loopback and unlisted are refused; idle timeout) | A | 1 day | DONE 2026-12-17 (etd main): 5 unit + 2 end-to-end tests, whole workspace green; Home Manager `services.etd.forward`; README section |
| L2 | et-link `LanStream`, `lan_bookmarks`; `ETD_LAN_BOOKMARKS` | A | 0.5 day | DONE 2026-12-17 (etd d190a56): `RemoteHost::connect_lan(host, port) -> LanStream` (`read` ≤64 KiB, empty = closed; `write`; `finish`), `RemoteHost::lan_bookmarks() -> [LanBookmark { name, url }]`. Request 40 = `Connect`, 41 = `LanBookmarks`; Response `Connected`, `LanBookmarks` last |
| L3 | Release etd; nixos-config: `services.etd.forward` and bookmarks on trigkey | A | 30 min | DONE 2026-12-17 without a release (nixos-config 50bac3e, etd input d190a56): trigkey `etd status` shows `forward *.local:*, 192.168.0.0/24:*`, 16 bookmarks (every portless name). For L4, build the app against etd **v0.0.28** (released 2026-12-17: Connect, LanBookmarks, `connect_lan`, saved paths, the fetch_file fix, and `etd proxy` for computers) |
| L4 | The Browser screen and the in-app proxy | B | 2 days | BUILT 2026-12-17 against Vendor/etd c582d76 (d190a56 + the fetch_file fix), untested on a device. ⋯ → Browser (iOS only; `BrowserScreen.swift`): asks every directly connected machine for `lan_bookmarks`, lists those with any (machine menu if several), address bar (`seerr` → `http://seerr.local`). `LanProxy.swift`: `NWListener` on 127.0.0.1; `CONNECT` = tunnel; plain `GET http://…` is rewritten to its path with `Connection: close` (one request per connection, so a keep-alive never sends a second absolute-form request); errors come back as a 502 text page. A random login per start, given to the web view with `ProxyConfiguration.applyCredential`; a request without it gets a 407 and WebKit asks again with it on a new connection (`ProxyLogin`, Board #208, 2026-12-24). One `WKWebsiteDataStore(forIdentifier:)` per machine (cookies persist). If iOS closed the listener while suspended, the screen restarts it on the same page. `NSAllowsArbitraryLoadsInWebContent` for http pages. Not on the Mac app. Fixes from the first device tests (2026-12-17): the app no longer drops iroh connections on a network change (`AppModel.pathChanged`, 21d4c90); the proxy takes the machine's current connection per request and retries once on `closed`; it restarts after the background; no task groups (a crash in build 202612171627); only LAN names (`*.local`, bare names, private addresses) go through etd, other hosts (Seerr's posters from image.tmdb.org) go out from the phone (88ece44). Seerr loads over LTE (build 202612171812). |
| L5 | Test on cellular: Seerr, AdGuard, nam-shub, cam | C | 15 min | DONE 2026-12-17: Seerr, resume, AdGuard, nam-shub and cam load over LTE (build 202612171827). trigkey's own names needed a portless nat output rule (`fib daddr type local`), since etd on trigkey dials its own address |
