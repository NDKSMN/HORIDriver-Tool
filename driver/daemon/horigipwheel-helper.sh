#!/bin/bash
# Keeps the HORI Racing Wheel Overdrive working:
#  - loads HORIGIPWheel.kext if it is not loaded
#  - sets USB configuration 1 on the wheel (macOS needs this to publish the
#    USB interface, also after a replug) so the driver can match it and run
#    the Xbox GIP handshake (lights on, controller appears).
KEXT=/Library/Extensions/HORIGIPWheel.kext
CONFIG=/usr/local/libexec/wheel_config
LOG=/var/log/horigipwheel.log

i=0
while true; do
    if [ $((i % 10)) -eq 0 ]; then
        if ! /usr/bin/kmutil showloaded 2>/dev/null | /usr/bin/grep -q 'com.local.HORIGIPWheel'; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') loading kext" >> "$LOG"
            /usr/bin/kmutil load -z -p "$KEXT" >> "$LOG" 2>&1
        fi
    fi
    [ -x "$CONFIG" ] && "$CONFIG" >/dev/null 2>&1
    i=$((i + 1))
    sleep 2
done
