#!/bin/bash
# Install the boot helper (run as root; recommended if the wheel is not detected):
#  - loads HORIGIPWheel.kext if it is not loaded
#  - sets USB configuration 1 on the wheel so macOS publishes its interface
# Build driver/helper/wheel_config first (see driver/helper/README.md).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ ! -x "$HERE/helper/wheel_config" ]; then
    echo "missing $HERE/helper/wheel_config - build it first (see driver/helper/README.md)" >&2
    exit 1
fi
PLIST=/Library/LaunchDaemons/com.local.horigipwheel.plist
HELPER=/usr/local/libexec/horigipwheel-helper.sh
CONFIG=/usr/local/libexec/wheel_config

mkdir -p /usr/local/libexec
cp "$HERE/daemon/horigipwheel-helper.sh" "$HELPER"
cp "$HERE/helper/wheel_config" "$CONFIG"
chown root:wheel "$HELPER" "$CONFIG"
chmod 755 "$HELPER" "$CONFIG"

cp "$HERE/daemon/com.local.horigipwheel.plist" "$PLIST"
chown root:wheel "$PLIST"
chmod 644 "$PLIST"

echo "=== (re)start helper service ==="
launchctl bootout system/com.local.horigipwheel 2>/dev/null || true
sleep 1
launchctl enable system/com.local.horigipwheel 2>&1 || true
launchctl bootstrap system "$PLIST" 2>&1
sleep 1
launchctl print system/com.local.horigipwheel 2>&1 | grep -E 'state =|path =|program =' | head -5
echo "=== log ==="
tail -5 /var/log/horigipwheel.log 2>/dev/null || true
