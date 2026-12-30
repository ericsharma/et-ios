# shellcheck shell=bash
# Sourced by scripts/checks/*, which scripts/check runs from the checkout's
# root with CHECK_NAME and CHECK_NOTES set (docs/CHECKS.md). Extra arguments
# of a focused run come as the check's own ("$@").
set -euo pipefail
: "${CHECK_NAME:=$(basename "$0")}" "${CHECK_NOTES:=/dev/null}"
# Full logs; a check prints only what failed and its summary.
LOGS=.build-checks
mkdir -p "$LOGS"
MISSING=()

fail() {
  echo "FAIL $CHECK_NAME: $*"
  exit 1
}

# A line for the footer, e.g. "311 tests, 0 skipped".
note() { echo "$*" >> "$CHECK_NOTES"; }

# Prerequisites: each need_* adds what is missing; `ready` stops with all of
# them (exit 3, as etd's scripts/check.sh): the check did not run.
missing() { MISSING+=("$*"); }
ready() {
  [ ${#MISSING[@]} = 0 ] && return 0
  local m
  for m in "${MISSING[@]}"; do
    echo "NOT RUN $CHECK_NAME: $m"
    note "not run: $m"
  done
  exit 3
}

need() { # <command> <what it is, how to get it>
  command -v "$1" >/dev/null 2>&1 || missing "no \`$1\` on PATH ($2)"
}

need_fixtures() {
  [ -d Vendor/etd/crates/et-link/tests/fixtures ] \
    || missing "Vendor/etd is not checked out (git submodule update --init Vendor/etd)"
}

need_etlink() {
  [ -d Vendor/etd/apple/EtLink/EtLinkFFI.xcframework ] && [ -f Vendor/etd/apple/EtLink/Sources/EtLink/et_link.swift ] \
    || missing "EtLink is not built (scripts/check etlink-build, or scripts/build-link.sh)"
}

need_simulator_sdk() {
  xcodebuild -showsdks 2>/dev/null | grep -q iphonesimulator \
    || missing "Xcode has no iOS Simulator SDK (Xcode → Settings → Components)"
}

# The Info.plists of App/Generated, which xcodegen writes from App/project.yml
# (not in git). No xcodegen (the Mac mini has none): copied from the main
# checkout when its project.yml is the same, as a slot needs.
need_generated() {
  local plists=(Info.plist Info-mac.plist Info-share.plist Info-widget.plist) absent=0 p main
  for p in "${plists[@]}"; do [ -f "App/Generated/$p" ] || absent=1; done
  [ $absent = 1 ] || return 0
  if command -v xcodegen >/dev/null 2>&1; then
    (cd App && xcodegen generate -q) && return 0
  fi
  main=$(cd "$(git rev-parse --git-common-dir)/.." && pwd)
  if [ "$main" != "$PWD" ] && cmp -s App/project.yml "$main/App/project.yml"; then
    for p in "${plists[@]}"; do
      [ -f "$main/App/Generated/$p" ] || { missing "App/Generated/$p is in neither checkout (brew install xcodegen; cd App && xcodegen generate)"; return 0; }
    done
    mkdir -p App/Generated
    for p in "${plists[@]}"; do cp "$main/App/Generated/$p" "App/Generated/$p"; done
    echo "App/Generated: copied from $main (same App/project.yml)"
    return 0
  fi
  missing "App/Generated has no Info.plists (brew install xcodegen; cd App && xcodegen generate)"
}

# Which etd EtLink (and, with --app <E.T..app>, the bundled etd) come from,
# against the pin (scripts/etd-pin, Board #401): its warnings are printed and
# counted in the footer. A check of a development build does not stop on them.
pin_note() {
  local out warnings
  out=$(scripts/etd-pin "$@" 2>&1) || true
  warnings=$(printf '%s\n' "$out" | grep -c '^warning:' || true)
  printf '%s\n' "$out" | grep -E '^warning:|EtLink:|the app.s etd' || true
  if [ "$warnings" = 0 ]; then note "etd-pin: of the pin"; else note "etd-pin: $warnings warnings"; fi
}

# Swift Testing's and XCTest's skipped tests, from a log: listed, and counted
# in the footer, so a pass with skips does not look like a full pass.
report_skips() { # <log> <what>
  local log=$1 what=$2 lines skipped total
  # One line per test: Swift Testing's "Test name() skipped", XCTest's "Test
  # Case '…' skipped" (not its "…: Test skipped - why" line before it).
  lines=$(grep -E "Test Case '.*' skipped|Test .*\) skipped|Suite .* skipped" "$log" | grep -v 'Executed ' | sort -u || true)

  skipped=$(printf '%s' "$lines" | grep -c '' || true)
  total=$(sed -n 's/.*Test run with \([0-9]*\) tests\{0,1\} .*/\1/p' "$log" | tail -1)
  if [ -z "$total" ] || [ "$total" = 0 ]; then
    total=$(sed -n 's/.*Executed \([0-9]*\) tests\{0,1\},.*/\1/p' "$log" | sort -n | tail -1)
  fi
  if [ "$skipped" != 0 ]; then
    echo "skipped in $what:"
    echo "$lines" | head -5 | sed 's/^ */  /'
  fi
  # Swift Testing's known issues (withKnownIssue): a gap that is written down.
  local known
  known=$({ grep -E 'Test .* passed .* with [0-9]+ known issues?\.' "$log" || true; } | { grep -v 'Test run with' || true; } | sort -u | wc -l | tr -d ' ')
  if [ "$known" != 0 ]; then
    echo "known issues in $what:"
    { grep -E 'recorded a known issue' "$log" || true; } | sed 's/^[^A-Za-z]*Test \([^ ]*\) recorded a known issue at \([^:]*:[0-9]*\).*/  \1 (\2)/' | sort -u | head -5

    note "$what: ${total:-?} tests, $skipped skipped, $known with known issues"
  else
    note "$what: ${total:-?} tests, $skipped skipped"
  fi
}

# The newest iOS Simulator runtime and the first iPhone it has: "<runtime>
# <device type> <name>", nothing when none is installed.
sim_pick() {
  xcrun simctl list -j runtimes | python3 -c '
import json, sys
rs = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["platform"] == "iOS"]
rs.sort(key=lambda r: [int(x) for x in r["version"].split(".")])
if rs:
    t = next((d for d in rs[-1]["supportedDeviceTypes"] if d["productFamily"] == "iPhone"), None)
    if t: print(rs[-1]["identifier"], t["identifier"], rs[-1]["name"].replace(" ", "-") + "/" + t["name"].replace(" ", "-"))
'
}

# xcodebuild for a check: no signing identity, no provisioning, logs in
# .build-checks. Prints the errors when it fails. Package downloads (Sparkle's
# binary) look for credentials in netrc, not the keychain: a keychain prompt
# nobody answers on a headless Mac hangs the build (Board #430).
XCODEBUILD_COMMON=(-project App/ET.xcodeproj -clonedSourcePackagesDirPath .spm
  -skipPackagePluginValidation -skipMacroValidation -packageAuthorizationProvider netrc)

# arm64 only: EtLinkFFI has no x86_64 simulator slice.
build_ios_sim() {
  xcodebuild "${XCODEBUILD_COMMON[@]}" -scheme ET -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios-sim \
    ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build > "$LOGS/ios-build.log" 2>&1 \
    || { grep -E 'error:|BUILD FAILED' "$LOGS/ios-build.log" | sort -u | head -15 || true; fail "the iOS Simulator build failed (log: $LOGS/ios-build.log)"; }
}

# Ad-hoc signed ("-"): no identity from the keychain, and the app still runs.
build_mac() {
  xcodebuild "${XCODEBUILD_COMMON[@]}" -scheme ET-mac -configuration Debug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath .build-mac-dev \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
    build > "$LOGS/macos-build.log" 2>&1 \
    || { grep -E 'error:|BUILD FAILED' "$LOGS/macos-build.log" | sort -u | head -15 || true; fail "the Mac build failed (log: $LOGS/macos-build.log)"; }
}
