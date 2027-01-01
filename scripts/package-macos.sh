#!/bin/bash
# Builds the zrowui GUI (`digupui.main`) as a macOS app bundle and packages it into a DMG.
#
#   scripts/package-macos.sh                       # ad-hoc signed, dist/DigUp-<version>.dmg
#   SIGN_ID="Developer ID Application: ..." NOTARY_PROFILE=DigUp scripts/package-macos.sh
#
# NOTARY_PROFILE names notarytool credentials saved once with
#   xcrun notarytool store-credentials DigUp --apple-id you@example.com --team-id TEAMID
# (use an app-specific password from appleid.apple.com). With SIGN_ID + NOTARY_PROFILE the app
# and the DMG are signed with the hardened runtime, notarized and stapled, so a copy dragged
# out of the DMG passes Gatekeeper offline.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-$(sed -n 's/^[[:space:]]*version:[[:space:]]*"\([^"]*\)".*/\1/p' package.blood | head -1)}"
VERSION="${VERSION:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
APP_NAME="DigUp"
BUNDLE_ID="com.digup.blood"
OUT="dist"
APP="$OUT/$APP_NAME.app"
DMG="$OUT/$APP_NAME-$VERSION.dmg"
BLOOD="${BLOOD:-blood}"

echo "==> Building $APP_NAME $VERSION ($BUILD_NUMBER)"
rm -rf "$APP" "$DMG"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

"$BLOOD" build --release digupui.main -o "$APP/Contents/MacOS/$APP_NAME"

echo "==> Writing Info.plist"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleDisplayName</key>
	<string>$APP_NAME</string>
	<key>CFBundleExecutable</key>
	<string>$APP_NAME</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>$BUNDLE_ID</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$APP_NAME</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>$BUILD_NUMBER</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.productivity</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSDesktopFolderUsageDescription</key>
	<string>DigUp indexes the folders you choose so you can search them by describing what's inside. Everything stays on this Mac.</string>
	<key>NSDocumentsFolderUsageDescription</key>
	<string>DigUp indexes the folders you choose so you can search them by describing what's inside. Everything stays on this Mac.</string>
	<key>NSDownloadsFolderUsageDescription</key>
	<string>DigUp indexes the folders you choose so you can search them by describing what's inside. Everything stays on this Mac.</string>
	<key>NSRemovableVolumesUsageDescription</key>
	<string>DigUp indexes the folders you choose so you can search them by describing what's inside. Everything stays on this Mac.</string>
</dict>
</plist>
PLIST

echo "==> Drawing app icon"
if [[ -x scripts/make-icon.py ]]; then
  scripts/make-icon.py "$APP/Contents/Resources/AppIcon.icns" >/dev/null
else
  python3 scripts/make-icon.py "$APP/Contents/Resources/AppIcon.icns" >/dev/null
fi

if [[ -n "${SIGN_ID:-}" ]]; then
  echo "==> Signing with $SIGN_ID (hardened runtime)"
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_ID" "$APP"
else
  echo "==> Ad-hoc signing"
  codesign --force --deep --sign - "$APP"
fi
codesign --verify --strict --deep --verbose=2 "$APP"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  if [[ -z "${SIGN_ID:-}" ]]; then
    echo "NOTARY_PROFILE is set but SIGN_ID is not: notarization needs a Developer ID signature" >&2
    exit 1
  fi
  echo "==> Notarizing the app"
  ditto -c -k --keepParent "$APP" "$OUT/$APP_NAME.zip"
  xcrun notarytool submit "$OUT/$APP_NAME.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "$OUT/$APP_NAME.zip"
fi

echo "==> Building DMG"
STAGE="$OUT/dmg"
rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
rm -rf "$STAGE"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "==> Signing and notarizing the DMG"
  codesign --force --sign "$SIGN_ID" --timestamp "$DMG"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
fi

echo "==> Done: $DMG ($(du -h "$DMG" | cut -f1))"
