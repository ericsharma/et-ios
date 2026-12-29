#!/usr/bin/env bash
# Builds the iroh client library (EtLink) from the etd submodule.
# Output (not in git): Vendor/etd/apple/EtLink/EtLinkFFI.xcframework and
# Vendor/etd/apple/EtLink/Sources/EtLink/et_link.swift.
# Needs rustup (stable-aarch64-apple-darwin) and Xcode. Run once after
# cloning, and again after the submodule moves.
# Vendor/etd: checks out the pin when it is missing or behind the pin. A
# checkout ahead of or off the pin (a bump not yet staged) is kept, with a
# warning, and EtLink builds from it.
set -euo pipefail
. "$(dirname "$0")/xcode-lock"
. "$(dirname "$0")/hold-checkout"
cd "$(dirname "$0")/.."
if [ ! -e Vendor/etd/.git ]; then
  git submodule update --init Vendor/etd
else
  pin=$(git rev-parse :Vendor/etd)
  head=$(git -C Vendor/etd rev-parse HEAD)
  if [ "$head" != "$pin" ]; then
    if ! git -C Vendor/etd cat-file -e "$pin^{commit}" 2>/dev/null \
      || git -C Vendor/etd merge-base --is-ancestor "$head" "$pin"; then
      echo "build-link: Vendor/etd ${head:0:7} is behind the pin ${pin:0:7}: checking out the pin" >&2
      git submodule update Vendor/etd
    else
      echo "build-link: Vendor/etd is at ${head:0:7}, not the pin ${pin:0:7}: building from the checkout." >&2
      echo "  Keep it: git add Vendor/etd. Go back: git submodule update Vendor/etd" >&2
    fi
  fi
fi
# The revision it is built from, stamped on the XCFramework and the Swift API
# after (scripts/etd-pin, Board #401).
rev=$(scripts/etd-pin --revision)
# No exec: hold-checkout still has to give the checkout back.
Vendor/etd/scripts/build-ios.sh
scripts/etd-pin --stamp "$rev"
