#!/usr/bin/env python3
"""Export a clean source tree and ZIP without reading device backups or tool caches."""

import argparse
import shutil
import tempfile
import zipfile
from pathlib import Path

PROJECT = Path(__file__).resolve().parent.parent
PROJECT_NAME = "voice-hid-bridge"
ROOT_FILES = (
    ".gitignore", "README.md", "CHANGELOG.md", "THIRD_PARTY_NOTICES.md",
    "arduino-cli.yaml", "artifacts/README.md", ".github/workflows/ci.yml",
    "mac-app/dualkey-voice/Resources/DualKeyVoice.icns",
    "docs/test-results.csv", "docs/images/dualkey-bindings-1.11.png",
    "docs/images/dualkey-lights-1.12.png", "tests/fixtures/apple-speech-sample.wav",
    "tests/fixtures/aishell3-notice.txt",
)
SOURCE_GROUPS = {
    "docs": {"*.md"},
    "esp32-firmware/common": {"*.h"},
    "esp32-firmware/esp-keyboard-extension": {"*.cpp", "*.h", "upstream.patch", "upstream-lock.json"},
    "esp32-firmware/esp-keyboard-upstream": {
        "*.h", "*.c", "*.md", "CMakeLists.txt", "license.txt", "LICENSE",
        "Kconfig", "Kconfig.projbuild", "idf_component.yml", "sdkconfig.defaults*",
    },
    "esp32-firmware/m5stack-dualkey": {"*.ino"},
    "esp32-firmware/m5stack-dualkey-ble-probe": {"*.ino", "*.h"},
    "esp32-firmware/m5stack-dualkey-voice": {"*.ino", "*.h"},
    "esp32-firmware/phase1": {"*.ino", "*.h"},
    "lab/docker": {"Dockerfile", "README.md", "*.py", "*.sh"},
    "mac-app": {"*.swift", "Info.plist"},
    "scripts": {"*.sh", "*.py", "*.swift"},
    "tests": {"*.cpp", "*.py", "*.swift", "*.h"},
}
SKIP_DIRS = {"artifacts", "backups", "build", "__pycache__", "node_modules"}


def source_files():
    paths = {Path(p) for p in ROOT_FILES}
    for folder, patterns in SOURCE_GROUPS.items():
        for pattern in patterns:
            for entry in (PROJECT / folder).rglob(pattern):
                rel = entry.relative_to(PROJECT)
                if any(part.startswith(".") or part in SKIP_DIRS for part in rel.parts):
                    continue
                if entry.is_file():
                    paths.add(rel)
    for rel in sorted(paths):
        src = PROJECT / rel
        if not src.is_file() or any((PROJECT / p).is_symlink() for p in (rel, *rel.parents)):
            raise SystemExit(f"Missing source or unexpected symlink: {rel}")
        yield rel


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=PROJECT / "artifacts/github",
                        help="parent directory of the export (must not already contain an export)")
    out = parser.parse_args().output.resolve()
    tree = out / PROJECT_NAME
    archive = out / f"{PROJECT_NAME}-source.zip"
    if any(p.exists() or p.is_symlink() for p in (tree, archive)):
        parser.error("An export is already present. Choose a new --output directory.")
    out.mkdir(parents=True, exist_ok=True)
    files = list(source_files())
    with tempfile.TemporaryDirectory(prefix=".source-export-", dir=out) as staging:
        staged_tree = Path(staging) / PROJECT_NAME
        staged_zip = Path(staging) / archive.name
        with zipfile.ZipFile(staged_zip, "w", zipfile.ZIP_DEFLATED) as package:
            for rel in files:
                target = staged_tree / rel
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(PROJECT / rel, target)
                package.write(target, (Path(PROJECT_NAME) / rel).as_posix())
        staged_tree.rename(tree)
        staged_zip.rename(archive)
    print(f"Exported {len(files)} files to {tree}\n{archive}")


if __name__ == "__main__":
    main()
