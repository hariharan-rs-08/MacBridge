#!/usr/bin/env bash
# Builds a release of the Mac app (roadmap Phase 8):
#   archive -> Developer ID signing with the hardened runtime -> notarization
#   -> stapling -> zip -> Sparkle appcast entry -> GitHub release draft.
# Without a "Developer ID Application" certificate in the Keychain it stops
# after the archive and says so (development-signed zip only).
#
# Needs (for the full path): a notarytool keychain profile named by
#   NOTARY_PROFILE (xcrun notarytool store-credentials), Sparkle's
#   sign_update on PATH or in SPARKLE_BIN, and gh for the draft release.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml | head -1)
OUT="build/release/$VERSION"
mkdir -p "$OUT"
scripts/bootstrap.sh >/dev/null

echo "==> Archive MacBridge $VERSION"
xcodebuild -project MacBridge.xcodeproj -scheme MacBridge-macOS -configuration Release \
  -archivePath "$OUT/MacBridge.xcarchive" archive | tail -3

if ! security find-identity -v -p codesigning | grep -q "Developer ID Application"; then
  echo "No Developer ID Application certificate: exporting a development-signed build only."
  ditto -c -k --keepParent "$OUT/MacBridge.xcarchive/Products/Applications/MacBridge.app" "$OUT/MacBridge-$VERSION-development.zip"
  echo "Wrote $OUT/MacBridge-$VERSION-development.zip"
  exit 0
fi

echo "==> Export with Developer ID"
cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>automatic</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$OUT/MacBridge.xcarchive" -exportPath "$OUT/export" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" | tail -2
APP="$OUT/export/MacBridge.app"
codesign --verify --deep --strict "$APP"
codesign -d --entitlements - "$APP" >/dev/null

echo "==> Notarize"
ZIP="$OUT/MacBridge-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "${NOTARY_PROFILE:-MacBridge}" --wait
xcrun stapler staple "$APP"
ditto -c -k --keepParent "$APP" "$ZIP"
spctl --assess --type execute -v "$APP"

echo "==> Sparkle appcast entry"
SIGN="${SPARKLE_BIN:+$SPARKLE_BIN/}sign_update"
if command -v "$SIGN" >/dev/null; then
  SIGNATURE=$("$SIGN" "$ZIP")
  LENGTH=$(stat -f%z "$ZIP")
  cat > "$OUT/appcast-item.xml" <<XML
<item>
  <title>MacBridge $VERSION</title>
  <sparkle:version>$VERSION</sparkle:version>
  <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
  <enclosure url="https://github.com/hariharan-rs-08/MacBridge/releases/download/v$VERSION/MacBridge-$VERSION.zip" length="$LENGTH" type="application/octet-stream" $SIGNATURE/>
</item>
XML
  echo "Wrote $OUT/appcast-item.xml (add it to appcast.xml)"
else
  echo "sign_update not found: skipped the appcast entry."
fi

echo "==> GitHub release draft"
if command -v gh >/dev/null; then
  gh release create "v$VERSION" "$ZIP" --draft --title "MacBridge $VERSION" --notes "See docs/user-guide.md."
fi
