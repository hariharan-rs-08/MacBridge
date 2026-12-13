#!/usr/bin/env bash
# Generate MacBridge.xcodeproj from project.yml.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen is not installed. Install it with: brew install xcodegen" >&2
  exit 1
fi

xcodegen generate --spec project.yml
echo "Open MacBridge.xcodeproj, or build with xcodebuild."
