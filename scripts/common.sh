#!/usr/bin/env bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ARDUINO_DIRECTORIES_DATA="$PROJECT_DIR/.tools/arduino"
export ARDUINO_DIRECTORIES_DOWNLOADS="$PROJECT_DIR/.tools/downloads"
export ARDUINO_DIRECTORIES_USER="$PROJECT_DIR/.tools/sketchbook"
CLI="$PROJECT_DIR/.tools/bin/arduino-cli"
FQBN='esp32:esp32:esp32s3:USBMode=default,CDCOnBoot=default,MSCOnBoot=default,DFUOnBoot=default,FlashSize=8M,PartitionScheme=default_8MB,PSRAM=disabled'
VOICE_FW_RELEASE=2.08
FIRMWARE_ARTIFACTS_DIR="${DUALKEY_ARTIFACTS_DIR:-"$PROJECT_DIR/artifacts"}"
voice_app_version() {
  /usr/bin/plutil -extract CFBundleShortVersionString raw "$PROJECT_DIR/mac-app/dualkey-voice/Info.plist"
}
voice_app_bundle() {
  local version
  version="$(voice_app_version)"
  printf '%s/build/DualKey Voice %s.app\n' "$PROJECT_DIR" "$version"
}
arduino() { "$CLI" --config-file "$PROJECT_DIR/arduino-cli.yaml" "$@"; }
