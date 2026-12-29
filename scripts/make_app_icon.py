"""Regenerate the HomeData app icon set.

Starts from the original artwork (scripts/app-icon/source-1024.png), lifts the
humidity droplet so its vertical centre lines up with the thermometer's, and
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
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "scripts" / "app-icon"
ICONSET = ROOT / "HomeData" / "Assets.xcassets" / "AppIcon.appiconset"

# Sensor boxes measured on the source artwork, (left, right, top, bottom).
THERMOMETER = (140, 225, 270, 440)
DROPLET = (240, 318, 320, 428)

# Nostr badge placement on the 1024 px master.
BADGE_SIZE = 164
BADGE_POS = (818, 50)
WORD_WIDTH = 176
WORD_GAP = 14

# Simplified small-size master: a larger badge and no word.
SMALL_BADGE_SIZE = 380
SMALL_BADGE_POS = (600, 44)
SMALL_MAX_POINTS = 32


def background_estimate(pixels, left, right):
    """Smooth background under a sensor, interpolated across its box per row."""
    left_col = pixels[:, left - 8 : left - 2].mean(axis=1)
    right_col = pixels[:, right + 2 : right + 8].mean(axis=1)
    width = pixels.shape[1]
    t = ((np.arange(width) - (left - 5)) / ((right + 5) - (left - 5)))[:, None]
    return left_col[:, None, :] * (1 - t) + right_col[:, None, :] * t


def sensor_mask(pixels, background, box_xy, threshold):
    left, right, top, bottom = box_xy
    diff = np.abs(pixels - background).sum(axis=2)
    box = np.zeros(diff.shape, bool)
    box[top:bottom, left:right] = True
    return (diff > threshold) & box, diff


def vertical_centre(mask):
    rows = np.nonzero(mask)[0]
    return (rows.min() + rows.max()) / 2


def align_droplet(source):
    pixels = np.asarray(source).astype(float)

    therm_bg = background_estimate(pixels, THERMOMETER[0], THERMOMETER[1])
    therm_mask, _ = sensor_mask(pixels, therm_bg, THERMOMETER, 40)

    drop_bg = background_estimate(pixels, DROPLET[0], DROPLET[1])
    drop_mask, diff = sensor_mask(pixels, drop_bg, DROPLET, 40)
    closed = Image.fromarray((drop_mask * 255).astype("uint8"))
    closed = closed.filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.MinFilter(5))
    drop_mask = np.asarray(closed) > 127

    # Soft alpha of the droplet itself, including its anti-aliased edge.
    edge = np.asarray(Image.fromarray((drop_mask * 255).astype("uint8")).filter(ImageFilter.MaxFilter(5))) > 127
    alpha = np.clip((diff - 12) / 50, 0, 1) * edge

    # The erase area reaches further out to take the droplet's faint shadow too.
    halo = np.asarray(Image.fromarray((drop_mask * 255).astype("uint8")).filter(ImageFilter.MaxFilter(13))) > 127
    erase = np.maximum(np.clip((diff - 3) / 20, 0, 1) * halo, alpha)
    erase = np.asarray(Image.fromarray((erase * 255).astype("uint8")).filter(ImageFilter.GaussianBlur(1.2))) / 255
    erase = np.maximum(erase, alpha)

    shift = round(vertical_centre(therm_mask) - vertical_centre(drop_mask))
    if shift >= 0:
        raise SystemExit(f"expected the droplet to sit below the thermometer, got shift {shift}")

    out = pixels * (1 - erase[..., None]) + drop_bg * erase[..., None]
    moved_alpha = np.zeros_like(alpha)
    moved_pixels = np.zeros_like(pixels)
    moved_alpha[:shift] = alpha[-shift:]
    moved_pixels[:shift] = pixels[-shift:]
    out = out * (1 - moved_alpha[..., None]) + moved_pixels * moved_alpha[..., None]
    return Image.fromarray(out.clip(0, 255).astype("uint8")).convert("RGBA")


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
    aligned = align_droplet(source)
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
