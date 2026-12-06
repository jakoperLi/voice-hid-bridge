#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"

test -x "$CLI" || { echo 'Run bash scripts/setup.sh first.' >&2; exit 1; }
bash "$PROJECT_DIR/scripts/native_ctags.sh"

sketch="$PROJECT_DIR/esp32-firmware/m5stack-dualkey-ble-probe"
build="$PROJECT_DIR/build/m5stack-dualkey-ble-probe"
output="$FIRMWARE_ARTIFACTS_DIR/m5stack-dualkey-ble-probe"
mkdir -p "$build" "$output"
arduino compile --fqbn "$FQBN" --warnings default --jobs 4 \
  --build-path "$build" --output-dir "$output" "$sketch"

(cd "$output" && shasum -a 256 m5stack-dualkey-ble-probe.ino.bin > SHA256SUMS)
