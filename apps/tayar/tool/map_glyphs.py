#!/usr/bin/env python3
"""The letters on the map: IBM Plex Sans Arabic as the files MapLibre reads.

MapLibre draws no font file. It wants each letter as a small picture of its
distance to the outline, 256 letters a file ("glyph ranges"). This makes them
from the kit's own fonts, so the map speaks in the app's voice, in both scripts.

    python3 apps/tayar/tool/map_glyphs.py        # from the repo root

Needs fontTools, Pillow, numpy and scipy. Run it again only when the kit's
fonts change. Writes apps/tayar/assets/map/glyphs/<font>/<range>.pbf.
"""

import math
import os
import shutil

import numpy as np
from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw, ImageFont
from scipy.ndimage import distance_transform_edt

APP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONTS = os.path.join(APP, "../../packages/design_system/assets/fonts")
OUT = os.path.join(APP, "assets/map/glyphs")
WEIGHTS = {"Plex-Medium": "IBMPlexSansArabic-Medium.ttf", "Plex-Bold": "IBMPlexSansArabic-Bold.ttf"}

# Latin and its accents, Arabic, punctuation, and the joined shapes of the
# Arabic letters, which is what MapLibre asks for after shaping a word.
RANGES = (0, 256, 1536, 1792, 8192, 64256, 64512, 64768, 65024)

SIZE = 24  # The letters' height, fixed by the format,
BORDER = 3  # the margin round each one,
FINE = 8  # and how much larger they are drawn to measure from.


def varint(n: int) -> bytes:
    out = bytearray()
    while n > 127:
        out.append(n & 127 | 128)
        n >>= 7
    return bytes([*out, n])


def number(field: int, n: int) -> bytes:
    return varint(field << 3) + varint(n)


def signed(field: int, n: int) -> bytes:
    return number(field, n << 1 if n >= 0 else (-n << 1) - 1)


def block(field: int, body: bytes) -> bytes:
    return varint(field << 3 | 2) + varint(len(body)) + body


def outline(font, letter: str):
    """The letter's distance picture, and its box from the baseline."""
    em = SIZE * FINE
    left, base = em, em * 2
    page = Image.new("L", (em * 4, em * 4), 0)
    ImageDraw.Draw(page).text((left, base), letter, font=font, fill=255, anchor="ls")
    ink = np.asarray(page) > 127
    if not ink.any():
        return None
    ys, xs = np.nonzero(ink)
    x0, x1 = math.floor((xs.min() - left) / FINE), math.ceil((xs.max() + 1 - left) / FINE)
    y0, y1 = math.floor((ys.min() - base) / FINE), math.ceil((ys.max() + 1 - base) / FINE)
    pad = BORDER * FINE
    box = ink[base + y0 * FINE - pad : base + y1 * FINE + pad, left + x0 * FINE - pad : left + x1 * FINE + pad]
    away = (distance_transform_edt(~box) - distance_transform_edt(box)) / FINE
    away = away.reshape(y1 - y0 + 2 * BORDER, FINE, x1 - x0 + 2 * BORDER, FINE).mean((1, 3))
    # 192 is the outline, and 8 pixels of distance cover the whole scale.
    picture = np.clip(np.round(255 - 255 * (away / 8 + 0.25)), 0, 255).astype(np.uint8)
    return picture.tobytes(), x1 - x0, y1 - y0, x0, y0


def main() -> None:
    shutil.rmtree(OUT, ignore_errors=True)
    for name, file in WEIGHTS.items():
        path = os.path.join(FONTS, file)
        table = TTFont(path)
        letters, widths, em = table.getBestCmap(), table["hmtx"], table["head"].unitsPerEm
        font = ImageFont.truetype(path, SIZE * FINE, layout_engine=ImageFont.LAYOUT_BASIC)
        ascent = round(table["hhea"].ascent * SIZE / em)
        os.makedirs(os.path.join(OUT, name))
        for start in RANGES:
            body = b""
            for code in range(start, start + 256):
                # Whole sentences as one letter (U+FDFA and on) are in no
                # street's name, and wider than the format allows.
                if code not in letters or widths[letters[code]][0] > 2.5 * em:
                    continue
                drawn = outline(font, chr(code))
                picture, width, height, x, y = drawn or (b"", 0, 0, 0, -ascent)
                glyph = number(1, code) + (block(2, picture) if picture else b"")
                glyph += number(3, width) + number(4, height) + signed(5, x) + signed(6, -y - ascent)
                glyph += number(7, max(0, round(widths[letters[code]][0] * SIZE / em)))
                body += block(3, glyph)
            span = f"{start}-{start + 255}"
            stack = block(1, name.encode()) + block(2, span.encode()) + body
            with open(os.path.join(OUT, name, f"{span}.pbf"), "wb") as out:
                out.write(block(1, stack))


if __name__ == "__main__":
    main()
