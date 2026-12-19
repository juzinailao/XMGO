#!/bin/bash
# Run with a booted iOS simulator. Pass its UDID when several devices are booted.
set -euo pipefail
cd "$(dirname "$0")/../.."
flutter_root="${FLUTTER_ROOT:-$PWD/.toolchain/flutter}"
framework="$flutter_root/bin/cache/artifacts/engine/ios/Flutter.xcframework/ios-arm64_x86_64-simulator"
out="$PWD/build/ios_audio_route"
mkdir -p "$out"
xcrun --sdk iphonesimulator swiftc -swift-version 5 -module-cache-path "$out/cache" \
  -target "$(uname -m)-apple-ios15.0-simulator" -F "$framework" -Xlinker -rpath -Xlinker "$framework" \
  test/ios_audio_route/main.swift ios/Runner/IosAudio.swift -o "$out/audio-route-test"
xcrun simctl spawn "${1:-booted}" "$out/audio-route-test"
