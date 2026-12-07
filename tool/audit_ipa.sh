#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
ipa=${1:-dist/XMGO.ipa}
bundle=${XMGO_BUNDLE_ID:-com.xmgo.player}
python3 tool/privacy_audit.py --ipa "$ipa" --bundle-id "$bundle"
stage=$(mktemp -d "${TMPDIR:-/tmp}/xmgo-audit.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
unzip -tq "$ipa" >/dev/null
unzip -q "$ipa" -d "$stage"
app="$stage/Payload/XMGO.app"
plist="$app/Info.plist"
executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")
while IFS= read -r -d '' binary; do
  description=$(/usr/bin/file -b "$binary")
  if [[ $description != *Mach-O* ]]; then
    continue
  fi
  [[ $(xcrun lipo -archs "$binary") == arm64 ]]
  metadata=$(xcrun vtool -show-build "$binary")
  grep -Eq 'platform +IOS$' <<<"$metadata"
  if ! awk '$1 == "minos" { seen = 1; split($2, parts, "."); if (parts[1] > 15 || (parts[1] == 15 && (parts[2] > 0 || parts[3] > 0))) exit 1 } END { if (!seen) exit 1 }' <<<"$metadata"; then
    printf '%s\n' 'FAIL unexpected iOS minimum version in a binary' >&2
    exit 1
  fi
  if codesign -d "$binary" >/dev/null 2>&1; then
    printf '%s\n' 'FAIL embedded signing identity in an IPA binary' >&2
    exit 1
  fi
done < <(find "$app" -type f -print0)
[[ -f "$app/$executable" ]]
printf '%s\n' 'PASS device arm64 binaries and no signing authorities, teams, or entitlements'
