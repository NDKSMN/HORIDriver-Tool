#!/bin/bash
# Builds dist/HORIDriverTool_Rust.dmg and dist/HORIDriverTool_Rust.zip.
# The app inside is "HORIDriver Tool.app" with the same name, icon and bundle
# id as the SwiftUI edition; the _Rust suffix only marks the package so the
# Rust edition updates itself from it.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/HORIDriver Tool.app"
if [ ! -d "$APP" ]; then
  echo "missing $APP - run rust/build.sh first" >&2
  exit 1
fi
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
DIST=../dist
DMG="$DIST/HORIDriverTool_Rust.dmg"
ZIP="$DIST/HORIDriverTool_Rust.zip"
mkdir -p "$DIST"

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/root"
/usr/bin/ditto "$APP" "$STAGE/root/HORIDriver Tool.app"
ln -s /Applications "$STAGE/root/Applications"

# Read-only compressed DMG for people who drag the app to Applications.
/usr/bin/hdiutil create \
  -volname "HORIDriver Tool $VERSION (Rust)" \
  -srcfolder "$STAGE/root" \
  -ov -format UDZO "$DMG" >/dev/null

# Zip for the built-in updater (ditto keeps the bundle and code signature).
rm -f "$ZIP"
/usr/bin/ditto -c -k --keepParent "$APP" "$ZIP"

echo "built $DMG"
echo "built $ZIP"
