#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
build="$(mktemp -d)"
trap 'rm -rf -- "$build"' EXIT
mkdir -p "$build/cache"
xcrun --sdk macosx clang -c Sources/RTAtomic.c -o "$build/RTAtomic.o"
xcrun --sdk macosx clang -fobjc-arc -c Sources/AudioUnits.m -o "$build/AudioUnits.o"
xcrun --sdk macosx swiftc -swift-version 5 -module-cache-path "$build/cache" -import-objc-header Sources/RTAtomic.h \
    Sources/{Models,AudioFiles,CaptureWriter,WindowSession,StreamContinuity,KaraokeService,Sentence,EffectRender,Storage}.swift \
    Tests/Checks.swift "$build/RTAtomic.o" "$build/AudioUnits.o" -o "$build/checks"
"$build/checks"
