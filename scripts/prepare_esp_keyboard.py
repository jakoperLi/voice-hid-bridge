#!/usr/bin/env python3
"""Reproduce the S3 extension in a new build directory; never flash hardware."""
import argparse
import concurrent.futures
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import urllib.request

PROJECT = Path(__file__).resolve().parents[1]
EXTENSION = PROJECT / "esp32-firmware/esp-keyboard-extension"


def valid(path, entry):
    if not path.is_file():
        return False
    data = path.read_bytes()
    return len(data) == entry["size"] and hashlib.sha1(
        b"blob " + str(len(data)).encode() + b"\0" + data
    ).hexdigest() == entry["sha"]


def prepare(output, offline=False):
    if output.exists():
        raise ValueError(f"Output already exists; reuse it or choose a NEW --output: {output}")
    lock = json.loads((EXTENSION / "upstream-lock.json").read_text())
    cache = PROJECT / ".tools/esp-keyboard-upstream"

    def fetch(entry):
        relative = Path(entry["path"])
        if relative.is_absolute() or ".." in relative.parts:
            raise ValueError("Unsafe upstream path")
        target = cache / relative
        # The delivery contains this verified upstream snapshot; offline
        # preparation works without downloading the full Espressif repository.
        seed = PROJECT / "esp32-firmware/esp-keyboard-upstream" / relative
        if not valid(target, entry):
            target.parent.mkdir(parents=True, exist_ok=True)
            if valid(seed, entry):
                shutil.copyfile(seed, target)
            elif offline:
                raise ValueError(f"Missing verified offline source: {relative}")
            else:
                url = f"https://raw.githubusercontent.com/espressif/esp-iot-solution/{lock['commit']}/{entry['path']}"
                with urllib.request.urlopen(url, timeout=60) as response:
                    data = response.read()
                partial = target.with_name(target.name + ".partial")
                partial.write_bytes(data)
                if not valid(partial, entry):
                    partial.unlink()
                    raise ValueError(f"Upstream hash mismatch: {relative}")
                partial.replace(target)
        return relative

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        paths = list(pool.map(fetch, lock["files"]))
    # Do not create an apparently complete target before downloads verify.
    output.mkdir(parents=True)
    for relative in paths:
        target = output / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(cache / relative, target)
    with (EXTENSION / "upstream.patch").open("rb") as patch:
        subprocess.run(["patch", "--batch", "--forward", "-p1"], cwd=output, stdin=patch, check=True)
    destination = output / "examples/keyboard/main/vhb"
    destination.mkdir()
    for name in ["probe.h", "vhb_usb.cpp", "vhb_usb.h", "vhb_ble.h", "vhb_ble.cpp", "text_bridge.h"]:
        shutil.copyfile(EXTENSION / name, destination / name)
    # Keep the controller's relative include and the same runner header identity.
    shutil.copyfile(PROJECT / "esp32-firmware/m5stack-dualkey-voice/voice.h", destination / "voice.h")
    common = destination.parent / "common"
    common.mkdir()
    for name in ["encoder.h", "runner.h"]:
        shutil.copyfile(PROJECT / "esp32-firmware/common" / name, common / name)
    (destination.parent.parent / "sdkconfig.defaults.vhb").write_text(
        "CONFIG_BT_NIMBLE_ENABLED=y\nCONFIG_BT_NIMBLE_HID_SERVICE=y\n"
        "CONFIG_BT_NIMBLE_SECURITY_ENABLE=y\nCONFIG_BT_NIMBLE_SM_SC=y\n"
        "CONFIG_BT_NIMBLE_NVS_PERSIST=y\nCONFIG_BT_NIMBLE_SVC_HID_MAX_RPTS=12\n"
        "CONFIG_BT_NIMBLE_HOST_TASK_STACK_SIZE=8192\nCONFIG_VHB_BLE_TEXT=y\n")
    (output / "VHB_BUILD_SOURCE.json").write_text(json.dumps({
        "upstream_commit": lock["commit"], "target": "esp32s3",
        "extension": "optional VHB_BLE_TEXT or VHB_PHASE1; both off by default",
        "hardware_validation": "NOT_TESTED", "etx_unicode": "NOT_TESTED",
    }, indent=2) + "\n")
    return output / "examples/keyboard"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=PROJECT / "build/esp-keyboard")
    parser.add_argument("--offline", action="store_true")
    args = parser.parse_args()
    try:
        path = prepare(args.output.resolve(), args.offline)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(2, f"Preparation failed: {error}\n")
    print(f"Prepared: {path}\nNo build or flash performed. VHB_BLE_TEXT and VHB_PHASE1 are disabled by default.")


if __name__ == "__main__":
    main()
