#!/bin/bash
# Build "HORIDriver Tool.app" (Rust edition) with the command line tools only.
# Same app name, bundle id, icon and kext as the SwiftUI build; only the
# executable is different.
set -euo pipefail
cd "$(dirname "$0")"

# The bundled kext is x86_64 only; do not build an arm64 app around it.
if [ "$(uname -m)" != "x86_64" ]; then
  echo "x86_64 Mac only (the kext is x86_64)" >&2
  exit 1
fi

APPNAME="HORIDriver Tool"
EXE=HORIDriverTool
OUT=build
APP="$OUT/$APPNAME.app"

KEXT=../driver/build/HORIGIPWheel.kext
if [ ! -d "$KEXT" ]; then
  echo "missing $KEXT - run driver/build.sh first" >&2
  exit 1
fi
if [ ! -f ../app/Resources/AppIcon.icns ]; then
  echo "missing app/Resources/AppIcon.icns - run app/make_icons.sh to generate it" >&2
  exit 1
fi

# Remove the old bundle before compiling so a failed build never leaves a
# stale app for make_dmg.sh to package.
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

export PATH="$HOME/.cargo/bin:$PATH"
cargo build --release --locked
cp "target/release/$EXE" "$APP/Contents/MacOS/$EXE"

# Same Info.plist base as the SwiftUI edition (same app name, bundle id,
# version); only the edition marker differs so updaters can reject a swapped zip.
cp ../app/Resources/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Delete :HORIEdition' "$APP/Contents/Info.plist" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c 'Add :HORIEdition string rust' "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp ../app/Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Bundle the kext so the app can install it without any separate download.
rm -rf "$APP/Contents/Resources/HORIGIPWheel.kext"
cp -R "$KEXT" "$APP/Contents/Resources/HORIGIPWheel.kext"

codesign --force --sign - "$APP"
echo "built $APP"
