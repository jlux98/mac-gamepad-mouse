#!/bin/bash
set -euo pipefail

echo "Checking build..."
LOG_FILE="./xcodebuild_err.log"
if ! BUILD_PATH="$(xcodebuild -scheme GamepadMouse -showBuildSettings 2> "$LOG_FILE" | grep CONFIGURATION_BUILD_DIR | cut -d '=' -f2 | sed 's/^[ \t]*//')"; then
    exit 1
fi
rm -f "$LOG_FILE"

ARCHS="$(lipo -archs "$BUILD_PATH/GamepadMouse.app/Contents/MacOS/GamepadMouse")"
for arch in x86_64 arm64; do
    if [[ $ARCHS != *"$arch"* ]]; then
        echo "Error: $arch architecture not found in $ARCHS" && exit 1
    fi
done
