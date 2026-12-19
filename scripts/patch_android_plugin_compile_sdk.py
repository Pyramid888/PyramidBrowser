#!/usr/bin/env python3
"""Align cached Flutter Android plugins with the app's Android SDK level."""

from __future__ import annotations

import os
import re
from pathlib import Path

COMPILE_SDK = 37
PUB_CACHE = Path(os.environ.get("PUB_CACHE", Path.home() / ".pub-cache")).expanduser()
HOSTED_PACKAGES = PUB_CACHE / "hosted" / "pub.dev"
DECLARATION = re.compile(r"^(\s*)compileSdk(?:Version)?\b.*$")


def main() -> None:
    if not HOSTED_PACKAGES.is_dir():
        raise FileNotFoundError(f"Flutter pub cache not found: {HOSTED_PACKAGES}")

    gradle_files = sorted(HOSTED_PACKAGES.glob("*/android/build.gradle"))
    gradle_files += sorted(HOSTED_PACKAGES.glob("*/android/build.gradle.kts"))
    file_picker_files = [
        path for path in gradle_files
        if path.parent.parent.name.startswith("file_picker-")
    ]
    if not file_picker_files:
        raise FileNotFoundError(
            "The file_picker Android Gradle project was not found in the Flutter pub cache."
        )

    changed_files: list[Path] = []
    file_picker_patched = False
    for gradle_file in gradle_files:
        original = gradle_file.read_text(encoding="utf-8")
        lines = original.splitlines(keepends=True)
        changed = False
        for index, line in enumerate(lines):
            match = DECLARATION.match(line.rstrip("\r\n"))
            if not match:
                continue
            indent = match.group(1)
            newline = "\r\n" if line.endswith("\r\n") else "\n" if line.endswith("\n") else ""
            replacement = f"{indent}compileSdk = {COMPILE_SDK}{newline}"
            if line != replacement:
                lines[index] = replacement
                changed = True

        if changed:
            gradle_file.write_text("".join(lines), encoding="utf-8")
            changed_files.append(gradle_file)

        if gradle_file in file_picker_files:
            updated = gradle_file.read_text(encoding="utf-8")
            file_picker_patched = bool(
                re.search(r"^\s*compileSdk\s*=\s*37\s*$", updated, re.MULTILINE)
            )

    if not file_picker_patched:
        details = "\n".join(str(path) for path in file_picker_files)
        raise RuntimeError(
            "Could not set file_picker's Android compileSdk to 37. Checked:\n" + details
        )

    print(f"Android plugin compileSdk set to {COMPILE_SDK}.")
    print(f"Updated {len(changed_files)} plugin Gradle file(s).")
    for path in changed_files:
        print(f"  {path}")


if __name__ == "__main__":
    main()
