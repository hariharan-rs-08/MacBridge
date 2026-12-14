#!/usr/bin/env bash
# Records Instruments traces of the Mac app (roadmap Phase 8: CPU, memory,
# energy). Build the app first (signed, so the Keychain works), connect an
# iPhone, then run:  scripts/profile-mac.sh /path/to/MacBridge.app [seconds]
# Traces land in build/profiles/; open them in Instruments.
set -euo pipefail
APP="${1:?path to MacBridge.app}"
SECONDS_TO_RECORD="${2:-120}"
OUT="$(cd "$(dirname "$0")/.." && pwd)/build/profiles/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
for template in "Time Profiler" "Allocations" "Energy Log"; do
  name=$(echo "$template" | tr ' ' '-')
  echo "==> $template ($SECONDS_TO_RECORD s)"
  xcrun xctrace record --template "$template" --time-limit "${SECONDS_TO_RECORD}s" \
    --output "$OUT/$name.trace" --launch -- "$APP/Contents/MacOS/MacBridge" || echo "($template not available here)"
done
echo "Traces in $OUT"
