#!/usr/bin/env python3
"""Configure iOS Keychain Sharing and Face ID usage for PyramidVault."""

from __future__ import annotations

import plistlib
import re
from pathlib import Path

PROJECT = Path("ios/Runner.xcodeproj/project.pbxproj")
RUNNER = Path("ios/Runner")
INFO_PLIST = RUNNER / "Info.plist"
ENTITLEMENTS = {
    "Debug": RUNNER / "DebugProfile.entitlements",
    "Profile": RUNNER / "DebugProfile.entitlements",
    "Release": RUNNER / "Release.entitlements",
}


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
    for path in set(ENTITLEMENTS.values()):
        values = read_plist(path)
        # flutter_secure_storage's Secure Enclave implementation requires the
        # Keychain Sharing entitlement even when the app has no shared group.
        values["keychain-access-groups"] = []
        write_plist(path, values)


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
    changed: set[str] = set()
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

        # The configuration name belongs to the outer XCBuildConfiguration
        # object, immediately after its buildSettings dictionary.
        configuration = None
        for position in range(settings_end + 1, min(settings_end + 10, len(lines))):
            match = re.search(r"\bname\s*=\s*(Debug|Profile|Release)\s*;", lines[position])
            if match:
                configuration = match.group(1)
                break
            if "isa = XCBuildConfiguration;" in lines[position]:
                break

        body = lines[settings_start:settings_end]
        body_text = "".join(body)
        is_runner_target = (
            "PRODUCT_BUNDLE_IDENTIFIER" in body_text
            and "RunnerTests" not in body_text
        )

        if configuration in ENTITLEMENTS and is_runner_target:
            entitlement_path = ENTITLEMENTS[configuration].relative_to(Path("ios")).as_posix()
            entitlement_line = f"CODE_SIGN_ENTITLEMENTS = {entitlement_path};"

            existing = next(
                (
                    offset
                    for offset, line in enumerate(body)
                    if "CODE_SIGN_ENTITLEMENTS" in line
                ),
                None,
            )
            if existing is None:
                indentation = "\t\t\t\t"
                body.append(indentation + entitlement_line + "\n")
            else:
                old_line = body[existing]
                indentation = old_line[: len(old_line) - len(old_line.lstrip())]
                body[existing] = indentation + entitlement_line + "\n"

            lines[settings_start:settings_end] = body
            # Recompute the position because the body may have gained a line.
            settings_end = settings_start + len(body)
            changed.add(configuration)

        index = settings_end + 1

    required = {"Debug", "Profile", "Release"}
    if changed != required:
        raise RuntimeError(
            "Could not configure all Runner build configurations for Keychain Sharing; "
            f"found: {sorted(changed)}. Review the generated project.pbxproj before building."
        )

    PROJECT.write_text("".join(lines), encoding="utf-8")


def main() -> None:
    configure_entitlements()
    configure_face_id_usage()
    configure_project()
    print("Configured Keychain Sharing and Face ID usage for Runner Debug/Profile/Release.")


if __name__ == "__main__":
    main()
