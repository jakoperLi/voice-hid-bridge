#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
root="$PROJECT_DIR"
src="$root/mac-app/dualkey-voice"
out="${1:-$(voice_app_bundle)}"
mkdir -p "$out/Contents/MacOS" "$out/Contents/Resources"
# Use the checked-in icon so clean builds do not require iconutil.
cp "$src/Resources/DualKeyVoice.icns" "$out/Contents/Resources/"
cp "$src/Info.plist" "$out/Contents/Info.plist"
cp "$root/tests/fixtures/apple-speech-sample.wav" "$out/Contents/Resources/"
cp "$root/tests/fixtures/aishell3-notice.txt" "$out/Contents/Resources/"
xcrun swiftc -swift-version 5 -O -target arm64-apple-macos14.0 \
  -module-cache-path "$root/build/swift-voice-module-cache" "$src"/*.swift \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$src/Info.plist" \
  -o "$out/Contents/MacOS/dualkey-voice"
/usr/bin/codesign --force --sign - "$out"
/usr/bin/codesign --verify --strict "$out"
printf '%s\n' "$out"
