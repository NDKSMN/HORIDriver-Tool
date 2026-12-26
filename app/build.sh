#!/bin/bash
# Build "HORIDriver Tool.app" with the command line tools only (no Xcode).
set -euo pipefail
cd "$(dirname "$0")"

# The bundled kext (and the app binary target below) are x86_64 only.
if [ "$(uname -m)" != "x86_64" ]; then
  echo "x86_64 Mac only (the kext is x86_64)" >&2
  exit 1
fi

APPNAME="HORIDriver Tool"
EXE=HORIDriverTool
OUT=build
APP="$OUT/$APPNAME.app"

# The app bundles the kext, so the driver must be built first.  Check before
# the slow Swift compile so a missing kext fails fast.
KEXT=../driver/build/HORIGIPWheel.kext
if [ ! -d "$KEXT" ]; then
  echo "missing $KEXT - run driver/build.sh first" >&2
  exit 1
fi
if [ ! -f Resources/AppIcon.icns ]; then
  echo "missing Resources/AppIcon.icns - run app/make_icons.sh to generate it" >&2
  exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target x86_64-apple-macos14.0 \
  -framework SwiftUI -framework AppKit -framework IOKit -framework Combine \
  -framework UserNotifications \
  -o "$APP/Contents/MacOS/$EXE" \
  main.swift Models.swift DriverClient.swift AppLog.swift BackgroundAgent.swift \
  UpdateChecker.swift UpdateNotifier.swift AppModel.swift App.swift Components.swift \
  Views/RemapView.swift Views/SensitivityView.swift Views/TestView.swift Views/LogsView.swift

cp Resources/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Bundle the kext so the app can install it without any separate download.
rm -rf "$APP/Contents/Resources/HORIGIPWheel.kext"
cp -R "$KEXT" "$APP/Contents/Resources/HORIGIPWheel.kext"

codesign --force --sign - "$APP"
echo "built $APP"
