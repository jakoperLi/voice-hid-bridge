#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
clang++ -std=c++17 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined \
  -I esp32-firmware/esp-keyboard-extension -I esp32-firmware/m5stack-dualkey-voice \
  -isystem tests/upstream tests/esp_keyboard_text_test.cpp -o build/esp-keyboard-text-test
xcrun swiftc -swift-version 5 -module-cache-path build/swift-voice-module-cache \
  mac-app/dualkey-voice/Wire.swift tests/esp_keyboard_wire.swift -o build/esp-keyboard-wire
build/esp-keyboard-wire | build/esp-keyboard-text-test
