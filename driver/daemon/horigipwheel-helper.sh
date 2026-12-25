#!/bin/bash
# Keeps the HORI Racing Wheel Overdrive working:
#  - loads HORIGIPWheel.kext if it is not loaded
#  - sets USB configuration 1 on the wheel (macOS needs this to publish the
#    USB interface, also after a replug) so the driver can match it and run
#    the Xbox GIP handshake (lights on, controller appears).
# Fixed PATH: never run tools from user-writable folders as root.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
KEXT=/Library/Extensions/HORIGIPWheel.kext
DIR="/Library/Application Support/HORIGIPWheel"
CONFIG="$DIR/wheel_config"
LOG=/var/log/horigipwheel.log

run_config() {
    # Only run a root-owned binary with no group/other write bits.
    local owner mode
    owner="$(/usr/bin/stat -f '%u' "$CONFIG" 2>/dev/null)" || return 0
    mode="$(/usr/bin/stat -f '%Lp' "$CONFIG" 2>/dev/null)" || return 0
    if [ "$owner" = "0" ] && [ $((0$mode & 022)) -eq 0 ]; then
        "$CONFIG" >/dev/null 2>&1
    fi
}

i=0
while true; do
    if [ $((i % 10)) -eq 0 ]; then
        if ! /usr/bin/kmutil showloaded 2>/dev/null | /usr/bin/grep -q 'com.local.HORIGIPWheel'; then
            echo "$(/bin/date '+%Y-%m-%d %H:%M:%S') loading kext" >> "$LOG"
            /usr/bin/kmutil load -z -p "$KEXT" >> "$LOG" 2>&1
        fi
    fi
    run_config
    i=$((i + 1))
    /bin/sleep 2
done
