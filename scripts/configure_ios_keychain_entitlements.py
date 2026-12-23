#!/usr/bin/env python3
"""Configure iOS Keychain Sharing and Face ID usage for PyramidVault."""

from __future__ import annotations

import plistlib
import re
from pathlib import Path

PROJECT = Path("ios/Runner.xcodeproj/project.pbxproj")
RUNNER = Path("ios/Runner")
INFO_PLIST = RUNNER / "Info.plist"
ENTITLEMENTS = RUNNER / "Runner.entitlements"


def read_plist(path: Path) -> dict:
    if not path.is_file():
        return {}
    with path.open("rb") as stream:
        value = plistlib.load(stream)
    if not isinstance(value, dict):
        raise ValueError(f"Invalid property list: {path}")
    return value


def write_plist(path: Path, value: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("wb") as stream:
        plistlib.dump(value, stream, fmt=plistlib.FMT_XML, sort_keys=False)


def configure_entitlements() -> None:
    values = read_plist(ENTITLEMENTS)
    # flutter_secure_storage's Secure Enclave implementation requires the
    # Keychain Sharing entitlement even when the app has no shared group.
    values["keychain-access-groups"] = []
    write_plist(ENTITLEMENTS, values)


def configure_face_id_usage() -> None:
    values = read_plist(INFO_PLIST)
    values["NSFaceIDUsageDescription"] = (
        "PyramidBrowser utilise Face ID pour protéger l'accès au coffre PyramidVault."
    )
    write_plist(INFO_PLIST, values)


def configure_project() -> None:
    if not PROJECT.is_file():
        raise FileNotFoundError(f"Missing generated Xcode project: {PROJECT}")

    lines = PROJECT.read_text(encoding="utf-8").splitlines(keepends=True)
    changed = 0
    index = 0

    while index < len(lines):
        if "isa = XCBuildConfiguration;" not in lines[index]:
            index += 1
            continue

        settings_line = next(
            (
                position
                for position in range(index + 1, min(index + 16, len(lines)))
                if re.search(r"\bbuildSettings\s*=\s*\{", lines[position])
            ),
            None,
        )
        if settings_line is None:
            index += 1
            continue

        settings_start = settings_line + 1
        settings_end = settings_start
        while settings_end < len(lines) and lines[settings_end].strip() != "};":
            settings_end += 1
        if settings_end >= len(lines):
            raise RuntimeError("Unterminated buildSettings dictionary in project.pbxproj.")

        body = lines[settings_start:settings_end]
        body_text = "".join(body)

        # Do not attach the application's Keychain entitlement to test bundles.
        if "RunnerTests" not in body_text and "RunnerUITests" not in body_text:
            entitlement_line = "CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;"
            existing = next(
                (
                    offset
                    for offset, line in enumerate(body)
                    if "CODE_SIGN_ENTITLEMENTS" in line
                ),
                None,
            )
            if existing is None:
                body.append("\t\t\t\t" + entitlement_line + "\n")
            else:
                old_line = body[existing]
                indentation = old_line[: len(old_line) - len(old_line.lstrip())]
                body[existing] = indentation + entitlement_line + "\n"

            lines[settings_start:settings_end] = body
            settings_end = settings_start + len(body)
            changed += 1

        index = settings_end + 1

    if changed < 3:
        raise RuntimeError(
            "Could not configure the Runner Xcode build settings for Keychain Sharing; "
            f"only {changed} build settings dictionaries were updated."
        )

    PROJECT.write_text("".join(lines), encoding="utf-8")


def main() -> None:
    configure_entitlements()
    configure_face_id_usage()
    configure_project()
    print(f"Configured Keychain Sharing in {ENTITLEMENTS} and {changed_configurations()} Xcode build settings.")


def changed_configurations() -> int:
    text = PROJECT.read_text(encoding="utf-8")
    return text.count("CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;")


if __name__ == "__main__":
    main()
