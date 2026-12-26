#!/bin/bash
# Install (or reload) HORIGIPWheel.kext. Run as root (e.g. via approved elevation).
set -u
set -o pipefail
# Never take commands from user-writable /usr/local/bin as root.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
if [ "$(/usr/bin/id -u)" -ne 0 ]; then
    echo "run as root (for example: sudo bash driver/install.sh)" >&2
    exit 1
fi
SRC="$(cd "$(/usr/bin/dirname "$0")" && pwd)/build/HORIGIPWheel.kext"
DST=/Library/Extensions/HORIGIPWheel.kext

if [ -L "$SRC" ] || [ ! -d "$SRC" ]; then echo "missing $SRC - build first"; exit 1; fi
if [ ! -f "$SRC/Contents/Info.plist" ]; then echo "$SRC is not a kext bundle"; exit 1; fi
if [ -n "$(/usr/bin/find "$SRC" ! -type f ! -type d -print -quit 2>/dev/null)" ]; then
    echo "The kext files contain links or special files. Nothing was installed." >&2
    exit 1
fi
digest_tree() {
    ( set -o pipefail
      cd "$1" 2>/dev/null || exit 1
      /usr/bin/find . -type f -print0 | LC_ALL=C /usr/bin/sort -z | /usr/bin/xargs -0 /usr/bin/shasum -a 256 | /usr/bin/shasum -a 256 | /usr/bin/awk '{print $1}' )
}
D_BEFORE="$(digest_tree "$SRC")" || exit 1
if [ "${#D_BEFORE}" -ne 64 ]; then echo "could not hash $SRC" >&2; exit 1; fi
case "$D_BEFORE" in *[!0-9a-f]*) echo "could not hash $SRC" >&2; exit 1 ;; esac

# Copy the user-writable build tree into a root-only snapshot, check it again,
# and do the install from the verified snapshot only.
TMP="$(/usr/bin/mktemp -d /private/tmp/horigipwheel-install.XXXXXX)" || exit 1
trap '/bin/rm -rf "$TMP"' EXIT
SNAP="$TMP/kext"
/bin/cp -R "$SRC" "$SNAP" || exit 1
if [ -L "$SNAP" ] || [ -n "$(/usr/bin/find "$SNAP" ! -type f ! -type d -print -quit 2>/dev/null)" ]; then
    echo "The kext files contain links or special files. Nothing was installed." >&2
    exit 1
fi
D_AFTER="$(digest_tree "$SNAP")" || exit 1
if [ "$D_BEFORE" != "$D_AFTER" ]; then
    echo "The kext files changed while they were copied. Nothing was installed." >&2
    exit 1
fi
/bin/chmod -R -N "$SNAP" || exit 1
/usr/bin/xattr -cr "$SNAP" || exit 1

echo "=== install to $DST ==="
if /usr/bin/kmutil showloaded 2>/dev/null | /usr/bin/grep -q 'com.local.HORIGIPWheel'; then
    echo "=== unload old copy ==="
    /usr/bin/kmutil unload -z -b com.local.HORIGIPWheel -v 2>&1 || true
    /bin/sleep 1
fi
if [ -L "$DST" ]; then
    /bin/rm -f "$DST" || exit 1
else
    /bin/rm -rf "$DST" || exit 1
fi
/bin/cp -R "$SNAP" "$DST" || exit 1
/usr/sbin/chown -R root:wheel "$DST" || exit 1
/bin/chmod -R 755 "$DST" || exit 1
/bin/chmod -R -N "$DST" || exit 1
/usr/bin/xattr -cr "$DST" || exit 1

echo "=== load ==="
LOAD_OUT="$(/usr/bin/kmutil load -z -p "$DST" -v 2>&1)"
LOAD_RC=$?
printf '%s\n' "$LOAD_OUT"
echo "load rc=$LOAD_RC"
NEEDS_REBOOT=0
if printf '%s' "$LOAD_OUT" | /usr/bin/grep -q "requires a reboot"; then
    NEEDS_REBOOT=1
fi
if [ "$LOAD_RC" -ne 0 ] && [ "$NEEDS_REBOOT" -ne 1 ]; then
    echo "kext load failed" >&2
    exit "$LOAD_RC"
fi
/bin/sleep 2

echo "=== showloaded ==="
if [ "$NEEDS_REBOOT" -eq 1 ]; then
    echo "HORIGIPWheel requires a reboot to load"
else
    if /usr/bin/kmutil showloaded 2>/dev/null | /usr/bin/grep -i 'HORIGIPWheel'; then
        :
    else
        echo "HORIGIPWheel NOT loaded" >&2
        exit 1
    fi
fi
echo "=== service ==="
/usr/sbin/ioreg -r -c HORIGIPWheel -w0 2>&1 | /usr/bin/head -3
exit 0
