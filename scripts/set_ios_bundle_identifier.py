from pathlib import Path
import re

project_file = Path("ios/Runner.xcodeproj/project.pbxproj")
if not project_file.is_file():
    raise SystemExit("iOS Xcode project not found: ios/Runner.xcodeproj/project.pbxproj")

content = project_file.read_text(encoding="utf-8")
new_identifier = "com.pyramid.browser"

setting = re.compile(r"(?m)^(\s*PRODUCT_BUNDLE_IDENTIFIER\s*=\s*)([^;]+)(;)")
updated_values = []

def update_identifier(match):
    current = match.group(2).strip()
    if current == new_identifier:
        updated_values.append(current)
        return match.group(0)

    suffix = ""
    if current.endswith(".RunnerUITests"):
        suffix = ".RunnerUITests"
    elif current.endswith(".RunnerTests"):
        suffix = ".RunnerTests"

    updated = new_identifier + suffix
    updated_values.append(updated)
    return f"{match.group(1)}{updated}{match.group(3)}"

updated_content, setting_count = setting.subn(update_identifier, content)

if setting_count == 0:
    raise SystemExit("No PRODUCT_BUNDLE_IDENTIFIER build settings were found in the generated Xcode project.")

if new_identifier not in updated_values:
    raise SystemExit("The Runner bundle identifier could not be updated.")

if updated_content != content:
    project_file.write_text(updated_content, encoding="utf-8")

print(f"iOS application bundle identifier: {new_identifier}")
print(f"Updated {setting_count} Xcode bundle identifier build setting(s).")


def update_optional_file(path: Path, transform, description: str) -> None:
    if not path.is_file():
        return
    original = path.read_text(encoding="utf-8")
    updated = transform(original)
    if updated != original:
        path.write_text(updated, encoding="utf-8")
    print(f"Configured {description}: {path}")


def set_ios_display_names(content: str) -> str:
    for key in ("CFBundleName", "CFBundleDisplayName"):
        pattern = re.compile(
            rf"(<key>{key}</key>\s*<string>)[^<]*(</string>)",
            re.MULTILINE,
        )
        content, count = pattern.subn(r"\1StrasseBrowser\2", content, count=1)
        if count == 0:
            if key == "CFBundleName":
                raise RuntimeError(f"{key} was not found in the generated Info.plist.")
    return content


def set_android_display_name(content: str) -> str:
    application = re.search(r"<application\b[^>]*>", content, re.DOTALL)
    if application is None:
        raise RuntimeError("The Android application element was not found in AndroidManifest.xml.")
    tag = application.group(0)
    label = re.search(r'\bandroid:label="[^"]*"', tag)
    if label is not None:
        new_tag = tag[:label.start()] + 'android:label="StrasseBrowser"' + tag[label.end():]
    else:
        new_tag = tag[:-1] + ' android:label="StrasseBrowser">'
    return content[:application.start()] + new_tag + content[application.end():]


def set_windows_resource_names(content: str) -> str:
    replacements = {
        "FileDescription": "StrasseBrowser",
        "InternalName": "StrasseBrowser",
        "OriginalFilename": "StrasseBrowser.exe",
        "ProductName": "StrasseBrowser",
    }
    for key, value in replacements.items():
        pattern = re.compile(rf'(\bVALUE\s+"{key}",\s*")[^"]*(")')
        content = pattern.sub(lambda match: match.group(1) + value + match.group(2), content)
    return content


def set_windows_window_title(content: str) -> str:
    return re.sub(
        r'(window\.Create\(L")[^"]*(")',
        r'\1StrasseBrowser\2',
        content,
        count=1,
    )


info_plist = Path("ios/Runner/Info.plist")
update_optional_file(info_plist, set_ios_display_names, "iOS application display name")

android_manifest = Path("android/app/src/main/AndroidManifest.xml")
update_optional_file(android_manifest, set_android_display_name, "Android application display name")

windows_resource = Path("windows/runner/Runner.rc")
update_optional_file(windows_resource, set_windows_resource_names, "Windows application resource names")

windows_main = Path("windows/runner/main.cpp")
update_optional_file(windows_main, set_windows_window_title, "Windows main window title")
