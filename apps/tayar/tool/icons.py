#!/usr/bin/env python3
"""Tayar's icons and splash: the kit's bike, paper on ink.

    python3 apps/tayar/tool/icons.py        # from the repo root

Needs cairosvg and Pillow. The bike is MadarGlyph.bike
(packages/design_system/lib/src/glyphs.dart), copied below. Writes the launcher
icon of both phones (adaptive and themed on Android), the white mark of a
notification, and the mark of the start screen.
"""

import io
import json
import os

import cairosvg
from PIL import Image, ImageDraw

APP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(APP, "android/app/src/main/res")
IOS = os.path.join(APP, "ios/Runner/Assets.xcassets")

INK, PAPER = "#0D1A1E", "#EAF0F1"
WHEELS = [(6, 16), (18, 16)]
FRAME = "M6 16 10 8h4l4 8M10 8l4 8M13 5h3"
STROKE = 2.5
MIDDLE = (12, 12.25)  # of the bike as drawn, on its grid of 24


def wheel(x: float, y: float) -> str:
    return f"M{x - 3.5} {y}a3.5 3.5 0 1 0 7 0a3.5 3.5 0 1 0 -7 0z"


BIKE = [*(wheel(*w) for w in WHEELS), FRAME]


def write(path: str, text: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as out:
        out.write(text)


def vector(size: int, bike: float, color: str) -> str:
    """The bike as an Android drawable, [bike] wide on a square of [size]."""
    scale = bike / 24
    x, y = size / 2 - MIDDLE[0] * scale, size / 2 - MIDDLE[1] * scale
    lines = "\n".join(
        f'        <path android:pathData="{d}" android:strokeColor="{color}" android:strokeWidth="{STROKE}"'
        ' android:strokeLineCap="round" android:strokeLineJoin="round"/>'
        for d in BIKE
    )
    return f"""<?xml version="1.0" encoding="utf-8"?>
<!-- The kit's bike (tool/icons.py). -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="{size}dp" android:height="{size}dp" android:viewportWidth="{size}" android:viewportHeight="{size}">
    <group android:translateX="{x:.3f}" android:translateY="{y:.3f}" android:scaleX="{scale:.4f}" android:scaleY="{scale:.4f}">
{lines}
    </group>
</vector>
"""


def picture(px: int, bike: float, color: str, ground: str | None = None) -> Image.Image:
    """The bike as a picture, [bike] of the width of a square of [px]."""
    scale = px * bike / 24
    x, y = px / 2 - MIDDLE[0] * scale, px / 2 - MIDDLE[1] * scale
    lines = "".join(f'<path d="{d}"/>' for d in BIKE)
    back = f'<rect width="{px}" height="{px}" fill="{ground}"/>' if ground else ""
    svg = (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{px}" height="{px}">{back}'
        f'<g transform="translate({x} {y}) scale({scale})" fill="none" stroke="{color}" stroke-width="{STROKE}"'
        f' stroke-linecap="round" stroke-linejoin="round">{lines}</g></svg>'
    )
    return Image.open(io.BytesIO(cairosvg.svg2png(svg.encode(), output_width=px, output_height=px))).convert("RGBA")


def rounded(icon: Image.Image, corner: float) -> Image.Image:
    big = Image.new("L", (icon.width * 4,) * 2, 0)
    ImageDraw.Draw(big).rounded_rectangle((0, 0, big.width - 1, big.width - 1), big.width * corner, fill=255)
    icon.putalpha(big.resize(icon.size, Image.LANCZOS))
    return icon


def android() -> None:
    write(f"{RES}/drawable/ic_launcher_foreground.xml", vector(108, 64, PAPER))
    write(f"{RES}/drawable/ic_launcher_monochrome.xml", vector(108, 64, "#000000"))
    write(f"{RES}/drawable/ic_stat_tayar.xml", vector(24, 24, "#FFFFFF"))
    # The system cuts a circle of two thirds out of this one.
    write(f"{RES}/drawable/splash.xml", vector(288, 128, "@color/splash_mark"))
    for name in ("ic_launcher", "ic_launcher_round"):
        write(
            f"{RES}/mipmap-anydpi-v26/{name}.xml",
            """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@drawable/ic_launcher_foreground"/>
    <monochrome android:drawable="@drawable/ic_launcher_monochrome"/>
</adaptive-icon>
""",
        )
    # Android 7 knows no layers.
    for dpi, px in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
        os.makedirs(f"{RES}/mipmap-{dpi}", exist_ok=True)
        rounded(picture(px, 0.68, PAPER, INK), 0.2).save(f"{RES}/mipmap-{dpi}/ic_launcher.png", optimize=True)
        rounded(picture(px, 0.6, PAPER, INK), 0.5).save(f"{RES}/mipmap-{dpi}/ic_launcher_round.png", optimize=True)


def ios() -> None:
    info = {"author": "tool/icons.py", "version": 1}
    icon = f"{IOS}/AppIcon.appiconset"
    os.makedirs(icon, exist_ok=True)
    # One size: Xcode makes the others. The App Store refuses alpha.
    picture(1024, 0.68, PAPER, INK).convert("RGB").save(f"{icon}/icon-1024.png", optimize=True)
    image = {"filename": "icon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}
    write(f"{icon}/Contents.json", json.dumps({"images": [image], "info": info}, indent=2) + "\n")

    launch = f"{IOS}/LaunchImage.imageset"
    os.makedirs(launch, exist_ok=True)
    images = []
    for name, color, dark in (("LaunchImage", INK, False), ("LaunchImageDark", PAPER, True)):
        for scale in (1, 2, 3):
            file = f"{name}{f'@{scale}x' if scale > 1 else ''}.png"
            picture(128 * scale, 1, color).save(f"{launch}/{file}", optimize=True)
            image = {"filename": file, "idiom": "universal", "scale": f"{scale}x"}
            if dark:
                image["appearances"] = [{"appearance": "luminosity", "value": "dark"}]
            images.append(image)
    write(f"{launch}/Contents.json", json.dumps({"images": images, "info": info}, indent=2) + "\n")


if __name__ == "__main__":
    android()
    ios()
