#!/bin/bash
# The fast check. Never installs anything.
#   ./check.sh <Feature>  debug build, that feature's tests, its pictures into .build/pictures
#   ./check.sh all        debug build, all tests, no pictures
set -euo pipefail
cd "$(dirname "$0")"
source Support/bundle.sh
[[ $# -eq 1 ]] || { echo "Usage: ./check.sh <Feature>|all" >&2; exit 2; }
WHAT="$1"; SECONDS=0
trap 'echo "check.sh $WHAT: $SECONDS s"' EXIT
bash Support/check-style.sh
swift build
BIN="$(swift build --show-bin-path)"
APP=.build/check/MoneyTree.app

# Only the helpers' checks, and the check that the app cannot reach the network, need the
# signed and sandboxed bundle.
bundled() {
  rm -rf "$APP"
  bundle_app "$BIN" "$APP"
  sign_app "$APP"
  "$APP/Contents/MacOS/MoneyTree" --selftest "$@"
}

case "$1" in
  all) bundled ;;
  Bank) bundled Bank ;;
  Investments) bundled Investments ;;
  *) "$BIN/MoneyTree" --selftest "$1" ;;
esac
if [[ "$1" != all ]]; then
  mkdir -p .build/pictures
  "$BIN/MoneyTree" --snapshot .build/pictures "$1"
fi
