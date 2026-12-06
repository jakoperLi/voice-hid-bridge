#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
mkdir -p "$PROJECT_DIR/.tools/bin" "$ARDUINO_DIRECTORIES_DOWNLOADS" "$ARDUINO_DIRECTORIES_USER"
if [[ ! -x "$CLI" ]]; then
  case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) archive=arduino-cli_1.3.1_macOS_ARM64.tar.gz ;;
    *) echo 'This bootstrap targets Apple Silicon macOS.' >&2; exit 1 ;;
  esac
  curl --fail --location --retry 3 "https://downloads.arduino.cc/arduino-cli/$archive" -o "$ARDUINO_DIRECTORIES_DOWNLOADS/$archive"
  (cd "$ARDUINO_DIRECTORIES_DOWNLOADS"; shasum -a 256 -c <<'CHECKSUM'
723f8ddaf4875e87a20380c88c15ff9d55916c3c80cb432f1f980ea32cec2341  arduino-cli_1.3.1_macOS_ARM64.tar.gz
CHECKSUM
  )
  tar -xzf "$ARDUINO_DIRECTORIES_DOWNLOADS/$archive" -C "$PROJECT_DIR/.tools/bin" arduino-cli
fi
arduino version
arduino core update-index
# The upstream SDK is large; cache verified, resumable ranges before installation.
if [[ "${VHB_USE_CHINA_MIRROR:-0}" == 1 ]]; then
  python3 "$PROJECT_DIR/scripts/cache_board_packages.py" --china-mirror
else
  python3 "$PROJECT_DIR/scripts/cache_board_packages.py"
fi
arduino core install esp32:esp32@3.3.2
arduino lib install --no-deps 'Adafruit NeoPixel@1.15.2'
bash "$PROJECT_DIR/scripts/native_ctags.sh"
