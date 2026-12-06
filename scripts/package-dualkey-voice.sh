#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
root="$PROJECT_DIR"
expected_app="$(voice_app_version)"
app="${1:-$(voice_app_bundle)}"
if [[ ! -x "$app/Contents/MacOS/dualkey-voice" ]]; then
  echo 'Build the Mac app first with bash scripts/build-voice-mac.sh.' >&2
  exit 1
fi
actual_app="$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
if [[ "$actual_app" != "$expected_app" ]]; then
  printf 'Expected Mac App %s; found %s at %s.\n' "$expected_app" "$actual_app" "$app" >&2
  exit 1
fi
images="$FIRMWARE_ARTIFACTS_DIR/m5stack-dualkey-voice-$VOICE_FW_RELEASE"
if [[ ! -s "$images/SHA256SUMS" ]]; then
  echo 'Build the firmware first with bash scripts/build-dualkey-voice.sh.' >&2
  exit 1
fi
/usr/bin/codesign --verify --strict "$app"
(cd "$images" && shasum -a 256 -c SHA256SUMS)
mkdir -p "$root/build"
stage="$(mktemp -d "$root/build/dualkey-release.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
release="$stage/DualKey Voice $VOICE_FW_RELEASE"
mkdir -p "$release/firmware" "$release/docs"
/usr/bin/ditto "$app" "$release/DualKey Voice.app"
name=m5stack-dualkey-voice
cp "$images/SHA256SUMS" "$images/$name.ino.bin" "$images/$name.ino.bootloader.bin" \
  "$images/$name.ino.partitions.bin" "$images/$name.ino.merged.bin" "$release/firmware/"
cp "$root/docs/install-release.md" "$release/README.md"
cp "$root/docs/dualkey-voice-protocol.md" "$release/docs/"
printf 'Mac App: %s\nC147 firmware: %s\n' "$actual_app" "$VOICE_FW_RELEASE" > "$release/VERSIONS.txt"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$release" "$stage/release.zip"
mv -f "$stage/release.zip" "$FIRMWARE_ARTIFACTS_DIR/DualKey-Voice-$VOICE_FW_RELEASE.zip"
printf '%s\n' "$FIRMWARE_ARTIFACTS_DIR/DualKey-Voice-$VOICE_FW_RELEASE.zip"
