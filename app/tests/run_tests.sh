#!/bin/bash
# Build and run the SwiftUI edition logic self-tests.
# No Xcode, no GUI, no driver and no network are needed.
set -euo pipefail
cd "$(dirname "$0")/.."
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/horidriver-swift-tests.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
export HORIDRIVER_SUPPORT_DIR="$SCRATCH/support"
unset HORIDRIVER_UPDATE_FEED || true
swiftc -swift-version 5 -target x86_64-apple-macos14.0 \
  -framework AppKit -framework IOKit -framework Foundation -framework UserNotifications \
  -o "$SCRATCH/swift_tests" \
  tests/main.swift Models.swift AppLog.swift DriverClient.swift UpdateChecker.swift \
  UpdateNotifier.swift BackgroundAgent.swift AppModel.swift
"$SCRATCH/swift_tests" "$SCRATCH"
