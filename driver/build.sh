#!/bin/bash
# Build HORIGIPWheel.kext with the command line tools only (no Xcode needed).
set -euo pipefail
cd "$(dirname "$0")"

NAME=HORIGIPWheel
OUT=build
SDK=$(xcrun --show-sdk-path)
KF="$SDK/System/Library/Frameworks/Kernel.framework"

rm -rf "$OUT/$NAME.kext" "$OUT/$NAME.o" "$OUT/HORIUserClient.o" "$OUT/libs.fragment"
mkdir -p "$OUT/$NAME.kext/Contents/MacOS"

CFLAGS=(
  -arch x86_64 -mkernel -fapple-kext -fno-builtin -fno-common -nostdinc
  -DKERNEL -D__KERNEL__ -DPRIVATE
  -fno-exceptions -fno-rtti -O2 -Wall -Wno-unused-function
  -isysroot "$SDK"
  -iframework "$KF/Frameworks"
  -I"$KF/Headers"
  -I"$KF/Headers/IOKit"
  -I"$PWD/$NAME/shims"
)

clang++ "${CFLAGS[@]}" -c "$NAME/$NAME.cpp" -o "$OUT/$NAME.o"
clang++ "${CFLAGS[@]}" -c "$NAME/HORIUserClient.cpp" -o "$OUT/HORIUserClient.o"
clang "${CFLAGS[@]}" -c "$NAME/kmod_info.c" -o "$OUT/kmod_info.o"
ld -arch x86_64 -dylib -kext -o "$OUT/$NAME.kext/Contents/MacOS/$NAME" \
  "$OUT/$NAME.o" "$OUT/HORIUserClient.o" "$OUT/kmod_info.o" "$SDK/usr/lib/libkmod.a"
cp "$NAME/Info.plist" "$OUT/$NAME.kext/Contents/Info.plist"

# OSBundleLibraries is kept explicit in HORIGIPWheel/Info.plist (kextlibs cannot
# read the kernel collections on macOS 26).

# Ad-hoc sign; kext signing is disabled on this system.
codesign --force --sign - "$OUT/$NAME.kext"
echo "built $OUT/$NAME.kext"
