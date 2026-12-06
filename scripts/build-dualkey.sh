#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"

test -x "$CLI" || { echo 'Run bash scripts/setup.sh first.' >&2; exit 1; }
bash "$PROJECT_DIR/scripts/native_ctags.sh"

sketch="$PROJECT_DIR/esp32-firmware/m5stack-dualkey"
build="$PROJECT_DIR/build/m5stack-dualkey"
output="$FIRMWARE_ARTIFACTS_DIR/m5stack-dualkey"
mkdir -p "$build" "$output"

arduino compile --fqbn "$FQBN" --warnings all --jobs 4 \
  --build-path "$build" --output-dir "$output" "$sketch"

(
  cd "$output"
  shasum -a 256 m5stack-dualkey.ino.bin m5stack-dualkey.ino.bootloader.bin \
    m5stack-dualkey.ino.partitions.bin m5stack-dualkey.ino.merged.bin > SHA256SUMS
)
