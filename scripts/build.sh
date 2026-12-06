#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
test -x "$CLI" || { echo 'Run bash scripts/setup.sh first.' >&2; exit 1; }
bash "$PROJECT_DIR/scripts/native_ctags.sh"
mkdir -p "$PROJECT_DIR/build"
arduino compile --fqbn "$FQBN" --warnings all --jobs 4 \
  --build-path "$PROJECT_DIR/build/phase1" \
  --output-dir "$PROJECT_DIR/artifacts" "$PROJECT_DIR/esp32-firmware/phase1"
(cd "$PROJECT_DIR/artifacts"; shasum -a 256 *.bin > SHA256SUMS)
