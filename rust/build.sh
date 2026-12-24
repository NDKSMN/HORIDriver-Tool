#!/bin/bash
# Build "HORIDriver Tool.app" (Rust edition) with the command line tools only.
# Same app name, bundle id, icon and kext as the SwiftUI build; only the
# executable is different.
set -euo pipefail
cd "$(dirname "$0")"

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

export PATH="$HOME/.cargo/bin:$PATH"
cargo build --release

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "target/release/$EXE" "$APP/Contents/MacOS/$EXE"

# Same Info.plist as the SwiftUI edition (same app name, bundle id, version).
cp ../app/Resources/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp ../app/Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Bundle the kext so the app can install it without any separate download.
rm -rf "$APP/Contents/Resources/HORIGIPWheel.kext"
cp -R "$KEXT" "$APP/Contents/Resources/HORIGIPWheel.kext"

codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "built $APP"
