#!/bin/bash
# Install the boot helper (run as root; recommended if the wheel is not detected):
#  - loads HORIGIPWheel.kext if it is not loaded
#  - sets USB configuration 1 on the wheel so macOS publishes its interface
# Build driver/helper/wheel_config first (see driver/helper/README.md).
set -u
set -o pipefail
# Never take commands from user-writable /usr/local/bin as root.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
if [ "$(/usr/bin/id -u)" -ne 0 ]; then
    echo "run as root (for example: sudo bash driver/setup_helper.sh)" >&2
    exit 1
fi
HERE="$(cd "$(/usr/bin/dirname "$0")" && pwd)"
if [ -L "$HERE/helper/wheel_config" ] || [ ! -f "$HERE/helper/wheel_config" ] || [ ! -x "$HERE/helper/wheel_config" ]; then
    echo "missing $HERE/helper/wheel_config - build it first (see driver/helper/README.md)" >&2
    exit 1
fi
if [ -L "$HERE/daemon/horigipwheel-helper.sh" ] || [ ! -f "$HERE/daemon/horigipwheel-helper.sh" ]; then
    echo "missing $HERE/daemon/horigipwheel-helper.sh" >&2
    exit 1
fi
if [ -L "$HERE/daemon/com.local.horigipwheel.plist" ] || [ ! -f "$HERE/daemon/com.local.horigipwheel.plist" ]; then
    echo "missing $HERE/daemon/com.local.horigipwheel.plist" >&2
    exit 1
fi
PLIST=/Library/LaunchDaemons/com.local.horigipwheel.plist
# Root-owned directory outside /usr/local: an admin user can write /usr/local,
# and a root LaunchDaemon must never run files from a user-writable folder.
DIR="/Library/Application Support/HORIGIPWheel"
HELPER="$DIR/horigipwheel-helper.sh"
CONFIG="$DIR/wheel_config"

# Print the non-header dependency paths of a Mach-O file (spaces allowed).
otool_deps() {
    local out
    if ! /usr/bin/file -b "$1" 2>/dev/null | /usr/bin/grep -q 'Mach-O'; then
        return 1
    fi
    out="$(/usr/bin/otool -L "$1" 2>/dev/null)" || return 1
    printf '%s\n' "$out" | /usr/bin/awk 'NR > 1 { sub(/^[ \t]+/, ""); sub(/ \(compatibility version .*$/, ""); print }'
}

file_digest() {
    local d
    d="$(/usr/bin/shasum -a 256 "$1" 2>/dev/null | /usr/bin/awk '{ print $1 }')" || return 1
    if [ "${#d}" -ne 64 ]; then
        return 1
    fi
    case "$d" in
        *[!0-9a-f]*) return 1 ;;
    esac
    printf '%s\n' "$d"
}

# Refuse a symlink or an existing directory that is not root-owned and
# read-only for group and others BEFORE anything is copied into it.
if [ -L "$DIR" ]; then
    echo "unsafe helper directory $DIR (symbolic link); not installing the helper" >&2
    exit 1
fi
if [ -e "$DIR" ]; then
    OWNER="$(/usr/bin/stat -f '%u:%g:%Sp' "$DIR" 2>/dev/null)"
    if [ "$OWNER" != "0:0:drwxr-xr-x" ]; then
        echo "unsafe helper directory $DIR ($OWNER); not installing the helper" >&2
        exit 1
    fi
fi

# Snapshot every payload into a root-only folder first.  The checkout and the
# library paths can be swapped by the same user while sudo waits, so validate
# the snapshot against digests taken now and do all work from the snapshot.
TMP="$(/usr/bin/mktemp -d /private/tmp/horigipwheel-helper.XXXXXX)" || exit 1
trap '/bin/rm -rf "$TMP"' EXIT
NEW="$TMP/new"
/bin/mkdir -m 755 "$NEW" || exit 1

SRC_HELPER="$HERE/daemon/horigipwheel-helper.sh"
SRC_PLIST="$HERE/daemon/com.local.horigipwheel.plist"
SRC_CONFIG="$HERE/helper/wheel_config"
D_HELPER="$(file_digest "$SRC_HELPER")" || exit 1
D_PLIST="$(file_digest "$SRC_PLIST")" || exit 1
D_CONFIG="$(file_digest "$SRC_CONFIG")" || exit 1
/bin/cp "$SRC_HELPER" "$NEW/horigipwheel-helper.sh" || exit 1
/bin/cp "$SRC_PLIST" "$TMP/com.local.horigipwheel.plist" || exit 1
/bin/cp "$SRC_CONFIG" "$NEW/wheel_config" || exit 1
if [ "$(file_digest "$NEW/horigipwheel-helper.sh")" != "$D_HELPER" ] ||
   [ "$(file_digest "$TMP/com.local.horigipwheel.plist")" != "$D_PLIST" ] ||
   [ "$(file_digest "$NEW/wheel_config")" != "$D_CONFIG" ]; then
    echo "helper files changed while they were copied; not installing the helper" >&2
    exit 1
