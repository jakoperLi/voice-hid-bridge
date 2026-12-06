#!/usr/bin/env python3
"""Compile the extension object against the installed ESP32-S3 SDK; no link/flash."""
from pathlib import Path
import shlex
import subprocess

project = Path(__file__).resolve().parents[1]
tools = project / ".tools/arduino/packages/esp32/tools"
sdk_paths = sorted(tools.glob("esp32-arduino-libs/*/esp32s3"))
compilers = sorted(tools.glob("esp-x32/*/bin/xtensa-esp32s3-elf-g++"))
root = project / "build/esp-keyboard"
if not sdk_paths or not compilers or not root.exists():
    raise SystemExit("Requires scripts/setup.sh tools and scripts/prepare_esp_keyboard.py sources.")
sdk = sdk_paths[-1]
include_paths = [
    root / "examples/keyboard/main",
    root / "examples/keyboard/common",
    root / "examples/keyboard/hid_device",
    root / "examples/keyboard/components/esp32_s3_kbd_kit/include",
    root / "components/keyboard_button/include",
    project / "esp32-firmware/common",
]
command = [str(compilers[-1]), "-c", f"@{sdk}/flags/cpp_flags", f"@{sdk}/flags/defines",
           "-std=gnu++17", "-fno-exceptions", "-Os", "-Wall", "-Wextra",
           "-Werror=return-type", "-DCFG_TUSB_MCU=OPT_MCU_ESP32S3"]
command += ["-I" + str(path) for path in include_paths]
command += ["-iprefix", str(sdk / "include") + "/", f"@{sdk}/flags/includes",
            "-I" + str(sdk / "qio_qspi/include"),
            str(project / "esp32-firmware/esp-keyboard-extension/vhb_usb.cpp"),
            "-o", str(project / "build/vhb_usb.o")]
result = subprocess.run(command, capture_output=True, text=True)
log = project / "build/esp-keyboard-crosscheck.log"
log.write_text(shlex.join(command) + "\n" + result.stdout + result.stderr)
print(result.stdout + result.stderr, end="")
print(f"ESP32-S3 extension object: {'PASS' if result.returncode == 0 else 'FAIL'}")
print("This is not a complete ESP-IDF firmware build or link. Log:", log)
raise SystemExit(result.returncode)
