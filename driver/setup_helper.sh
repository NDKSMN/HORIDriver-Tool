#!/bin/bash
# Install the boot helper (run as root; recommended if the wheel is not detected):
#  - loads HORIGIPWheel.kext if it is not loaded
#  - sets USB configuration 1 on the wheel so macOS publishes its interface
# Build driver/helper/wheel_config first (see driver/helper/README.md).
set -u
# Never take commands from user-writable /usr/local/bin as root.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
if [ "$(/usr/bin/id -u)" -ne 0 ]; then
    echo "run as root (for example: sudo bash driver/setup_helper.sh)" >&2
    exit 1
fi
HERE="$(cd "$(/usr/bin/dirname "$0")" && pwd)"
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

# Print the non-header dependency paths of a Mach-O file (spaces allowed).
otool_deps() {
    /usr/bin/otool -L "$1" | /usr/bin/awk 'NR > 1 { sub(/^[ \t]+/, ""); sub(/ \(compatibility version .*$/, ""); print }'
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

# Stop any old copy first (including one that used /usr/local/libexec).
/bin/launchctl bootout system/com.local.horigipwheel 2>/dev/null || true
/bin/sleep 1
# /usr/local/libexec can be user-writable: only remove our two old files when
# it is a real directory, never through a symbolic link.
if [ -d /usr/local/libexec ] && [ ! -L /usr/local/libexec ]; then
    /bin/rm -f /usr/local/libexec/horigipwheel-helper.sh /usr/local/libexec/wheel_config
fi

/usr/bin/install -d -o root -g wheel -m 755 "$DIR" || exit 1
/usr/bin/install -o root -g wheel -m 755 "$HERE/daemon/horigipwheel-helper.sh" "$HELPER" || exit 1
/usr/bin/install -o root -g wheel -m 755 "$HERE/helper/wheel_config" "$CONFIG" || exit 1
/usr/bin/install -o root -g wheel -m 644 "$HERE/daemon/com.local.horigipwheel.plist" "$PLIST" || exit 1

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
# the copy with @loader_path.
while IFS= read -r dep; do
    if is_system_dep "$dep"; then continue; fi
    if is_bundled_dep "$dep"; then continue; fi
    if [ ! -f "$dep" ]; then
        echo "missing library for wheel_config: $dep" >&2
        exit 1
    fi
    base="$(/usr/bin/basename "$dep")"
    lib="$DIR/$base"
    /usr/bin/install -o root -g wheel -m 755 "$dep" "$lib" || exit 1
    /usr/bin/install_name_tool -change "$dep" "@loader_path/$base" "$CONFIG" || exit 1
    /usr/bin/install_name_tool -id "@loader_path/$base" "$lib" || exit 1
    /usr/bin/codesign --force --sign - "$lib" >/dev/null 2>&1 || {
        echo "could not sign the copied library $lib; not starting the helper" >&2
        exit 1
    }
    # The copied library itself may only depend on system libraries.
    while IFS= read -r sub; do
        if is_bundled_dep "$sub"; then continue; fi
        if ! is_system_dep "$sub"; then
            echo "library $lib depends on non-system library $sub; not starting the helper" >&2
            exit 1
        fi
    done < <(otool_deps "$lib")
done < <(otool_deps "$CONFIG")
# install_name_tool invalidates the code signature: sign the copy again.
/usr/bin/codesign --force --sign - "$CONFIG" >/dev/null 2>&1 || {
    echo "could not sign $CONFIG; not starting the helper" >&2
    exit 1
}
/bin/chmod 755 "$CONFIG"

# Check again after the copy: every file in the helper folder must be
# root-owned and read-only for group and others.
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
# Final check: wheel_config must only load system libraries or files that sit
# next to it in the root-owned folder.
while IFS= read -r dep; do
    if is_system_dep "$dep"; then
        continue
    fi
    case "$dep" in
        @loader_path/*)
            if ! is_bundled_dep "$dep"; then
                echo "unsafe bundled library path for wheel_config: $dep; not starting the helper" >&2
                exit 1
            fi
            bundled="$DIR/${dep#@loader_path/}"
            if [ ! -f "$bundled" ] || [ -L "$bundled" ]; then
                echo "missing bundled library for wheel_config: $dep; not starting the helper" >&2
                exit 1
            fi
            ;;
        *) echo "wheel_config still depends on user-writable library $dep; not starting the helper" >&2; exit 1 ;;
    esac
done < <(otool_deps "$CONFIG")

echo "=== (re)start helper service ==="
/bin/launchctl enable system/com.local.horigipwheel 2>&1 || true
/bin/launchctl bootstrap system "$PLIST" 2>&1
/bin/sleep 1
/bin/launchctl print system/com.local.horigipwheel 2>&1 | /usr/bin/grep -E 'state =|path =|program =' | /usr/bin/head -5
echo "=== log ==="
/usr/bin/tail -5 /var/log/horigipwheel.log 2>/dev/null || true