fi
if [ -n "$(/usr/bin/find "$NEW" ! -type f ! -type d -print -quit 2>/dev/null)" ] ||
   [ -L "$NEW/wheel_config" ] || [ -L "$NEW/horigipwheel-helper.sh" ]; then
    echo "helper files contain links or special files; not installing the helper" >&2
    exit 1
fi
if ! /usr/bin/file -b "$NEW/wheel_config" | /usr/bin/grep -q 'Mach-O'; then
    echo "wheel_config is not a Mach-O binary; not installing the helper" >&2
    exit 1
fi
/bin/chmod -R -N "$NEW" || exit 1
/usr/bin/xattr -cr "$NEW" || exit 1
/bin/chmod -N "$TMP/com.local.horigipwheel.plist" || exit 1
/usr/bin/xattr -cr "$TMP/com.local.horigipwheel.plist" || exit 1
/bin/chmod 755 "$NEW/horigipwheel-helper.sh" "$NEW/wheel_config" || exit 1
/bin/chmod 644 "$TMP/com.local.horigipwheel.plist" || exit 1

# A bundled dependency must be a single plain file name next to wheel_config:
# no slashes and no ".." (so @loader_path/../../Users/... is never accepted).
is_bundled_dep() {
    case "$1" in
        @loader_path/*) ;;
        *) return 1 ;;
    esac
    rest="${1#@loader_path/}"
    case "$rest" in
        ""|*/*|*..*) return 1 ;;
    esac
    return 0
}

# True only for a system library path with no "." or ".." components:
# /usr/lib/../../tmp/libevil.dylib must not count as a system library.
is_system_dep() {
    case "$1" in
        /usr/lib/*|/System/Library/*) ;;
        *) return 1 ;;
    esac
    case "/$1/" in
        *"/../"*|*"/./"*) return 1 ;;
    esac
    return 0
}

# wheel_config may link a non-system library such as Homebrew libusb.  A root
# daemon must never load a library from a user-writable folder: copy each
# non-system dependency into the root-owned folder and point wheel_config at
# the copy with @loader_path.  Build everything in $NEW first; the running
# service is stopped only after all checks pass.
DEPS="$(otool_deps "$NEW/wheel_config")" || {
    echo "could not inspect wheel_config dependencies" >&2
    exit 1
}
while IFS= read -r dep; do
    [ -z "$dep" ] && continue
    if is_system_dep "$dep"; then continue; fi
    if is_bundled_dep "$dep"; then continue; fi
    if [ ! -f "$dep" ]; then
        echo "missing library for wheel_config: $dep" >&2
        exit 1
    fi
    base="$(/usr/bin/basename "$dep")"
    case "$base" in
        ""|*/*|*..*) echo "unsafe library name for wheel_config: $dep" >&2; exit 1 ;;
    esac
    lib="$NEW/$base"
    D_DEP="$(file_digest "$dep")" || {
        echo "could not read library $dep" >&2
        exit 1
    }
    /bin/cp "$dep" "$lib" || exit 1
    if [ "$(file_digest "$lib")" != "$D_DEP" ]; then
        echo "library changed while it was copied: $dep" >&2
        exit 1
    fi
    /bin/chmod -R -N "$lib" || exit 1
    /usr/bin/xattr -cr "$lib" || exit 1
    /bin/chmod 755 "$lib" || exit 1
    /usr/bin/install_name_tool -change "$dep" "@loader_path/$base" "$NEW/wheel_config" || exit 1
    /usr/bin/install_name_tool -id "@loader_path/$base" "$lib" || exit 1
    /usr/bin/codesign --force --sign - "$lib" >/dev/null 2>&1 || {
        echo "could not sign the copied library $lib; not starting the helper" >&2
        exit 1
    }
    # The copied library itself may only depend on system libraries.
    SUBDEPS="$(otool_deps "$lib")" || {
        echo "could not inspect library $lib" >&2
        exit 1
    }
    while IFS= read -r sub; do
        [ -z "$sub" ] && continue
        if is_bundled_dep "$sub"; then continue; fi
        if ! is_system_dep "$sub"; then
            echo "library $lib depends on non-system library $sub; not starting the helper" >&2
            exit 1
        fi
    done <<< "$SUBDEPS"
