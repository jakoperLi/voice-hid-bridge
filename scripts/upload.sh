#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
if [[ $# != 2 || "${1:-}" != --c147-reference || "${2:-}" != /dev/cu.* ]]; then
  echo 'This uploader is for the old C147 reference firmware only. Do not use it for ESP-KeyBoard.' >&2
  echo 'Usage: bash scripts/upload.sh --c147-reference /dev/cu.usbmodem<actual-port>' >&2
  exit 2
fi
test -e "$2" || { echo 'Serial device does not exist.' >&2; exit 2; }
test -f "$PROJECT_DIR/artifacts/phase1.ino.bin" || { echo 'Build first.' >&2; exit 2; }
arduino upload --fqbn "$FQBN" --port "$2" --input-dir "$PROJECT_DIR/artifacts" "$PROJECT_DIR/esp32-firmware/phase1"
