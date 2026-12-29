"""Regenerate the HomeData app icon set.

Starts from the original artwork (scripts/app-icon/source-1024.png), redraws the
thermometer and humidity droplet upright and vertically centred on one line, and
adds a small Nostr badge (the CC0 ostrich icon by Andrea Nicolini,
https://github.com/mbarulli/nostr-logo) with the word "Nostr" in the top-right
corner. Every size in HomeData/Assets.xcassets/AppIcon.appiconset is then
downsampled from that one 1024 px master with a Lanczos filter.

At 16 and 32 pt (16, 32 and 64 px) the word "Nostr" and the badge details turn
to mush, so those sizes use a simplified master: the word is dropped and the
badge is drawn larger, keeping the purple ostrich tile readable.

The existing Mac icons are full-bleed squares with no transparency and no
rounded corners, like the iOS icon, and this script keeps that convention.

Usage: python3 scripts/make_app_icon.py
"""

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "scripts" / "app-icon"
ICONSET = ROOT / "HomeData" / "Assets.xcassets" / "AppIcon.appiconset"

# Region holding the two sensor glyphs on the source artwork, (left, top, right, bottom).
SENSOR_REGION = (128, 258, 334, 448)
GOLD = (208, 164, 89)
SUPERSAMPLE = 4

# Nostr badge placement on the 1024 px master.
BADGE_SIZE = 164
BADGE_POS = (818, 50)
WORD_WIDTH = 176
WORD_GAP = 14

# Simplified small-size master: a larger badge and no word, kept clear of the
# signal arcs (which end at x=757 on the source artwork).
SMALL_BADGE_SIZE = 244
SMALL_BADGE_POS = (772, 8)
SMALL_MAX_POINTS = 32


def erase_region(pixels, region):
    """Replace a region with the background, bilinearly interpolated from its border."""
    left, top, right, bottom = region
    edge = 4
    top_row = pixels[top - edge : top, left:right].mean(axis=0)
    bottom_row = pixels[bottom : bottom + edge, left:right].mean(axis=0)
    left_col = pixels[top:bottom, left - edge : left].mean(axis=1)
    right_col = pixels[top:bottom, right : right + edge].mean(axis=1)
    v = np.linspace(0, 1, bottom - top)[:, None, None]
    u = np.linspace(0, 1, right - left)[None, :, None]
    vertical = top_row[None] * (1 - v) + bottom_row[None] * v
    horizontal = left_col[:, None] * (1 - u) + right_col[:, None] * u
    out = pixels.copy()
    out[top:bottom, left:right] = (vertical + horizontal) / 2
    return out


def sensor_glyphs(size):
    """Upright thermometer and droplet in gold, vertically centred on the same line."""
    k = SUPERSAMPLE
    layer = Image.new("RGBA", (size * k, size * k), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)

    def s(*values):
        return [round(v * k) for v in values]

    # Thermometer: outlined tube and bulb, filled stem and bulb inside.
    tx, top, bulb_y = 182, 284, 400
    outer_w, stroke, outer_r = 34, 8, 31
    draw.rounded_rectangle(s(tx - outer_w / 2, top, tx + outer_w / 2, bulb_y), radius=round(outer_w / 2 * k), fill=GOLD)
    draw.ellipse(s(tx - outer_r, bulb_y - outer_r, tx + outer_r, bulb_y + outer_r), fill=GOLD)
    inner_w, inner_r = outer_w - 2 * stroke, outer_r - stroke
    clear = (0, 0, 0, 0)
    draw.rounded_rectangle(s(tx - inner_w / 2, top + stroke, tx + inner_w / 2, bulb_y), radius=round(inner_w / 2 * k), fill=clear)
    draw.ellipse(s(tx - inner_r, bulb_y - inner_r, tx + inner_r, bulb_y + inner_r), fill=clear)
    stem_w, fill_r = 7, inner_r - 5
    draw.rounded_rectangle(s(tx - stem_w / 2, top + stroke + 10, tx + stem_w / 2, bulb_y), radius=round(stem_w / 2 * k), fill=GOLD)
    draw.ellipse(s(tx - fill_r, bulb_y - fill_r, tx + fill_r, bulb_y + fill_r), fill=GOLD)
    therm_bottom = bulb_y + outer_r

    # Droplet: a circle with a pointed top whose sides meet the circle tangentially,
    # sharing the thermometer's vertical centre.
    dx, drop_r, drop_h = 282, 33, 112
    drop_top = (top + therm_bottom) / 2 - drop_h / 2
    circle_y = drop_top + drop_h - drop_r
    sin_t = drop_r / (circle_y - drop_top)
    cos_t = (1 - sin_t**2) ** 0.5
    draw.ellipse(s(dx - drop_r, circle_y - drop_r, dx + drop_r, circle_y + drop_r), fill=GOLD)
    draw.polygon(s(dx, drop_top, dx - drop_r * cos_t, circle_y - drop_r * sin_t, dx + drop_r * cos_t, circle_y - drop_r * sin_t), fill=GOLD)
    return layer.resize((size, size), Image.LANCZOS)


def redraw_sensors(source):
    """Replace the source's hand-drawn (slightly tilted) sensors with upright, aligned ones."""
    pixels = erase_region(np.asarray(source).astype(float), SENSOR_REGION)
    base = Image.fromarray(pixels.clip(0, 255).astype("uint8")).convert("RGBA")
    base.alpha_composite(sensor_glyphs(base.size[0]))
    return base


def load_badge(size):
    badge = Image.open(ASSETS / "nostr-badge-white-on-purple-1024.png").convert("RGBA")
    badge = badge.crop(badge.getchannel("A").getbbox())
    return badge.resize((size, size), Image.LANCZOS)


def compose_full(aligned):
    master = aligned.copy()
    master.alpha_composite(load_badge(BADGE_SIZE), BADGE_POS)
    word = Image.open(ASSETS / "nostr-word-white.png").convert("L")
    height = round(WORD_WIDTH * word.size[1] / word.size[0])
    word = word.resize((WORD_WIDTH, height), Image.LANCZOS)
    white = Image.new("RGBA", word.size, (255, 255, 255, 255))
    white.putalpha(word)
    x = BADGE_POS[0] + (BADGE_SIZE - WORD_WIDTH) // 2
    master.alpha_composite(white, (x, BADGE_POS[1] + BADGE_SIZE + WORD_GAP))
    return master.convert("RGB")


def compose_small(aligned):
    master = aligned.copy()
    master.alpha_composite(load_badge(SMALL_BADGE_SIZE), SMALL_BADGE_POS)
    return master.convert("RGB")


def main():
    source = Image.open(ASSETS / "source-1024.png").convert("RGB")
    aligned = redraw_sensors(source)
    full = compose_full(aligned)
    small = compose_small(aligned)

    full.save(ICONSET / "AppIcon-1024.png", optimize=True)
    for points in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = points * scale
            master = small if points <= SMALL_MAX_POINTS else full
            name = f"AppIcon-mac-{points}@{scale}x.png"
            master.resize((px, px), Image.LANCZOS).save(ICONSET / name, optimize=True)


if __name__ == "__main__":
    main()
