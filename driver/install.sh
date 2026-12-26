#!/bin/bash
# Install (or reload) HORIGIPWheel.kext. Run as root (e.g. via approved elevation).
set -u
# Never take commands from user-writable /usr/local/bin as root.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
if [ "$(/usr/bin/id -u)" -ne 0 ]; then
    echo "run as root (for example: sudo bash driver/install.sh)" >&2
    exit 1
fi
SRC="$(cd "$(/usr/bin/dirname "$0")" && pwd)/build/HORIGIPWheel.kext"
DST=/Library/Extensions/HORIGIPWheel.kext

if [ ! -d "$SRC" ]; then echo "missing $SRC - build first"; exit 1; fi

echo "=== install to $DST ==="
if /usr/bin/kmutil showloaded 2>/dev/null | /usr/bin/grep -q 'com.local.HORIGIPWheel'; then
    echo "=== unload old copy ==="
    /usr/bin/kmutil unload -z -b com.local.HORIGIPWheel -v 2>&1 || true
    /bin/sleep 1
fi
/bin/rm -rf "$DST"
/bin/cp -R "$SRC" "$DST"
/usr/sbin/chown -R root:wheel "$DST"
/bin/chmod -R 755 "$DST"
/bin/chmod -R -N "$DST" 2>/dev/null || true
/usr/bin/xattr -cr "$DST" 2>/dev/null || true

echo "=== load ==="
/usr/bin/kmutil load -z -p "$DST" -v 2>&1
echo "load rc=$?"
/bin/sleep 2

echo "=== showloaded ==="
/usr/bin/kmutil showloaded 2>/dev/null | /usr/bin/grep -i 'HORIGIPWheel' || echo "HORIGIPWheel NOT loaded"
echo "=== service ==="
/usr/sbin/ioreg -r -c HORIGIPWheel -w0 2>&1 | /usr/bin/head -3
