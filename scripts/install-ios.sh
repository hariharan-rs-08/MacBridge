#!/usr/bin/env bash
# Builds the iPhone/iPad app with your development team and installs it on
# a connected device (decision log: development builds, no TestFlight).
#   scripts/install-ios.sh            # the first connected device
#   scripts/install-ios.sh <device>   # a device ID from `xcrun devicectl list devices`
# Development builds expire with their provisioning profile; the app warns
# 14 days before. Run this again to renew.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/bootstrap.sh >/dev/null
DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | awk '/available|connected/ && $0 !~ /Name/ {print $3; exit}')}"
[ -n "$DEVICE" ] || { echo "No device found. Connect and unlock the iPhone, then try again."; exit 1; }
DERIVED=build/ios-device
xcodebuild -project MacBridge.xcodeproj -scheme MacBridge-iOS -configuration Release \
  -destination "generic/platform=iOS" -derivedDataPath "$DERIVED" -allowProvisioningUpdates build | tail -2
APP=$(find "$DERIVED/Build/Products" -name MacBridge.app -path "*iphoneos*" | head -1)
xcrun devicectl device install app --device "$DEVICE" "$APP"
echo "Installed on $DEVICE."
