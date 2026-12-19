#!/usr/bin/env python3
"""Generate PyramidBrowser launcher icons from the supplied source image."""

from __future__ import annotations

import json
import re
from pathlib import Path

from PIL import Image, ImageOps

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "assets" / "branding" / "pyramid_browser.jpg"
RESAMPLE = Image.Resampling.LANCZOS

ANDROID_DENSITIES = {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}


def square_icon(source: Image.Image, size: int) -> Image.Image:
    return ImageOps.fit(source, (size, size), method=RESAMPLE, centering=(0.5, 0.5))


def write_android_icon(source: Image.Image) -> bool:
    res = ROOT / "android" / "app" / "src" / "main" / "res"
    if not res.exists():
        return False

    written = 0
    for density, size in ANDROID_DENSITIES.items():
        folder = res / f"mipmap-{density}"
        folder.mkdir(parents=True, exist_ok=True)
        for filename in ("ic_launcher.png", "ic_launcher_round.png", "ic_launcher_foreground.png"):
            square_icon(source, size).save(folder / filename, format="PNG", optimize=True)
            written += 1

    adaptive_xml = list((res / "mipmap-anydpi-v26").glob("*.xml")) if (res / "mipmap-anydpi-v26").exists() else []
    adaptive_text = "\n".join(p.read_text(encoding="utf-8") for p in adaptive_xml)
    if "ic_launcher_foreground" in adaptive_text:
        nodpi = res / "drawable-nodpi"
        nodpi.mkdir(parents=True, exist_ok=True)
        square_icon(source, 432).save(nodpi / "ic_launcher_foreground.png", format="PNG", optimize=True)
        written += 1

    print(f"Android launcher resources generated: {written}")
    return written > 0


def write_android_splash(source: Image.Image) -> bool:
    res = ROOT / "android" / "app" / "src" / "main" / "res"
    if not res.exists():
        return False

    drawable = res / "drawable-nodpi"
    drawable.mkdir(parents=True, exist_ok=True)
    square_icon(source, 432).save(
        drawable / "pyramid_splash_logo.png",
        format="PNG",
        optimize=True,
    )
    print("Android launch logo generated from the application icon")
    return True


def write_ios_icons(source: Image.Image) -> bool:
    app_icon = ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    contents_path = app_icon / "Contents.json"
    if not contents_path.exists():
        return False

    data = json.loads(contents_path.read_text(encoding="utf-8"))
    written = 0
    for entry in data.get("images", []):
        filename = entry.get("filename")
        logical_size = entry.get("size")
        scale = entry.get("scale", "1x")
        if not filename or not logical_size:
            continue

        size_match = re.fullmatch(r"([0-9]+(?:\.[0-9]+)?)x([0-9]+(?:\.[0-9]+)?)", logical_size)
        scale_match = re.fullmatch(r"([0-9]+(?:\.[0-9]+)?)x", scale)
        if not size_match or not scale_match:
            continue

        factor = float(scale_match.group(1))
        width = max(1, round(float(size_match.group(1)) * factor))
        height = max(1, round(float(size_match.group(2)) * factor))
        output = source.resize((width, height), RESAMPLE)
        destination = app_icon / filename
        destination.parent.mkdir(parents=True, exist_ok=True)
        output.save(destination, format="PNG", optimize=True)
        written += 1

    if written == 0:
        raise RuntimeError(f"No valid iOS icon entries found in {contents_path}")
    print(f"iOS AppIcon images generated: {written}")
    return True


def write_windows_icon(source: Image.Image) -> bool:
    icon_path = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
    if not icon_path.parent.exists():
        return False

    icon_path.parent.mkdir(parents=True, exist_ok=True)
    square_icon(source, 256).save(
        icon_path,
        format="ICO",
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )
    print(f"Windows application icon generated: {icon_path}")
    return True


def main() -> None:
    if not SOURCE.exists():
        raise FileNotFoundError(f"Application logo not found: {SOURCE}")

    with Image.open(SOURCE) as opened:
        # Always read the first frame if a future replacement is an animated image.
        opened.seek(0)
        source = opened.convert("RGBA")

    results = [
        write_android_icon(source),
        write_android_splash(source),
        write_ios_icons(source),
        write_windows_icon(source),
    ]
    if not any(results):
        raise RuntimeError("No generated Flutter platform folders were found; run flutter create first.")

    print(f"Logo source: {SOURCE} ({source.width}x{source.height})")


if __name__ == "__main__":
    main()