done <<< "$DEPS"

# install_name_tool invalidates the code signature: sign the copy again.
/usr/bin/codesign --force --sign - "$NEW/wheel_config" >/dev/null 2>&1 || {
    echo "could not sign $NEW/wheel_config; not starting the helper" >&2
    exit 1
}
/bin/chmod 755 "$NEW/wheel_config" || exit 1
/bin/chmod -R -N "$NEW" || exit 1
/usr/bin/xattr -cr "$NEW" || exit 1

# Final dependency check on the root-owned staging copy.
FINAL_DEPS="$(otool_deps "$NEW/wheel_config")" || {
    echo "could not inspect wheel_config; not starting the helper" >&2
    exit 1
}
while IFS= read -r dep; do
    [ -z "$dep" ] && continue
    if is_system_dep "$dep"; then continue; fi
    case "$dep" in
        @loader_path/*)
            if ! is_bundled_dep "$dep"; then
                echo "unsafe bundled library path for wheel_config: $dep; not starting the helper" >&2
                exit 1
            fi
            bundled="$NEW/${dep#@loader_path/}"
            if [ ! -f "$bundled" ] || [ -L "$bundled" ]; then
                echo "missing bundled library for wheel_config: $dep; not starting the helper" >&2
                exit 1
            fi
            ;;
        *) echo "wheel_config still depends on user-writable library $dep; not starting the helper" >&2; exit 1 ;;
    esac
done <<< "$FINAL_DEPS"

# Stop any old copy first (including one that used /usr/local/libexec).
/bin/launchctl bootout system/com.local.horigipwheel 2>/dev/null || true
/bin/sleep 1
# /usr/local/libexec can be user-writable: only remove our two old files when
# it is a real directory, never through a symbolic link.
if [ -d /usr/local/libexec ] && [ ! -L /usr/local/libexec ]; then
    /bin/rm -f /usr/local/libexec/horigipwheel-helper.sh /usr/local/libexec/wheel_config
fi

# Replace the helper folder from the validated staging copy.
/bin/rm -rf "$DIR" || exit 1
/usr/bin/install -d -o root -g wheel -m 755 "$DIR" || exit 1
/bin/cp -R "$NEW/." "$DIR/" || exit 1
/usr/sbin/chown -R root:wheel "$DIR" || exit 1
/bin/chmod -R 755 "$DIR" || exit 1
/bin/chmod -R -N "$DIR" || exit 1
/usr/bin/xattr -cr "$DIR" || exit 1
/usr/bin/install -o root -g wheel -m 644 "$TMP/com.local.horigipwheel.plist" "$PLIST" || exit 1
/bin/chmod -N "$PLIST" || exit 1
/usr/bin/xattr -cr "$PLIST" || exit 1

# Check again after the copy: every file in the helper folder must be
# root-owned and read-only for group and others, and the plist must match.
OWNER="$(/usr/bin/stat -f '%u:%g:%Sp' "$DIR" 2>/dev/null)"
if [ -L "$DIR" ] || [ "$OWNER" != "0:0:drwxr-xr-x" ]; then
    echo "unsafe helper directory $DIR ($OWNER); not starting the helper" >&2
    exit 1
fi
for f in "$DIR"/*; do
    OWNER="$(/usr/bin/stat -f '%u:%g:%Sp' "$f" 2>/dev/null)"
    case "$OWNER" in
        0:0:-rwxr-xr-x) ;;
        *) echo "unsafe helper file $f ($OWNER); not starting the helper" >&2; exit 1 ;;
    esac
done
OWNER="$(/usr/bin/stat -f '%u:%g:%Sp' "$PLIST" 2>/dev/null)"
if [ "$OWNER" != "0:0:-rw-r--r--" ]; then
    echo "unsafe helper plist $PLIST ($OWNER); not starting the helper" >&2
    exit 1
fi

echo "=== (re)start helper service ==="
/bin/launchctl enable system/com.local.horigipwheel 2>&1 || true
if ! /bin/launchctl bootstrap system "$PLIST" 2>&1; then
    echo "could not start helper service" >&2
    exit 1
fi
/bin/sleep 1
if ! /bin/launchctl print system/com.local.horigipwheel >/dev/null 2>&1; then
    echo "helper service is not running" >&2
    exit 1
fi
/bin/launchctl print system/com.local.horigipwheel 2>&1 | /usr/bin/grep -E 'state =|path =|program =' | /usr/bin/head -5
echo "=== log ==="
/usr/bin/tail -5 /var/log/horigipwheel.log 2>/dev/null || true
exit 0
