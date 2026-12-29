"""Madar Kitchen's icon, on every platform: python scripts/make-icons.py (needs Pillow).

A chef's hat, cut like the rest of the family (Tayar's bike, Dawam's د): one
chunky paper-white shape on ink. Drawn on a 24-unit grid.
"""
from pathlib import Path

from PIL import Image, ImageDraw

APP = Path(__file__).resolve().parent.parent
INK, PAPER = (13, 26, 30), (234, 240, 241)


def hat(size, scale, fill=PAPER):
    """The hat, centred on a transparent square; `scale` is the 24-unit grid's share of it."""
    k = 4
    w = size * k
    u = w * scale / 24
    o = (w - 24 * u) / 2
    im = Image.new("RGBA", (w, w), fill + (0,))
    d = ImageDraw.Draw(im)
    p = lambda x, y: (o + x * u, o + (y - 0.35) * u)
    for x, y, r in ((6.7, 10.2, 4.3), (12, 7.9, 5.1), (17.3, 10.2, 4.3)):
        d.ellipse((*p(x - r, y - r), *p(x + r, y + r)), fill=fill + (255,))
    d.rounded_rectangle((*p(6.1, 9), *p(17.9, 17)), 0.7 * u, fill=fill + (255,))
    d.rounded_rectangle((*p(6.1, 18.3), *p(17.9, 21.7)), 1.3 * u, fill=fill + (255,))
    return im.resize((size, size), Image.LANCZOS)


def tile(size, scale=0.66, rounded=False):
    k = 4
    im = Image.new("RGBA", (size, size), INK + (255,))
    im.alpha_composite(hat(size, scale))
    if not rounded:
        return im.convert("RGB")
    m = Image.new("L", (size * k, size * k))
    ImageDraw.Draw(m).rounded_rectangle((0, 0, size * k - 1, size * k - 1), size * k * 0.22, fill=255)
    im.putalpha(m.resize((size, size), Image.LANCZOS))
    return im


if __name__ == "__main__":
    a, t = APP / "assets", APP / "src-tauri/icons"
    tile(1024).save(a / "icon.png")
    # Android masks the layers itself: the shape stays in the middle two thirds.
    hat(512, 0.44).save(a / "android-icon-foreground.png")
    Image.new("RGB", (512, 512), INK).save(a / "android-icon-background.png")
    hat(432, 0.44, (255, 255, 255)).save(a / "android-icon-monochrome.png")
    hat(1024, 0.6).save(a / "splash-icon.png")
    tile(48, rounded=True).save(a / "favicon.png")
    for name, size in (("32x32", 32), ("128x128", 128), ("128x128@2x", 256), ("icon", 512)):
        tile(size, rounded=True).save(t / f"{name}.png")
