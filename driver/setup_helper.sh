#!/bin/bash
# Install the boot helper (run as root; recommended if the wheel is not detected):
#  - loads HORIGIPWheel.kext if it is not loaded
#  - sets USB configuration 1 on the wheel so macOS publishes its interface
# Build driver/helper/wheel_config first (see driver/helper/README.md).
set -u
if [ "$(/usr/bin/id -u)" -ne 0 ]; then
    echo "run as root (for example: sudo bash driver/setup_helper.sh)" >&2
    exit 1
fi
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ ! -x "$HERE/helper/wheel_config" ]; then
    echo "missing $HERE/helper/wheel_config - build it first (see driver/helper/README.md)" >&2
    exit 1
fi
PLIST=/Library/LaunchDaemons/com.local.horigipwheel.plist
# Root-owned directory outside /usr/local: an admin user can write /usr/local,
# and a root LaunchDaemon must never run files from a user-writable folder.
DIR="/Library/Application Support/HORIGIPWheel"
HELPER="$DIR/horigipwheel-helper.sh"
CONFIG="$DIR/wheel_config"

# Stop any old copy first (including one that used /usr/local/libexec).
launchctl bootout system/com.local.horigipwheel 2>/dev/null || true
sleep 1
/bin/rm -f /usr/local/libexec/horigipwheel-helper.sh /usr/local/libexec/wheel_config

/usr/bin/install -d -o root -g wheel -m 755 "$DIR" || exit 1
/usr/bin/install -o root -g wheel -m 755 "$HERE/daemon/horigipwheel-helper.sh" "$HELPER" || exit 1
/usr/bin/install -o root -g wheel -m 755 "$HERE/helper/wheel_config" "$CONFIG" || exit 1
/usr/bin/install -o root -g wheel -m 644 "$HERE/daemon/com.local.horigipwheel.plist" "$PLIST" || exit 1

# Refuse to start if the directory or the binaries are not root-owned and
# read-only for group and others.
OWNER="$(/usr/bin/stat -f '%u:%g:%Sp' "$DIR" 2>/dev/null)"
if [ "$OWNER" != "0:0:drwxr-xr-x" ]; then
    echo "unsafe helper directory $DIR ($OWNER); not starting the helper" >&2
    exit 1
fi
for f in "$HELPER" "$CONFIG"; do
    OWNER="$(/usr/bin/stat -f '%u:%g:%Sp' "$f" 2>/dev/null)"
    case "$OWNER" in
        0:0:-rwxr-xr-x) ;;
        *) echo "unsafe helper file $f ($OWNER); not starting the helper" >&2; exit 1 ;;
    esac
done

echo "=== (re)start helper service ==="
launchctl enable system/com.local.horigipwheel 2>&1 || true
launchctl bootstrap system "$PLIST" 2>&1
sleep 1
launchctl print system/com.local.horigipwheel 2>&1 | grep -E 'state =|path =|program =' | head -5
echo "=== log ==="
tail -5 /var/log/horigipwheel.log 2>/dev/null || true
