#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
build="${1:-$PWD/.build/visionos}"
mkdir -p "$build/module-cache" "$build/VisionAudioWindowLab.app"
app="$build/VisionAudioWindowLab.app"
sdk="$(xcrun --sdk xrsimulator --show-sdk-path)"
target=arm64-apple-xros27.2-simulator
xcrun --sdk xrsimulator clang -isysroot "$sdk" -target "$target" -c Sources/RTAtomic.c -o "$build/RTAtomic.o"
xcrun --sdk xrsimulator clang -isysroot "$sdk" -target "$target" -fobjc-arc -c Sources/AudioUnits.m -o "$build/AudioUnits.o"
xcrun --sdk xrsimulator swiftc -swift-version 5 -sdk "$sdk" -target "$target" -module-cache-path "$build/module-cache" \
    -import-objc-header Sources/RTAtomic.h Sources/*.swift "$build/RTAtomic.o" "$build/AudioUnits.o" -o "$app/VisionAudioWindowLab"
cp Config/Info.plist "$app/"
cp Config/mac-final*.json "$app/"
codesign --force --sign - "$app"
print -r -- "$app"
