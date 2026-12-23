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

    original = PROJECT.read_text(encoding="utf-8")
    pattern = re.compile(
        r"(?P<prefix>isa = XCBuildConfiguration;\s*\n\s*buildSettings = \{)"
        r"(?P<body>.*?)"
        r"(?P<suffix>\n\s*\};\s*\n\s*name = (?P<configuration>Debug|Profile|Release);)",
        re.DOTALL,
    )
    changed: set[str] = set()

    def patch(match: re.Match[str]) -> str:
        body = match.group("body")
        configuration = match.group("configuration")
        if "PRODUCT_BUNDLE_IDENTIFIER" not in body or "RunnerTests" in body:
            return match.group(0)

        entitlement_path = ENTITLEMENTS[configuration].relative_to(Path("ios")).as_posix()
        entitlement_line = f"CODE_SIGN_ENTITLEMENTS = {entitlement_path};"
        lines = body.splitlines()
        existing_index = next(
            (index for index, line in enumerate(lines) if "CODE_SIGN_ENTITLEMENTS" in line),
            None,
        )
        if existing_index is None:
            lines.append("\t\t\t\t" + entitlement_line)
        else:
            indentation = lines[existing_index][: len(lines[existing_index]) - len(lines[existing_index].lstrip())]
            lines[existing_index] = indentation + entitlement_line
        changed.add(configuration)
        return match.group("prefix") + "\n" + "\n".join(lines) + match.group("suffix")

    updated = pattern.sub(patch, original)
    if changed != {"Debug", "Profile", "Release"}:
        raise RuntimeError(
            "Could not configure all Runner build configurations for Keychain Sharing; "
            f"found: {sorted(changed)}. Review the generated project.pbxproj before building."
        )

    PROJECT.write_text(updated, encoding="utf-8")


def main() -> None:
    configure_entitlements()
    configure_face_id_usage()
    configure_project()
    print("Configured Keychain Sharing and Face ID usage for Runner Debug/Profile/Release.")


if __name__ == "__main__":
    main()
