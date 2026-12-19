#!/usr/bin/env python3
"""Compile the extension object against the installed ESP32-S3 SDK; no link/flash."""
from pathlib import Path
import shlex
import sys
import subprocess

project = Path(__file__).resolve().parents[1]
tools = project / ".tools/arduino/packages/esp32/tools"
sdk_paths = sorted(tools.glob("esp32-arduino-libs/*/esp32s3"))
compilers = sorted(tools.glob("esp-x32/*/bin/xtensa-esp32s3-elf-g++"))
root = Path(sys.argv[1]).resolve() if len(sys.argv)>1 else project / "build/esp-keyboard"
if not sdk_paths or not compilers or not root.exists():
    raise SystemExit("Requires scripts/setup.sh tools and scripts/prepare_esp_keyboard.py sources.")
sdk = sdk_paths[-1]
include_paths = [
    root / "examples/keyboard/main",
    root / "examples/keyboard/common",
    root / "examples/keyboard/hid_device",
    root / "examples/keyboard/components/esp32_s3_kbd_kit/include",
    root / "components/keyboard_button/include",
    root / "examples/keyboard/main/common",
]
command = [str(compilers[-1]), "-c", f"@{sdk}/flags/cpp_flags", f"@{sdk}/flags/defines",
           "-std=gnu++17", "-fno-exceptions", "-Os", "-Wall", "-Wextra",
           "-Werror=return-type", "-DCFG_TUSB_MCU=OPT_MCU_ESP32S3"]
command += ["-I" + str(path) for path in include_paths]
command += ["-iprefix", str(sdk / "include") + "/", f"@{sdk}/flags/includes",
            "-I" + str(sdk / "qio_qspi/include"),
           ]
log = project / "build/esp-keyboard-crosscheck.log"
with log.open("w") as out:
    for name, flag in [("vhb_usb", "VHB_PHASE1"), ("vhb_usb", "VHB_BLE_TEXT"), ("vhb_ble","VHB_BLE_TEXT")]:
        source = root / "examples/keyboard/main/vhb" / (name + ".cpp")
        args = command + ["-DCONFIG_" + flag + "=1", str(source), "-o", str(project / "build" / (name + flag + ".o"))]
        result = subprocess.run(args, capture_output=True, text=True)
        out.write(shlex.join(args) + "\n" + result.stdout + result.stderr)
        print(name, flag, result.returncode)
        if result.returncode:
            print(result.stderr)
            raise SystemExit(result.returncode)
print("Objects only; no ESP-IDF link or flash. Log:", log)
