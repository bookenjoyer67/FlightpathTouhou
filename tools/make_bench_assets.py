#!/usr/bin/env python3
"""Generate the procedural textures used by the Flightpath Touhou benchmark.

Everything here is original procedural art (no game assets). Run from anywhere:

    python3 tools/make_bench_assets.py

Outputs TGA files into ../tex next to this script.
"""
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
OUT = HERE.parent / "tex"
OUT.mkdir(parents=True, exist_ok=True)

PALETTE = [
    (255, 72, 72),
    (90, 170, 255),
    (255, 210, 70),
    (110, 255, 150),
    (220, 120, 255),
    (90, 240, 255),
    (255, 140, 60),
    (255, 255, 255),
]


def make_atlas() -> None:
    """8x8 atlas of 64px glowing orbs. 512x512, 32-bit RGBA TGA."""
    cell_px = 64
    ss = 4
    size = cell_px * ss
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    centre = (size - 1) / 2.0
    dx, dy = (xx - centre) / ss, (yy - centre) / ss
    r = np.sqrt(dx * dx + dy * dy)
    theta = np.arctan2(dy, dx)
    atlas = Image.new("RGBA", (512, 512), (0, 0, 0, 0))

    for row in range(8):
        for col in range(8):
            base = np.array(PALETTE[(row + col * 3) % len(PALETTE)], dtype=np.float32)
            variant = row // 2  # four orb shapes, each row pair shares a shape
            if variant == 0:
                core_r, glow_r, core_a = 8.5, 25.0, 1.0
            elif variant == 1:
                core_r, glow_r, core_a = 6.0, 27.0, 0.95
            elif variant == 2:
                core_r, glow_r, core_a = 10.5, 23.0, 1.0
            else:
                core_r, glow_r, core_a = 7.0, 29.0, 0.9

            core = np.clip((core_r + 1.2 - r) / 2.0, 0, 1)
            glow = np.exp(-((r / glow_r) ** 2) * 2.2) * 0.72
            if variant == 2:
                petals = 0.80 + 0.20 * np.cos(theta * 6.0) ** 2
                glow *= petals * np.clip((glow_r - r) / 7.0, 0, 1)
            elif variant == 3:
                rays = 0.78 + 0.22 * np.cos(theta * 4.0) ** 2
                glow *= rays * np.clip((glow_r - r) / 8.0, 0, 1)
            else:
                glow *= np.clip((glow_r - r) / 6.0, 0, 1)

            alpha = np.clip(np.maximum(core * core_a, glow), 0, 1)
            t = np.clip((r - core_r * 0.25) / (core_r * 1.1), 0, 1)
            t = t * t * (3 - 2 * t)
            white = np.array([255.0, 255.0, 255.0], dtype=np.float32)
            colour = white[None, None, :] * (1 - t[..., None]) + base[None, None, :] * t[..., None]
            edge = np.clip(1.0 - 0.30 * np.clip((r - core_r) / max(1.0, glow_r - core_r), 0, 1), 0, 1)
            colour *= edge[..., None]
            # Keep RGB black where alpha vanishes. Additive blending then stays
            # black even on implementations that do not weight by alpha.
            colour *= np.clip(alpha * 16.0, 0, 1)[..., None]

            cell = np.zeros((size, size, 4), dtype=np.uint8)
            cell[..., :3] = np.clip(colour, 0, 255).astype(np.uint8)
            cell[..., 3] = np.clip(alpha * 255.0, 0, 255).astype(np.uint8)
            im = Image.fromarray(cell, "RGBA").resize((cell_px, cell_px), Image.Resampling.LANCZOS)
            atlas.paste(im, (col * cell_px, row * cell_px))

    atlas.save(OUT / "atlas.tga", compression=None)


