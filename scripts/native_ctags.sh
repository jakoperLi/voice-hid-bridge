#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
[[ "$(uname -s)-$(uname -m)" == Darwin-arm64 ]] || exit 0
# Arduino also publishes a native Apple Silicon build of ctags starting with arduino12.
if "$ARDUINO_DIRECTORIES_DATA/packages/builtin/tools/ctags/5.8-arduino12/ctags" --version >/dev/null 2>&1; then exit 0; fi
ctags_tool="$ARDUINO_DIRECTORIES_DATA/packages/builtin/tools/ctags/5.8-arduino11/ctags"
[[ -f "$ctags_tool" ]] || { echo 'Run setup.sh to install Arduino builtin tools first.' >&2; exit 1; }
if "$ctags_tool" --version >/dev/null 2>&1; then exit 0; fi

# Arduino's bundled ctags is Intel-only. Build the same tagged source on M3.
archive="$ARDUINO_DIRECTORIES_DOWNLOADS/ctags-abc8fca.tar.gz"
if [[ ! -f "$archive" ]]; then
  curl --fail --location --retry 3 \
    https://codeload.github.com/arduino/ctags/tar.gz/abc8fca7499f44c725122881cd380a88c37abe0e -o "$archive"
fi
(cd "$ARDUINO_DIRECTORIES_DOWNLOADS"; shasum -a 256 -c <<'CHECKSUM'
1678bb7e19a6b0825353dc9c148744b3217102cd4c5c0fd43c995e18e1f05769  ctags-abc8fca.tar.gz
CHECKSUM
)
source_dir="$PROJECT_DIR/.tools/native-ctags-src"
mkdir -p "$source_dir"
tar -xzf "$archive" -C "$source_dir" --strip-components 1
python3 - "$source_dir" <<'PY'
from pathlib import Path
import sys
base = Path(sys.argv[1])
# Old ctags defines a reserved macro also used inside modern macOS SDK headers.
# Rename its local attribute marker without changing parser behavior.
for path in [*base.glob('*.c'), *base.glob('*.h')]:
    data = path.read_bytes()
    if b'__unused__' in data:
        path.write_bytes(data.replace(b'__unused__', b'VHB_CTAGS_UNUSED'))
PY
(cd "$source_dir"; CFLAGS='-O2 -std=gnu89' ./configure --disable-external-sort; make -j4)
if [[ ! -f "$ctags_tool.x86_64" ]]; then cp "$ctags_tool" "$ctags_tool.x86_64"; fi
cp "$source_dir/ctags" "$ctags_tool"
chmod +x "$ctags_tool"
"$ctags_tool" --version
