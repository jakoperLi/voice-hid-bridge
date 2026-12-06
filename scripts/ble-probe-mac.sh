#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
src="$root/mac-app/ble-probe"
app="$root/build/DualKey BLE Probe.app"
binary="$app/Contents/MacOS/dualkey-ble-probe"
mkdir -p "$app/Contents/MacOS"
if [[ ! -x "$binary" || "$src/main.swift" -nt "$binary" || "$src/Info.plist" -nt "$binary" ]]; then
  tmp="$(mktemp "$root/build/ble-probe-binary.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT
  xcrun swiftc "$src/main.swift" -o "$tmp" \
    -module-cache-path "$root/build/swift-ble-module-cache" \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$src/Info.plist"
  cp "$src/Info.plist" "$app/Contents/Info.plist"
  mv -f "$tmp" "$binary"
  /usr/bin/codesign --force --sign - "$app"
  trap - EXIT
fi
if (( $# )); then
  exec "$binary" "$@"
fi

# Launch in the desktop session so macOS can show the Bluetooth consent prompt.
run_dir="$(mktemp -d "${TMPDIR:-/tmp}/dualkey-ble.XXXXXX")"
trap 'rm -rf "$run_dir"' EXIT
log="$run_dir/result.log"
touch "$log"
echo '正在启动 DualKey BLE Probe。如果 macOS 询问蓝牙权限，请选择允许。'
/usr/bin/open -n -W --stdout "$log" --stderr "$log" -a "$app"
cat "$log"
/usr/bin/grep -q '^通过：' "$log"