def make_backdrop() -> None:
    """Opaque night-lake gradient, 256x256 RGBA TGA."""
    w = h = 256
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    yn, xn = y / (h - 1), x / (w - 1)
    top = np.array([12, 18, 46], dtype=np.float32)
    bottom = np.array([26, 38, 72], dtype=np.float32)
    base = top[None, None, :] * (1 - yn[..., None]) + bottom[None, None, :] * yn[..., None]

    glow = np.exp(-((yn - 0.52) / 0.16) ** 2) * (0.55 + 0.45 * np.cos((xn - 0.5) * np.pi) ** 2)
    base += glow[..., None] * np.array([68, 26, 50], dtype=np.float32)

    vx = (xn - 0.5) * 2
    vy = (yn - 0.5) * 2
    base *= np.clip(1.0 - 0.38 * (vx * vx + vy * vy), 0, 1)[..., None]

    rng = np.random.default_rng(6)
    for _ in range(34):
        row = int(rng.uniform(0.52, 0.96) * (h - 1))
        col = int(rng.uniform(0.0, 1.0) * (w - 1))
        length = int(rng.uniform(10, 55))
        strength = rng.uniform(0.03, 0.10)
        xs = np.arange(max(0, col - length // 2), min(w, col + length // 2))
        fall = np.clip(1 - np.abs((xs - col) / max(1, length / 2)), 0, 1)
        base[row, xs] += fall[:, None] * np.array([90, 100, 150], dtype=np.float32) * strength

    # Save as 32-bit RGBA with opaque alpha, matching the format of every other
    # texture in the addon (the TGA layout known to work in the target client).
    rgb = np.clip(base, 0, 255).astype(np.uint8)
    rgba = np.dstack([rgb, np.full((h, w), 255, dtype=np.uint8)])
    Image.fromarray(rgba, "RGBA").save(OUT / "backdrop.tga", compression=None)


def make_pattern() -> None:
    """Tileable soft mist, 256x256 RGBA TGA. Used by moving background quads."""
    p = 128
    y, x = np.mgrid[0:p, 0:p].astype(np.float32)
    u, v = x / p * 2 * np.pi, y / p * 2 * np.pi
    wave = (
        np.sin(3 * u + np.sin(2 * v))
        + np.sin(4 * v + np.sin(3 * u + 1.7))
        + np.sin(2 * u - 3 * v + 0.5)
    ) / 3.0
    wave = np.clip((wave + 0.25) / 1.25, 0, 1)
    c1 = np.array([24, 46, 72], dtype=np.float32)
    c2 = np.array([86, 96, 150], dtype=np.float32)
    pat = c1[None, None, :] * (1 - wave[..., None]) + c2[None, None, :] * wave[..., None]
    alpha = 0.16 + 0.46 * wave**1.4
    cell = np.zeros((p, p, 4), dtype=np.uint8)
    cell[..., :3] = np.clip(pat, 0, 255).astype(np.uint8)
    cell[..., 3] = np.clip(alpha * 255.0, 0, 255).astype(np.uint8)
    Image.fromarray(cell, "RGBA").resize((256, 256), Image.Resampling.BICUBIC).save(
        OUT / "pattern.tga", compression=None
    )


def make_icon() -> None:
    """64x64 red-moon icon, RGBA TGA."""
    s = 256
    y, x = np.mgrid[0:s, 0:s].astype(np.float32)
    dx, dy = (x - s / 2 + 0.5) / (s / 2), (y - s / 2 + 0.5) / (s / 2)
    r = np.sqrt(dx * dx + dy * dy)
    alpha = np.clip((0.96 - r) / 0.05, 0, 1)
    core = np.clip((0.57 - r) / 0.03, 0, 1)
    colour = np.array([150, 26, 38], dtype=np.float32)[None, None, :] * np.ones((s, s, 1), dtype=np.float32)
    white = np.array([255, 214, 196], dtype=np.float32)
    colour = colour * (1 - core[..., None]) + white[None, None, :] * core[..., None]
    crescent = np.clip((0.52 - np.sqrt((dx + 0.15) ** 2 + (dy + 0.12) ** 2)) / 0.05, 0, 1)
    colour += crescent[..., None] * np.array([60, 24, 28], dtype=np.float32)
    icon = np.zeros((s, s, 4), dtype=np.uint8)
    icon[..., :3] = np.clip(colour, 0, 255).astype(np.uint8)
    icon[..., 3] = np.clip(alpha * 255, 0, 255).astype(np.uint8)
    Image.fromarray(icon, "RGBA").resize((64, 64), Image.Resampling.LANCZOS).save(
        OUT / "icon.tga", compression=None
    )


if __name__ == "__main__":
    make_atlas()
    make_backdrop()
    make_pattern()
    make_icon()
    for name in ("atlas", "backdrop", "pattern", "icon"):
        path = OUT / f"{name}.tga"
        with path.open("rb") as f:
            header = f.read(18)
        bpp = int.from_bytes(header[16:17], "little")
        im = Image.open(path)
        print(f"{path.name}: {im.size[0]}x{im.size[1]} {im.mode} {bpp}-bit {path.stat().st_size} bytes")
