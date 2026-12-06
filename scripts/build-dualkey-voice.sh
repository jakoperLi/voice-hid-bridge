#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
test -x "$CLI" || { echo 'Run bash scripts/setup.sh first.' >&2; exit 1; }
bash "$PROJECT_DIR/scripts/native_ctags.sh"
name=m5stack-dualkey-voice
build="$PROJECT_DIR/build/$name"
output="$FIRMWARE_ARTIFACTS_DIR/$name-$VOICE_FW_RELEASE"
mkdir -p "$build" "$output"
arduino compile --fqbn "$FQBN" --warnings default --jobs 4 \
  --build-path "$build" --output-dir "$output" "$PROJECT_DIR/esp32-firmware/$name"
(cd "$output" && shasum -a 256 "$name.ino.bin" "$name.ino.bootloader.bin" \
    "$name.ino.partitions.bin" "$name.ino.merged.bin" > SHA256SUMS)
