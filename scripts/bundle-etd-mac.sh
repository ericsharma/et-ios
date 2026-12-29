#!/usr/bin/env bash
# Xcode build phase of ET-mac: etd + etd-ssh into Contents/MacOS, the
# login items' plists into Contents/Library/LaunchAgents, both binaries signed
# with the app's identity (hardened runtime when it is a real identity).
set -euo pipefail
APP="$TARGET_BUILD_DIR/$WRAPPER_NAME"
"$SRCROOT/../scripts/build-etd-mac.sh" "$APP" > /dev/null
mkdir -p "$APP/Contents/Library/LaunchAgents"
cp -f "$SRCROOT/Mac/LaunchAgents/"xyz.ericsharma.et.etd*.plist "$APP/Contents/Library/LaunchAgents/"
# etd has no --version: the app compares this with the running etd's and
# restarts its login item after an update (Setup.restartIfOld).
mkdir -p "$APP/Contents/Resources"
sed -n 's/^version = "\(.*\)"$/\1/p' "$SRCROOT/../Vendor/etd/Cargo.toml" | head -1 > "$APP/Contents/Resources/etd-version"
# The Vendor/etd commit the checkout pins (its index, as a commit would have
# it): Settings says when the bundled etd is of a local etd instead.
git -C "$SRCROOT/.." rev-parse :Vendor/etd > "$APP/Contents/Resources/etd-pin" 2>/dev/null \
  || rm -f "$APP/Contents/Resources/etd-pin"
# EtLink and this etd against the pin (Board #401): Xcode warnings in a
# Debug build; a Release build stops, unless ET_ETD_OVERRIDE=1.
if [ "${CONFIGURATION:-Debug}" = Release ]; then
  "$SRCROOT/../scripts/etd-pin" --release --no-build --app "$APP"
else
  "$SRCROOT/../scripts/etd-pin" --app "$APP" || true
fi
IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:--}"
for bin in etd etd-ssh; do
  if [ "$IDENTITY" = "-" ]; then
    codesign --force --sign - "$APP/Contents/MacOS/$bin"
  else
    # A Developer ID build (scripts/mac-release) is notarized: secure timestamp.
    TS="--timestamp=none"
    case "${EXPANDED_CODE_SIGN_IDENTITY_NAME:-}" in *"Developer ID"*) TS="--timestamp" ;; esac
    codesign --force --sign "$IDENTITY" --options runtime $TS "$APP/Contents/MacOS/$bin"
  fi
done
