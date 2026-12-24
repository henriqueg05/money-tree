#!/bin/bash
# Colours and font sizes come only from MoneyUI. Fails, naming file and line, where a feature has its own.
set -euo pipefail
cd "$(dirname "$0")/.."

names='red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|white|black|gray|grey|primary|secondary|tertiary|quaternary|accentColor'
# A colour made or named outright: Color(...), Color.x, NSColor, or .red and its like without an owner.
colour="(^|[^A-Za-z0-9_])(Color\(|Color\.[a-z]|NSColor|CGColor)|(^|[^A-Za-z0-9_)])\.($names)([^A-Za-z0-9_]|$)"
# A size of type: .system(size:), .custom(), ofSize:, or a figure font asked for by number.
size='\.system\(size:|\.custom\(|ofSize:|figure\([0-9]'

found=0
grep -rnE "$colour" Sources/MoneyTree/Features Sources/MoneyTree/App/Shared || found=$?
[[ $found -le 1 ]] || exit "$found"
sized=0
grep -rnE "$size" Sources/MoneyTree/Features Sources/MoneyTree/App/Shared || sized=$?
[[ $sized -le 1 ]] || exit "$sized"
if [[ $found -eq 0 || $sized -eq 0 ]]; then
  echo "Style check failed: take colours and fonts from MoneyUI (Theme)." >&2
  exit 1
fi
