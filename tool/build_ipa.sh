#!/usr/bin/env bash
set -euo pipefail

project=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$project"

bundle_id=${XMGO_BUNDLE_ID:-com.xmgo.player}
if [[ ! $bundle_id =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]]; then
  printf '%s\n' 'Invalid XMGO_BUNDLE_ID.' >&2
  exit 2
fi
if [[ $(uname -s) != Darwin ]]; then
  printf '%s\n' 'Building an iOS IPA requires macOS with the iPhoneOS SDK.' >&2
  exit 1
fi
if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  printf '%s\n' 'iPhoneOS SDK unavailable. Select a full Xcode installation with DEVELOPER_DIR.' >&2
  exit 1
fi
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version

flutter=${FLUTTER_BIN:-flutter}
if ! command -v pod >/dev/null 2>&1; then
  printf '%s\n' 'CocoaPods is required by the iOS project.' >&2
  exit 1
fi
export FLUTTER_SUPPRESS_ANALYTICS=true COCOAPODS_DISABLE_STATS=true
expected_flutter=$(cat tool/flutter-version)
actual_flutter=$("$flutter" --version --machine | python3 -c 'import json, sys; print(json.load(sys.stdin)["frameworkVersion"])')
if [[ $actual_flutter != "$expected_flutter" ]]; then
  printf 'Expected Flutter %s, found %s.\n' "$expected_flutter" "$actual_flutter" >&2
  exit 1
fi

pub_args=(--enforce-lockfile)
if [[ ${XMGO_PUB_OFFLINE:-0} == 1 ]]; then
  pub_args+=(--offline)
fi
"$flutter" --no-version-check pub get "${pub_args[@]}"
stage=$(mktemp -d "${TMPDIR:-/tmp}/xmgo-ipa.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
printf 'XMGO_BUNDLE_ID = %s\n' "$bundle_id" > "$stage/Build.xcconfig"
if [[ -n ${DEVELOPER_DIR:-} ]]; then
  # Dart native-asset hooks inherit PATH but drop DEVELOPER_DIR.
  mkdir "$stage/bin"
  printf '#!/bin/bash\nexport DEVELOPER_DIR=%q\nexec /usr/bin/xcrun "$@"\n' \
    "$DEVELOPER_DIR" > "$stage/bin/xcrun"
  chmod +x "$stage/bin/xcrun"
  printf 'XMGO_BUILD_TOOLS = %s\n' "$stage/bin" >> "$stage/Build.xcconfig"
fi
XCODE_XCCONFIG_FILE="$stage/Build.xcconfig" \
  "$flutter" --no-version-check build ios --release --no-codesign --no-pub

app=build/ios/iphoneos/Runner.app
plist="$app/Info.plist"
built_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")
[[ $built_id == "$bundle_id" ]]
binary=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")
[[ $(xcrun lipo -archs "$app/$binary") == arm64 ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleSupportedPlatforms:0' "$plist") == iPhoneOS ]]
[[ ! -e "$app/embedded.mobileprovision" ]]

mkdir -p "$stage/Payload" dist
payload_app="$stage/Payload/XMGO.app"
ditto "$app" "$payload_app"
# Release binaries can retain local build paths in linker symbols. Remove the
# debug and local symbols from the distributable copies before packaging.
while IFS= read -r -d '' binary; do
  description=$(/usr/bin/file -b "$binary")
  if [[ $description != *Mach-O* ]]; then
    continue
  fi
  if codesign -d "$binary" >/dev/null 2>&1; then
    codesign --remove-signature "$binary"
  fi
  xcrun strip -S -x "$binary"
done < <(find "$payload_app" -type f -print0)
find "$payload_app" -type d -name _CodeSignature -prune -exec rm -rf '{}' +
ditto -c -k --norsrc --keepParent "$stage/Payload" "$stage/XMGO.ipa"
unzip -tq "$stage/XMGO.ipa"
unzip -Z1 "$stage/XMGO.ipa" | grep -Fx 'Payload/XMGO.app/Info.plist' >/dev/null
mv "$stage/XMGO.ipa" dist/XMGO.ipa
(cd dist && shasum -a 256 XMGO.ipa > XMGO.ipa.sha256)
printf '%s\n' 'Unsigned device IPA written to dist/XMGO.ipa.'
