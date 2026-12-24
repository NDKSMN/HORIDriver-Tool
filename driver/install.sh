#!/bin/bash
# Install (or reload) HORIGIPWheel.kext. Run as root (e.g. via approved elevation).
set -u
SRC="$(cd "$(dirname "$0")" && pwd)/build/HORIGIPWheel.kext"
DST=/Library/Extensions/HORIGIPWheel.kext

if [ ! -d "$SRC" ]; then echo "missing $SRC - build first"; exit 1; fi

echo "=== install to $DST ==="
if kmutil showloaded 2>/dev/null | grep -q 'com.local.HORIGIPWheel'; then
    echo "=== unload old copy ==="
    kmutil unload -z -b com.local.HORIGIPWheel -v 2>&1 || true
    sleep 1
fi
rm -rf "$DST"
cp -R "$SRC" "$DST"
chown -R root:wheel "$DST"
chmod -R 755 "$DST"

echo "=== load ==="
kmutil load -z -p "$DST" -v 2>&1
echo "load rc=$?"
sleep 2

echo "=== showloaded ==="
kmutil showloaded 2>/dev/null | grep -i 'HORIGIPWheel' || echo "HORIGIPWheel NOT loaded"
echo "=== service ==="
ioreg -r -c HORIGIPWheel -w0 2>&1 | head -3
