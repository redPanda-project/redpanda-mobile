"""Writes the app icons of all platforms from logo.png and logo-lines.png.

Run from any directory (needs Pillow, tested with 9.4):

    python3 tool/app_icon/generate.py

The output is deterministic: a second run produces the same bytes.
"""

import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BACKGROUND = (0xFF, 0xF1, 0xE6, 255)

ANDROID_RES = ROOT / "android/app/src/main/res"
DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
# Margin around the sources so that a crop box never leaves the image.
PAD = 700
# Alpha above which a pixel counts as part of the drawing.
VISIBLE = 8


class Art:
    """A trimmed drawing with its bounding box and enclosing circle."""

    def __init__(self, image):
        image = image.crop(_visible(image).getbbox())
        self.width, self.height = image.size
        padded = Image.new("RGBA", (self.width + 2 * PAD, self.height + 2 * PAD))
        padded.paste(image, (PAD, PAD))
        # Premultiplied alpha: no fringes from the colour of clear pixels.
        self.image = padded.convert("RGBa")
        self.circle = _enclosing_circle(_outline_points(_visible(padded)))

    def render(self, size, scale, centre):
        """The drawing on a clear size x size canvas, [centre] in the middle."""
        half = size / 2 / scale
        box = (
            centre[0] - half,
            centre[1] - half,
            centre[0] + half,
            centre[1] + half,
        )
        small = self.image.resize((size, size), Image.LANCZOS, box=box)
        return small.convert("RGBA")

    def by_width(self, size, fraction):
        """Bounding box centred, its width [fraction] of the canvas."""
        centre = (PAD + self.width / 2, PAD + self.height / 2)
        return self.render(size, size * fraction / self.width, centre)

    def in_circle(self, size, radius):
        """Everything inside a centred circle of [radius] target pixels."""
        x, y, r = self.circle
        return self.render(size, radius / r, (x, y))


def _visible(image):
    return image.getchannel("A").point(lambda a: 255 if a > VISIBLE else 0)


def _outline_points(mask):
    """Corners of the outermost pixels of every row."""
    width, height = mask.size
    data = mask.tobytes()
    points = []
    for y in range(height):
        row = data[y * width : (y + 1) * width]
        left = row.find(255)
        if left < 0:
            continue
        right = row.rfind(255) + 1
        points += [(left, y), (left, y + 1), (right, y), (right, y + 1)]
    return points


def _enclosing_circle(points):
    """Approximate smallest circle around [points] as (x, y, radius)."""
    x = (min(p[0] for p in points) + max(p[0] for p in points)) / 2
    y = (min(p[1] for p in points) + max(p[1] for p in points)) / 2
    # Step towards the farthest point with shrinking steps.
    for step in range(1, 3000):
        far = max(points, key=lambda p: (p[0] - x) ** 2 + (p[1] - y) ** 2)
        x += (far[0] - x) / (step + 1)
        y += (far[1] - y) / (step + 1)
    radius = max(math.hypot(p[0] - x, p[1] - y) for p in points)
    return x, y, radius


def _white(alpha):
    image = Image.new("RGBA", alpha.size, (255, 255, 255, 0))
    image.putalpha(alpha)
    return image


def _dilate(alpha, radius):
    return alpha.filter(ImageFilter.MaxFilter(2 * radius + 1))


def _status_glyph(lines):
    """A solid head with ears, eyes and nose cut out, made from the lines.

    The line drawing itself is unreadable at 24 px.
    """
    margin = 40
    alpha = Image.new("L", (lines.width + 2 * margin, lines.height + 2 * margin))
    alpha.paste(lines.getchannel("A"), (margin, margin))
    strokes = alpha.point(lambda a: 255 if a > 127 else 0)

    def region(mask, seed):
        """The connected area of equal value around [seed]."""
        filled = mask.copy()
        ImageDraw.floodfill(filled, seed, 128)
        return filled.point(lambda v: 255 if v == 128 else 0)

    def stroke_in(box):
        """The stroke whose first pixel lies in [box] of the line art."""
        for y in range(box[1] + margin, box[3] + margin + 1):
            for x in range(box[0] + margin, box[2] + margin + 1):
                if strokes.getpixel((x, y)):
                    return region(strokes, (x, y))
        raise ValueError(f"no stroke in {box}")

    closed = _dilate(strokes, 4)
    # Everything the background outside the head cannot reach.
    outside = region(_dilate(strokes, 3), (0, 0))
    head = ImageChops.invert(outside)

    cut = Image.new("L", alpha.size)
    for ear in ((110, 120), (690, 140)):
        cut = ImageChops.lighter(cut, region(closed, (ear[0] + margin, ear[1] + margin)))
    for box, grow in (
        ((241, 330, 273, 398), 20),  # left eye
        ((509, 333, 542, 407), 20),  # right eye
        ((327, 404, 469, 562), 14),  # nose and mouth
    ):
        cut = ImageChops.lighter(cut, _dilate(stroke_in(box), grow))
    return _white(ImageChops.subtract(head, cut))


