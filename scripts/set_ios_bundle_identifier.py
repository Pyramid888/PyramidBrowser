from pathlib import Path
import re

project_file = Path("ios/Runner.xcodeproj/project.pbxproj")
if not project_file.is_file():
    raise SystemExit("iOS Xcode project not found: ios/Runner.xcodeproj/project.pbxproj")

content = project_file.read_text(encoding="utf-8")
new_identifier = "com.pyramid.browser"

setting = re.compile(r"(?m)^(\\s*PRODUCT_BUNDLE_IDENTIFIER\\s*=\\s*)([^;]+)(;)")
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
