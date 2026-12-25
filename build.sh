#!/bin/bash
# Builds, tests and installs Money Tree into ~/Applications. Needs only Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
source Support/bundle.sh
SCREENS="${SCREENS:-.build/pictures}"
bash Support/check-style.sh
swift build -c release
BIN="$(swift build -c release --show-bin-path)/MoneyTree"
OUT=.build/app; APP="$OUT/MoneyTree.app"
rm -rf "$OUT"; mkdir -p "$OUT/icon.iconset" "$SCREENS"
bundle_app "$(dirname "$BIN")" "$APP"

"$BIN" --snapshot "$SCREENS"
for s in 16 32 128 256 512; do
  sips -z $s $s "$SCREENS/icon.png" --out "$OUT/icon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$SCREENS/icon.png" --out "$OUT/icon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$OUT/icon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

sign_app "$APP"
XPC="$APP/Contents/XPCServices/pt.henrique.moneytree.bank.xpc"
MARKET="$APP/Contents/XPCServices/pt.henrique.moneytree.market.xpc"
bash Support/check-entitlements.sh "$MARKET" com.apple.security.app-sandbox com.apple.security.network.client
codesign --verify --strict "$MARKET"
bash Support/check-entitlements.sh "$APP" com.apple.security.app-sandbox com.apple.security.files.user-selected.read-write
bash Support/check-entitlements.sh "$XPC" com.apple.security.app-sandbox com.apple.security.network.client
codesign --verify --strict "$XPC"
codesign --verify --strict "$APP"
bash Support/check-app.sh "$APP"
"$APP/Contents/MacOS/MoneyTree" --selftest
if [[ "${NO_INSTALL:-}" == "1" ]]; then
  echo "Not installed (NO_INSTALL=1)"
  exit 0
fi
mkdir -p ~/Applications
rm -rf ~/Applications/MoneyTree.app
cp -R "$APP" ~/Applications/
echo "Installed in ~/Applications"
