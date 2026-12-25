#!/bin/bash
# Builds dist/HORIDriverTool-<version>.dmg (a drag-to-Applications disk image;
# the window shows "HORIDriver Tool.app" next to an Applications shortcut) and
# dist/HORIDriverTool-<version>.zip (the package the built-in updater installs).
set -euo pipefail
cd "$(dirname "$0")"

APP="build/HORIDriver Tool.app"
if [ ! -d "$APP" ]; then
  echo "missing $APP - run app/build.sh first" >&2
  exit 1
fi
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
DIST=../dist
DMG="$DIST/HORIDriverTool-$VERSION.dmg"
ZIP="$DIST/HORIDriverTool-$VERSION.zip"
mkdir -p "$DIST"

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/root"
/usr/bin/ditto "$APP" "$STAGE/root/HORIDriver Tool.app"
ln -s /Applications "$STAGE/root/Applications"

# Read-only compressed DMG.  When opened, Finder shows the app and the
# Applications shortcut in one window.
/usr/bin/hdiutil create \
  -volname "HORIDriver Tool $VERSION" \
  -srcfolder "$STAGE/root" \
  -ov -format UDZO "$DMG" >/dev/null

# Zip for the built-in updater (ditto keeps the bundle and code signature).
rm -f "$ZIP"
/usr/bin/ditto -c -k --keepParent "$APP" "$ZIP"

echo "built $DMG"
echo "built $ZIP"
