#!/bin/bash
# check-app.sh APP_PATH
# Fails unless the built app and its two helpers meet the rules: hardened runtime, no
# debugging or unsafe-memory entitlements, no third-party code, and the main app shows
# only the web addresses listed below.
set -euo pipefail

app="${1:-}"
[[ -d "$app" ]] || { echo "check-app: no app bundle at '$app'" >&2; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd)"
xpc="$app/Contents/XPCServices/pt.henrique.moneytree.bank.xpc"
main="$app/Contents/MacOS/MoneyTree"
helper="$xpc/Contents/MacOS/BankHelper"
market_xpc="$app/Contents/XPCServices/pt.henrique.moneytree.market.xpc"
market="$market_xpc/Contents/MacOS/MarketHelper"
fail=0
bad() { echo "check-app: FAILED: $*" >&2; fail=1; }

# 1 and 2: hardened runtime and entitlements, for the app and both helpers.
for p in "$app" "$xpc" "$market_xpc"; do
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
for b in "$main" "$helper" "$market"; do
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

for d in "$app" "$xpc" "$market_xpc"; do
  if [[ -e "$d/Contents/Frameworks" ]]; then bad "$(basename "$d") has a Frameworks folder"; fi
done
dylibs="$(find "$app" -name '*.dylib')"
if [[ -n "$dylibs" ]]; then bad "bundle contains a dylib: $dylibs"; fi

# The bank helper keeps nothing: it may read and delete its old Keychain item, never write one.
if [[ -f "$helper" ]]; then
  imports="$(nm -u "$helper")"
  if grep -qE '_SecItem(Add|Update)$' <<<"$imports"; then
    bad "the bank helper can write to the Keychain (SecItemAdd or SecItemUpdate)"
  fi
fi

# The market helper has no business with the Keychain at all.
if [[ -f "$market" ]]; then
  imports="$(nm -u "$market")"
  if grep -q '_SecItem' <<<"$imports"; then
    bad "the market helper uses the Keychain (a SecItem function)"
  fi
fi

# 4: web addresses in the main app. Each line is an exact address, then a comment
# saying where the owner sees it. No wildcards.
allowed_urls() {
cat <<'LIST'
https://eodhd.com/register                         # PricesConnectSheet.swift "Register at EODHD"
https://enablebanking.com/sign-in/                 # BankConnect.swift "Open Enable Banking"; BankViews.swift "Open control panel"
https://enablebanking.com/data-sharing-consents/   # BankViews.swift "Open consents"
https://localhost/moneytree                        # BankProtocol.swift redirect; BankConnect.swift step text shown to the owner
https://www.cgd.pt/Site/Saldo-Positivo/guias-e-infografias/Documents/Infografia_mandamentos-contra-a-crise.pdf # PlanRules.swift source link, Plan "How this is worked out"
https://www.noticiasaominuto.com/economia/3002169/quer-ter-carteira-a-prova-de-imprevistos-as-dicas-do-banco-de-portugal # PlanRules.swift source link, Plan "How this is worked out"
https://www.doutorfinancas.pt/investimentos/o-que-o-investidor-deve-saber-antes-de-comecar-a-investir/ # PlanRules.swift source link, Plan "How this is worked out"
https://www.deco.proteste.pt/investe/depositos-certificados/pagamentos/artigos/2025/10/dez-dicas-financeiras-para-gerir-bem-o-dinheiro # PlanRules.swift source link, Plan "How this is worked out"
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
