#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"

if [[ $# != 1 || "$1" != /dev/cu.usbmodem* ]]; then
  echo 'Usage: bash scripts/upload-dualkey.sh /dev/cu.usbmodem<actual-port>' >&2
  exit 2
fi
test -c "$1" || { echo "USB serial device does not exist: $1" >&2; exit 2; }
test -x "$CLI" || { echo 'Run bash scripts/setup.sh first.' >&2; exit 1; }

output="$FIRMWARE_ARTIFACTS_DIR/m5stack-dualkey"
test -s "$output/SHA256SUMS" || { echo 'Run bash scripts/build-dualkey.sh first.' >&2; exit 1; }
(cd "$output" && shasum -a 256 -c SHA256SUMS)

arduino upload --fqbn "$FQBN" --port "$1" --input-dir "$output" \
  "$PROJECT_DIR/esp32-firmware/m5stack-dualkey"
