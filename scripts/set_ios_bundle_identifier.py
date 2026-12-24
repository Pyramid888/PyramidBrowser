from pathlib import Path

project_file = Path("ios/Runner.xcodeproj/project.pbxproj")
if not project_file.is_file():
    raise SystemExit("iOS Xcode project not found: ios/Runner.xcodeproj/project.pbxproj")

content = project_file.read_text(encoding="utf-8")
old_identifier = "com.pyramid.pyramid_browser"
new_identifier = "com.pyramid.browser"

if new_identifier in content and old_identifier not in content:
    print(f"iOS bundle identifier already set to {new_identifier}")
    raise SystemExit(0)

count = content.count(old_identifier)
if count == 0:
    raise SystemExit(
        f"Expected generated bundle identifier {old_identifier!r} was not found; "
        "refusing to modify the Xcode project."
    )

content = content.replace(old_identifier, new_identifier)
project_file.write_text(content, encoding="utf-8")
print(f"Updated {count} iOS bundle identifier reference(s) to {new_identifier}")
