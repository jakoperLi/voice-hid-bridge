#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$root/build"
bash "$root/scripts/ble-probe-mac.sh" --self-test
clang++ -std=c++17 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined \
  -I "$root/esp32-firmware/m5stack-dualkey-ble-probe" "$root/tests/ble_probe_test.cpp" \
  -o "$root/build/ble-probe-test"
actual="$("$root/build/ble-probe-test")"
expected="$(python3 - <<'PY'
import zlib
s = "中文测试 Scala NoC RC32 Kalman — 你好，DualKey ☕\n第二行 dependency / package".encode()
print(f"{len(s)} {zlib.crc32(s):08x}")
PY
)"
[[ "$actual" == "$expected" ]] || {
  echo "Receipt mismatch: $actual (expected $expected)" >&2
  exit 1
}
echo "Board parser tests passed: UTF-8 checksum, incomplete transfer, gaps, duplicates, wrong ID, reset."
