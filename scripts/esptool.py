"""Run the pinned, project-local official esptool binary without a shell."""
import os
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
tool_dir = root / '.tools/arduino/packages/esp32/tools/esptool_py/5.1.0'
tools = [p for p in tool_dir.rglob('esptool') if p.is_file() and os.access(p, os.X_OK)]
if len(tools) != 1:
    sys.exit('Pinned esptool not found uniquely. Run bash scripts/setup.sh first.')
if len(sys.argv) == 1:
    sys.exit('Pass esptool arguments; see docs/flashing.md.')
os.execv(str(tools[0]), [str(tools[0]), *sys.argv[1:]])