def _rounded(size, margin, radius, art):
    """[art] on a rounded background square, clear outside it."""
    big = 4
    mask = Image.new("L", (size * big, size * big))
    ImageDraw.Draw(mask).rounded_rectangle(
        (
            round(margin * big),
            round(margin * big),
            round((size - margin) * big) - 1,
            round((size - margin) * big) - 1,
        ),
        radius=radius * big,
        fill=255,
    )
    plate = Image.new("RGBA", (size, size), BACKGROUND)
    plate.putalpha(mask.resize((size, size), Image.LANCZOS))
    plate.alpha_composite(art)
    return plate


def _full_bleed(size, art):
    plate = Image.new("RGBA", (size, size), BACKGROUND)
    plate.alpha_composite(art)
    return plate.convert("RGB")


def _save(image, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, "PNG", optimize=True)


def android(logo, lines, glyph):
    for density, factor in DENSITIES.items():
        mipmap = ANDROID_RES / f"mipmap-{density}"
        # Adaptive layers: 108 dp canvas, safe zone a circle of 66 dp.
        layer = round(108 * factor)
        safe = (33 - 0.25) * factor
        _save(logo.in_circle(layer, safe), mipmap / "ic_launcher_foreground.png")
        _save(lines.in_circle(layer, safe), mipmap / "ic_launcher_monochrome.png")
        # Classic icon for launchers without adaptive icons.
        size = round(48 * factor)
        art = logo.by_width(size, 0.83)
        _save(
            _rounded(size, 2 * factor, 8 * factor, art),
            mipmap / "ic_launcher.png",
        )
        _save(
            glyph.by_width(round(24 * factor), 22 / 24),
            ANDROID_RES / f"drawable-{density}" / "ic_notification.png",
        )


def ios(logo):
    folder = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    for path in sorted(folder.glob("*.png")):
        # "Icon-App-83.5x83.5@2x.png" is 167 px wide.
        points, scale = path.stem.removeprefix("Icon-App-").split("@")
        size = round(float(points.split("x")[0]) * int(scale.removesuffix("x")))
        _save(_full_bleed(size, logo.by_width(size, 0.86)), path)


def macos(logo):
    folder = ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
    for size in (16, 32, 64, 128, 256, 512, 1024):
        # Apple's grid: an 824 px plate on a 1024 px canvas.
        unit = size / 1024
        art = logo.by_width(size, 0.70)
        _save(
            _rounded(size, 100 * unit, 185 * unit, art),
            folder / f"app_icon_{size}.png",
        )


def windows(logo):
    images = [
        _rounded(s, s / 32, s * 0.18, logo.by_width(s, 0.88))
        for s in (16, 24, 32, 48, 64, 128, 256)
    ]
    images[-1].save(
        ROOT / "windows/runner/resources/app_icon.ico",
        "ICO",
        sizes=[i.size for i in images],
        append_images=images[:-1],
    )


def web(logo):
    folder = ROOT / "web"
    # No background: the head is larger and reads on light and dark tabs.
    _save(logo.by_width(16, 1.0), folder / "favicon.png")
    for size in (192, 512):
        # Opaque, as it is also the apple-touch-icon.
        _save(
            _full_bleed(size, logo.by_width(size, 0.86)),
            folder / f"icons/Icon-{size}.png",
        )
        # Maskable: inside the circle of 80 % diameter.
        _save(
            _full_bleed(size, logo.in_circle(size, size * 0.4 - 0.5)),
            folder / f"icons/Icon-maskable-{size}.png",
        )


def main():
    logo = Art(Image.open(HERE / "logo.png").convert("RGBA"))
    line_art = Image.open(HERE / "logo-lines.png").convert("RGBA")
    # Slightly heavier strokes, so that the themed icon does not fade away.
    widened = Image.new("L", (line_art.width + 8, line_art.height + 8))
    widened.paste(line_art.getchannel("A"), (4, 4))
    lines = Art(_white(_dilate(widened, 3)))
    glyph = Art(_status_glyph(line_art))

    android(logo, lines, glyph)
    ios(logo)
    macos(logo)
    windows(logo)
    web(logo)


if __name__ == "__main__":
    main()
