#!/usr/bin/env python3
"""Generate Android launcher mipmap icons and embedded in-game RGBA logo from assets/logo.png."""
import os
import math
from PIL import Image

SRC = "assets/logo.png"
MIPMAPS = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}


def apply_squircle_alpha(im: Image.Image) -> Image.Image:
    """Turn pure-white outer corner background transparent using a smooth superellipse mask."""
    im = im.convert("RGBA")
    w, h = im.size
    px = im.load()
    cx, cy = (w - 1) / 2.0, (h - 1) / 2.0
    rx, ry = w * 0.495, h * 0.495
    # The logo has a rounded-square app icon frame; clear outer white corners smoothly.
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            nx = abs(x - cx) / rx
            ny = abs(y - cy) / ry
            # Superellipse exponent n=5 matches iOS/Android squircle icon curve closely
            d = (nx ** 5.0 + ny ** 5.0) ** (1.0 / 5.0)
            if d > 0.995:
                px[x, y] = (r, g, b, 0)
            elif d > 0.965 and r > 235 and g > 235 and b > 235:
                alpha = int(max(0, min(255, (0.995 - d) / 0.03 * 255)))
                px[x, y] = (r, g, b, alpha)
    return im


def main():
    base = apply_squircle_alpha(Image.open(SRC))

    # 1. Android mipmaps
    for folder, size in MIPMAPS.items():
        out_dir = os.path.join("android", "res", folder)
        os.makedirs(out_dir, exist_ok=True)
        resized = base.resize((size, size), Image.Resampling.LANCZOS)
        resized.save(os.path.join(out_dir, "ic_launcher.png"), optimize=True)
        resized.save(os.path.join(out_dir, "ic_launcher_round.png"), optimize=True)

    # 2. Web favicon / badge
    os.makedirs("web", exist_ok=True)
    base.resize((256, 256), Image.Resampling.LANCZOS).save("web/logo.png", optimize=True)

    # 3. Embedded 128x128 RGBA raw bytes for zero-dependency OpenGL ES 2.0 / WebGL texture upload
    os.makedirs("src/core", exist_ok=True)
    logo128 = base.resize((128, 128), Image.Resampling.LANCZOS)
    raw = logo128.tobytes("raw", "RGBA")
    assert len(raw) == 128 * 128 * 4
    with open("src/core/logo_128.rgba", "wb") as f:
        f.write(raw)

    print(f"Generated mipmaps ({len(MIPMAPS)} densities), web/logo.png, and src/core/logo_128.rgba ({len(raw)} bytes).")


if __name__ == "__main__":
    main()
