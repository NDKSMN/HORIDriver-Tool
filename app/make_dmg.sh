#!/bin/bash
# Builds dist/HORIDriverTool-<version>.dmg: a drag-to-Applications disk image.
# The window shows "HORIDriver Tool.app" next to an Applications folder shortcut.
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

echo "built $DMG"
