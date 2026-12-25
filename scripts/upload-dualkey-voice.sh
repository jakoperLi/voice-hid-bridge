#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
if [[ $# -lt 1 || $# -gt 2 || "$1" != /dev/cu.usbmodem* ]]; then
  echo "Usage: bash scripts/upload-dualkey-voice.sh /dev/cu.usbmodem<actual-port> [firmware-version; default $VOICE_FW_RELEASE]" >&2; exit 2
fi
test -c "$1" || { echo "USB serial device does not exist: $1" >&2; exit 2; }
name=m5stack-dualkey-voice
output="$FIRMWARE_ARTIFACTS_DIR/$name-$VOICE_FW_RELEASE"
if [[ $# == 2 ]]; then
  case "$2" in
    "$VOICE_FW_RELEASE") ;;
    2.00) output="$FIRMWARE_ARTIFACTS_DIR/$name" ;;
    2.01|2.02|2.03|2.04|2.05|2.06|2.07|2.08|2.09) output="$FIRMWARE_ARTIFACTS_DIR/$name-$2" ;;
    *) echo "Unknown rollback version: $2" >&2; exit 2 ;;
  esac
fi
test -s "$output/SHA256SUMS" || { echo 'Run bash scripts/build-dualkey-voice.sh first.' >&2; exit 1; }
(cd "$output" && shasum -a 256 -c SHA256SUMS)
arduino upload --fqbn "$FQBN" --port "$1" --input-dir "$output" "$PROJECT_DIR/esp32-firmware/$name"
