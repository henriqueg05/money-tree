#!/bin/bash
# check-entitlements.sh SIGNED_PATH KEY...
# Fails unless the signature carries exactly the named entitlements, each set to true.
set -euo pipefail
path="$1"; shift
[[ $# -gt 0 ]]
want="$({ printf '<plist version="1.0"><dict>'; printf '<key>%s</key><true/>' "$@"; printf '</dict></plist>'; } | plutil -convert xml1 -o - -)"
got="$(codesign -d --entitlements - --xml "$path" 2>/dev/null | plutil -convert xml1 -o - - 2>/dev/null)" || got=""
if [[ -z "$want" || -z "$got" || "$got" != "$want" ]]; then
  echo "Wrong entitlements on $path. Wanted exactly: $*. Found:" >&2
  echo "${got:-(none could be read)}" >&2
  exit 1
fi
echo "Entitlements of $(basename "$path"): $*"
