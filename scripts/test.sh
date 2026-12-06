#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
mkdir -p "$PROJECT_DIR/build"
clang++ -std=c++17 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined \
  -I "$PROJECT_DIR/esp32-firmware/common" \
  -I "$PROJECT_DIR/esp32-firmware/phase1/src" "$PROJECT_DIR/tests/phase1_test.cpp" \
  -o "$PROJECT_DIR/build/phase1-test"
"$PROJECT_DIR/build/phase1-test"
clang++ -std=c++17 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined \
  -I "$PROJECT_DIR/esp32-firmware/common" \
  -I "$PROJECT_DIR/esp32-firmware/esp-keyboard-extension" \
  -isystem "$PROJECT_DIR/tests/upstream" "$PROJECT_DIR/tests/esp_keyboard_test.cpp" \
  -o "$PROJECT_DIR/build/esp-keyboard-test"
"$PROJECT_DIR/build/esp-keyboard-test"
PYTHONDONTWRITEBYTECODE=1 python3 "$PROJECT_DIR/tests/check_text_test.py"
