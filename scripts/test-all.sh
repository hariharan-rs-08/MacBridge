#!/usr/bin/env bash
# Run `swift test` for every package. Uses `xcrun swift` so the active Xcode's
# toolchain is used even if a TOOLCHAINS override points elsewhere.
set -euo pipefail
cd "$(dirname "$0")/.."

failed=()
for manifest in Packages/*/Package.swift; do
  pkg="$(dirname "$manifest")"
  echo "==> $(basename "$pkg")"
  if ! xcrun swift test --package-path "$pkg" --quiet; then
    failed+=("$(basename "$pkg")")
  fi
done

if (( ${#failed[@]} )); then
  echo "Tests failed in: ${failed[*]}" >&2
  exit 1
fi
echo "All package tests passed."
