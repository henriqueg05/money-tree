#!/bin/bash
# check-app.sh APP_PATH
# Fails unless the built app and its bank helper meet the rules: hardened runtime, no
# debugging or unsafe-memory entitlements, no third-party code, and the main app shows
# only the web addresses listed below.
set -euo pipefail

app="${1:-}"
[[ -d "$app" ]] || { echo "check-app: no app bundle at '$app'" >&2; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd)"
xpc="$app/Contents/XPCServices/pt.henrique.moneytree.bank.xpc"
main="$app/Contents/MacOS/MoneyTree"
helper="$xpc/Contents/MacOS/BankHelper"
fail=0
bad() { echo "check-app: FAILED: $*" >&2; fail=1; }

# 1 and 2: hardened runtime and entitlements, for the app and the bank helper.
for p in "$app" "$xpc"; do
  name="$(basename "$p")"
  info="$(codesign -d --verbose=4 "$p" 2>&1 || true)"
  if ! grep -q 'flags=.*runtime' <<<"$info"; then
    bad "$name: hardened runtime is off (no 'runtime' in codesign flags)"
  fi
  ent="$(codesign -d --entitlements - --xml "$p" 2>/dev/null || true)"
  for k in get-task-allow com.apple.security.cs.disable-library-validation \
           com.apple.security.cs.allow-dyld-environment-variables \
           com.apple.security.cs.allow-unsigned-executable-memory; do
    if grep -qF "$k" <<<"$ent"; then
      bad "$name: forbidden entitlement $k"
    fi
  done
done

# 3: no third-party code.
for b in "$main" "$helper"; do
  if [[ ! -f "$b" ]]; then bad "missing binary $b"; continue; fi
  deps="$(otool -L "$b" | awk 'NR > 1 {print $1}')"
  while read -r dep; do
    [[ -z "$dep" ]] && continue
    case "$dep" in
      /System/*|/usr/lib/*|@rpath/libswift*) ;;
      *) bad "$(basename "$b") links to $dep" ;;
    esac
  done <<<"$deps"
done

if [[ ! -f "$root/Package.swift" ]]; then
  bad "no Package.swift to check for package dependencies"
elif grep -qF '.package(' "$root/Package.swift"; then
  bad "Package.swift adds a package dependency"
fi

for d in "$app" "$xpc"; do
  if [[ -e "$d/Contents/Frameworks" ]]; then bad "$(basename "$d") has a Frameworks folder"; fi
done
dylibs="$(find "$app" -name '*.dylib')"
if [[ -n "$dylibs" ]]; then bad "bundle contains a dylib: $dylibs"; fi

# 4: web addresses in the main app. Each line is an exact address, then a comment
# saying where the owner sees it. No wildcards.
allowed_urls() {
cat <<'LIST'
https://enablebanking.com/sign-in/                 # BankConnect.swift "Open Enable Banking"; BankViews.swift "Open control panel"
https://enablebanking.com/data-sharing-consents/   # BankViews.swift "Open consents"
https://localhost/moneytree                        # BankProtocol.swift redirect; BankConnect.swift step text shown to the owner
LIST
}
allow="$(allowed_urls | sed 's/[[:space:]]*#.*$//' | grep -v '^$' || true)"

strings_out="$(strings -a "$main")"
urls="$(grep -Eo 'https?://[^[:space:]"<>\\]+' <<<"$strings_out" | sed 's/[.,;:!)]*$//' | sort -u || true)"
while IFS= read -r u; do
  [[ -z "$u" ]] && continue
  if ! grep -qxF "$u" <<<"$allow"; then
    bad "main app contains a web address not on the allow list: $u"
  fi
done <<<"$urls"

if (( fail )); then
  echo "check-app: $(basename "$app") did not pass" >&2
  exit 1
fi
echo "check-app: $(basename "$app") passed (runtime, entitlements, libraries, addresses)"
