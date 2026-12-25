# Sourced by build.sh and check.sh: makes the app bundle with its two helpers, and signs it.

# bundle_app BIN_DIR APP
bundle_app() {
  local bin="$1" app="$2"
  local xpc="$app/Contents/XPCServices/pt.henrique.moneytree.bank.xpc"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$xpc/Contents/MacOS"
  cp "$bin/MoneyTree" "$app/Contents/MacOS/MoneyTree"
  cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Money Tree</string>
<key>CFBundleDisplayName</key><string>Money Tree</string>
<key>CFBundleIdentifier</key><string>pt.henrique.moneytree</string>
<key>CFBundleExecutable</key><string>MoneyTree</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.finance</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

  # The bank and market helpers: the only parts with a network permission.
  cp "$bin/BankHelper" "$xpc/Contents/MacOS/BankHelper"
  cat > "$xpc/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Money Tree Bank</string>
<key>CFBundleIdentifier</key><string>pt.henrique.moneytree.bank</string>
<key>CFBundleExecutable</key><string>BankHelper</string>
<key>CFBundlePackageType</key><string>XPC!</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<!-- JoinExistingSession: without it the helper cannot use the login Keychain (error -25308). -->
<key>XPCService</key><dict><key>ServiceType</key><string>Application</string><key>JoinExistingSession</key><true/></dict>
</dict></plist>
PLIST

  local market="$app/Contents/XPCServices/pt.henrique.moneytree.market.xpc"
  mkdir -p "$market/Contents/MacOS"
  cp "$bin/MarketHelper" "$market/Contents/MacOS/MarketHelper"
  cat > "$market/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Money Tree Market</string>
<key>CFBundleIdentifier</key><string>pt.henrique.moneytree.market</string>
<key>CFBundleExecutable</key><string>MarketHelper</string>
<key>CFBundlePackageType</key><string>XPC!</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>XPCService</key><dict><key>ServiceType</key><string>Application</string></dict>
</dict></plist>
PLIST
}

# sign_app APP
sign_app() {
  local app="$1"
  local xpc="$app/Contents/XPCServices/pt.henrique.moneytree.bank.xpc"
  # Inside out: signing the app seals the helpers' signatures.
  codesign --force --sign - --options runtime --entitlements Support/BankHelper.entitlements "$xpc"
  codesign --force --sign - --options runtime --entitlements Support/MarketHelper.entitlements \
    "$app/Contents/XPCServices/pt.henrique.moneytree.market.xpc"
  codesign --force --sign - --options runtime --entitlements Support/MoneyTree.entitlements "$app"
}
