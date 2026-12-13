#!/usr/bin/env python3
"""Renders the ONE Echo app icon (1024x1024) with no external assets.

Draws at 3x and downscales with LANCZOS so every edge lands antialiased.
Usage: python scripts/make_icon.py
"""
from __future__ import annotations

import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

SS = 3                      # supersample factor
SIZE = 1024 * SS
OUT = Path(__file__).resolve().parent.parent / "ONEECHO/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

BG = (7, 10, 9)
MINT = (47, 230, 168)
CYAN = (95, 216, 255)


def lerp(a: tuple[int, int, int], b: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    t = max(0.0, min(1.0, t))
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))  # type: ignore[return-value]


def stroke_arc(
    draw: ImageDraw.ImageDraw,
    center: tuple[float, float],
    radius: float,
    start_deg: float,
    end_deg: float,
    width: float,
    paint,
) -> None:
    """Stamps circles along an arc so the stroke has round caps."""
    steps = max(24, int(abs(end_deg - start_deg) * 1.6))
    for i in range(steps + 1):
        t = i / steps
        angle = math.radians(start_deg + (end_deg - start_deg) * t)
        x = center[0] + math.cos(angle) * radius
        y = center[1] + math.sin(angle) * radius
        r = width / 2
        draw.ellipse((x - r, y - r, x + r, y + r), fill=paint(t))


def main() -> None:
    canvas = Image.new("RGB", (SIZE, SIZE), BG)

    # Soft mint glow behind the mark.
    glow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(glow)
    gdraw.ellipse(
        (SIZE * 0.24, -SIZE * 0.18, SIZE * 0.96, SIZE * 0.56),
        fill=(*MINT, 46),
    )
    glow = glow.filter(ImageFilter.GaussianBlur(SIZE * 0.13))
    canvas = Image.alpha_composite(canvas.convert("RGBA"), glow)

    layer = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    c = (SIZE / 2, SIZE / 2)

    # Echo arcs, two per side, fading outward.
    arcs = [
        (0.168, 0.050, 255, -52, 52),
        (0.168, 0.050, 255, 128, 232),
        (0.258, 0.041, 190, -44, 44),
        (0.258, 0.041, 190, 136, 224),
    ]
    for radius_f, width_f, alpha, a0, a1 in arcs:
        stroke_arc(
            draw,
            c,
            radius_f * SIZE,
            a0,
            a1,
            width_f * SIZE,
            lambda t, alpha=alpha, a0=a0: (
                lambda col: (*col, alpha)
            )(lerp(MINT, CYAN, 0.15 + 0.55 * t)),
        )

    # Central waveform bar: the "1" of ONE, and the needle of a meter.
    bar_w = 0.074 * SIZE
    bar_h = 0.360 * SIZE
    top = c[1] - bar_h / 2
    x0, x1 = c[0] - bar_w / 2, c[0] + bar_w / 2

    gradient = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(gradient)
    for y in range(int(top), int(top + bar_h) + 1):
        t = (y - top) / bar_h
        gdraw.line([(x0, y), (x1, y)], fill=(*lerp(MINT, CYAN, t), 255))

    bar_mask = Image.new("L", (SIZE, SIZE), 0)
    ImageDraw.Draw(bar_mask).rounded_rectangle(
        (x0, top, x1, top + bar_h), radius=bar_w / 2, fill=255
    )
    layer.paste(gradient, (0, 0), bar_mask)

    canvas = Image.alpha_composite(canvas, layer)
    icon = canvas.convert("RGB").resize((1024, 1024), Image.LANCZOS)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    icon.save(OUT, "PNG", optimize=True)
    print(f"wrote {OUT}")


if __name__ == "__main__":
    main()
