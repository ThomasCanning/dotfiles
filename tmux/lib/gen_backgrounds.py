#!/usr/bin/env python3
"""Procedural PNG background generator for dotfiles/tmux themes (stdlib-only)."""

import math
import os
import random
import struct
import sys
import zlib

# 4x4 Bayer threshold matrix scaled to [-0.5, 0.5] to prevent 8-bit gradient banding.
_BAYER4 = [
    [((v / 16.0) - 0.5) for v in row]
    for row in (
        (0, 8, 2, 10),
        (12, 4, 14, 6),
        (3, 11, 1, 9),
        (15, 7, 13, 5),
    )
]


def _png_chunk(tag, data):
    return (
        struct.pack(">I", len(data))
        + tag
        + data
        + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    )


def write_png(path, width, height, rows):
    raw = bytearray()
    for row in rows:
        raw.append(0)  # Filter type 0 (None)
        raw.extend(row)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    compressed = zlib.compress(bytes(raw), level=6)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", compressed)
        + _png_chunk(b"IEND", b"")
    )
    tmp = f"{path}.tmp.{os.getpid()}"
    with open(tmp, "wb") as fh:
        fh.write(png)
    os.replace(tmp, path)


def _clamp_byte(val):
    v = int(val + 0.5)
    if v < 0:
        return 0
    if v > 255:
        return 255
    return v


def _radial_falloff(dx, dy, rx, ry):
    d2 = (dx / rx) ** 2 + (dy / ry) ** 2
    if d2 >= 1.0:
        return 0.0
    t = 1.0 - d2
    return t * t


def gen_dusk_atelier(path):
    """Warm espresso-charcoal mesh gradient with terracotta dusk glow and fine film grain."""
    w, h = 480, 270
    rng = random.Random(101)
    rows = []
    base = (27.0, 20.0, 22.0)  # #1b1416
    for y in range(h):
        ny = y / (h - 1)
        b_row = _BAYER4[y & 3]
        row = bytearray(w * 3)
        idx = 0
        for x in range(w):
            nx = x / (w - 1)
            # Bottom-right golden terracotta glow
            g1 = _radial_falloff(nx - 0.88, ny - 0.90, 0.85, 0.82)
            # Top-left smoky plum shadow bloom
            g2 = _radial_falloff(nx - 0.12, ny - 0.10, 0.78, 0.72)
            # Subtle warm amber horizon whisper on the far right edge
            g3 = _radial_falloff(nx - 1.0, ny - 0.48, 0.55, 0.60)
            grain = (rng.random() - 0.5) * 3.8 + b_row[x & 3]
            r = base[0] + g1 * 34.0 + g2 * 14.0 + g3 * 16.0 + grain
            g = base[1] + g1 * 14.0 + g2 * 4.0 + g3 * 10.0 + grain
            b = base[2] + g1 * 7.0 + g2 * 22.0 + g3 * 2.0 + grain
            row[idx] = _clamp_byte(r)
            row[idx + 1] = _clamp_byte(g)
            row[idx + 2] = _clamp_byte(b)
            idx += 3
        rows.append(row)
    write_png(path, w, h, rows)


def gen_aurora_glass(path):
    """Deep polar midnight with sweeping teal-to-violet northern aurora ribbons."""
    w, h = 480, 270
    rows = []
    base = (11.0, 17.0, 28.0)  # #0b111c
    for y in range(h):
        ny = y / (h - 1)
        b_row = _BAYER4[y & 3]
        row = bytearray(w * 3)
        idx = 0
        for x in range(w):
            nx = x / (w - 1)
            # Flowing diagonal aurora curtain across upper half
            wave = 0.24 + 0.12 * math.sin(nx * 4.6 + 0.5) + 0.06 * math.cos(nx * 2.3)
            band = math.exp(-((ny - wave) / 0.23) ** 2)
            teal_w = band * max(0.0, 1.0 - nx * 1.15)
            violet_w = band * max(0.0, nx * 1.15 - 0.15)
            # Soft bottom-left deep fjord teal ambient lift
            low = _radial_falloff(nx - 0.20, ny - 0.95, 0.75, 0.55)
            # Soft top-right rose-violet wisp
            rose = _radial_falloff(nx - 0.88, ny - 0.16, 0.55, 0.50)
            d = b_row[x & 3]
            r = base[0] + teal_w * 8.0 + violet_w * 28.0 + low * 4.0 + rose * 26.0 + d
            g = base[1] + teal_w * 36.0 + violet_w * 12.0 + low * 18.0 + rose * 6.0 + d
            b = base[2] + teal_w * 38.0 + violet_w * 46.0 + low * 22.0 + rose * 32.0 + d
            row[idx] = _clamp_byte(r)
            row[idx + 1] = _clamp_byte(g)
            row[idx + 2] = _clamp_byte(b)
            idx += 3
        rows.append(row)
    write_png(path, w, h, rows)


def gen_risograph(path):
    """Seamlessly tileable warm cream archival paper stock with organic fiber grain."""
    size = 256
    rng = random.Random(203)
    # Build a smooth seamless low-frequency paper mottle field from periodic sine harmonics.
    two_pi = 2.0 * math.pi
    base = (244.0, 237.0, 225.0)  # #f4ede1
    rows = []
    for y in range(size):
        ty = two_pi * y / size
        row = bytearray(size * 3)
        idx = 0
        for x in range(size):
            tx = two_pi * x / size
            mottle = (
                math.sin(tx + ty * 2.0) * 1.2
                + math.cos(tx * 2.0 - ty) * 1.0
                + math.sin(tx * 3.0 + ty * 3.0) * 0.7
                + math.cos(tx * 5.0 - ty * 2.0) * 0.45
            )
            # Micro cotton tooth + rare subtle organic pulp flecks
            tooth = (rng.random() - 0.5) * 4.8
            fleck = -7.0 if rng.random() < 0.0025 else 0.0
            delta = mottle + tooth + fleck
            row[idx] = _clamp_byte(base[0] + delta)
            row[idx + 1] = _clamp_byte(base[1] + delta * 0.96)
            row[idx + 2] = _clamp_byte(base[2] + delta * 0.90)
            idx += 3
        rows.append(row)
    write_png(path, size, size, rows)


def gen_outrun_grid(path):
    """Deep ultraviolet night fading to a low synthwave horizon with subtle perspective grid."""
    w, h = 480, 270
    horizon_y = 0.73
    rows = []
    base = (16.0, 10.0, 31.0)  # #100a1f
    for y in range(h):
        ny = y / (h - 1)
        b_row = _BAYER4[y & 3]
        row = bytearray(w * 3)
        idx = 0
        # Soft horizontal horizon glow centered near ny = horizon_y
        h_glow = math.exp(-((ny - horizon_y) / 0.14) ** 2)
        below = ny > horizon_y
        # Perspective horizontal grid lines below the horizon
        h_line = 0.0
        if below:
            depth = (ny - horizon_y) / (1.0 - horizon_y)
            z = 1.0 / (depth + 0.09)
            frac = abs((z * 0.75) - round(z * 0.75))
            if frac < 0.045:
                h_line = (1.0 - frac / 0.045) * min(1.0, depth * 3.5)
        for x in range(w):
            nx = x / (w - 1)
            # Subtle sunset warmth centered horizontally along the horizon
            cx = abs(nx - 0.5)
            sun_glow = h_glow * math.exp(-((cx / 0.42) ** 2))
            v_line = 0.0
            if below:
                depth = (ny - horizon_y) / (1.0 - horizon_y)
                proj = (nx - 0.5) / (depth + 0.18)
                v_frac = abs((proj * 3.2) - round(proj * 3.2))
                if v_frac < 0.055:
                    v_line = (1.0 - v_frac / 0.055) * min(1.0, depth * 3.0)
            grid = max(h_line, v_line) * 0.55
            # Deep violet upper corner wash
            top_v = _radial_falloff(nx - 0.18, ny - 0.12, 0.72, 0.55)
            d = b_row[x & 3]
            r = base[0] + h_glow * 24.0 + sun_glow * 20.0 + top_v * 14.0 + grid * 42.0 + d
            g = base[1] + h_glow * 4.0 + sun_glow * 9.0 + top_v * 4.0 + grid * 16.0 + d
            b = base[2] + h_glow * 28.0 + sun_glow * 4.0 + top_v * 26.0 + grid * 52.0 + d
            row[idx] = _clamp_byte(r)
            row[idx + 1] = _clamp_byte(g)
            row[idx + 2] = _clamp_byte(b)
            idx += 3
        rows.append(row)
    write_png(path, w, h, rows)


def gen_blueprint(path):
    """Seamlessly tileable architectural Prussian-blue cyanotype drafting grid."""
    size = 256
    two_pi = 2.0 * math.pi
    base = (13.0, 29.0, 51.0)  # #0d1d33
    rows = []
    for y in range(size):
        ty = two_pi * y / size
        y_major = (y % 128) == 0
        y_minor = (y % 32) == 0
        y_near_major = min(y % 128, 128 - (y % 128)) <= 4
        row = bytearray(size * 3)
        idx = 0
        for x in range(size):
            tx = two_pi * x / size
            x_major = (x % 128) == 0
            x_minor = (x % 32) == 0
            x_near_major = min(x % 128, 128 - (x % 128)) <= 4
            # Very subtle cyanotype paper wash variation
            wash = (math.sin(tx + ty) + math.cos(tx * 2.0 - ty)) * 1.3
            lift = 0.0
            if (x_major and y_near_major) or (y_major and x_near_major):
                lift = 15.0  # Crosshair tick at major intersections
            elif x_major or y_major:
                lift = 8.0
            elif x_minor or y_minor:
                lift = 4.0
            r = base[0] + wash * 0.5 + lift * 0.45
            g = base[1] + wash * 0.9 + lift * 0.95
            b = base[2] + wash * 1.2 + lift * 1.45
            row[idx] = _clamp_byte(r)
            row[idx + 1] = _clamp_byte(g)
            row[idx + 2] = _clamp_byte(b)
            idx += 3
        rows.append(row)
    write_png(path, size, size, rows)


def gen_jade_mist(path):
    """Deep pine-obsidian canvas with filtered jade canopy glow and warm amber mist."""
    w, h = 480, 270
    rng = random.Random(307)
    rows = []
    base = (11.0, 23.0, 19.0)  # #0b1713
    for y in range(h):
        ny = y / (h - 1)
        b_row = _BAYER4[y & 3]
        row = bytearray(w * 3)
        idx = 0
        for x in range(w):
            nx = x / (w - 1)
            # Soft emerald-jade canopy glow from upper-left
            canopy = _radial_falloff(nx - 0.16, ny - 0.12, 0.85, 0.78)
            # Subtle misty teal drift center-right
            mist = _radial_falloff(nx - 0.78, ny - 0.35, 0.65, 0.65)
            # Faint golden dappled warmth at bottom-right
            warm = _radial_falloff(nx - 0.90, ny - 0.92, 0.70, 0.62)
            grain = (rng.random() - 0.5) * 2.4 + b_row[x & 3]
            r = base[0] + canopy * 7.0 + mist * 5.0 + warm * 24.0 + grain
            g = base[1] + canopy * 34.0 + mist * 22.0 + warm * 18.0 + grain
            b = base[2] + canopy * 24.0 + mist * 26.0 + warm * 3.0 + grain
            row[idx] = _clamp_byte(r)
            row[idx + 1] = _clamp_byte(g)
            row[idx + 2] = _clamp_byte(b)
            idx += 3
        rows.append(row)
    write_png(path, w, h, rows)


def gen_nebula_drift(path):
    """Deep velvet cosmos with dual violet/rose nebula blooms and sparse faint starlight."""
    w, h = 480, 270
    rng = random.Random(409)
    # Place a handful of ultra-subtle pinpoint stars away from the middle reading band.
    stars = {}
    for _ in range(28):
        sx = rng.randrange(14, w - 14)
        sy = rng.randrange(12, h - 12)
        # Keep the central coding area sparser so stars feel atmospheric, never noisy
        if 0.28 < (sx / w) < 0.72 and 0.25 < (sy / h) < 0.75 and rng.random() < 0.7:
            continue
        bright = rng.uniform(22.0, 44.0)
        tint = rng.choice(((1.0, 0.96, 0.85), (0.85, 0.92, 1.0), (1.0, 0.85, 0.95)))
        stars[(sx, sy)] = (bright * tint[0], bright * tint[1], bright * tint[2])

    rows = []
    base = (11.0, 10.0, 24.0)  # #0b0a18
    for y in range(h):
        ny = y / (h - 1)
        b_row = _BAYER4[y & 3]
        row = bytearray(w * 3)
        idx = 0
        for x in range(w):
            nx = x / (w - 1)
            # Upper-left violet-indigo nebula cloud
            n1 = _radial_falloff(nx - 0.16, ny - 0.18, 0.78, 0.70)
            # Lower-right cosmic rose nebula cloud
            n2 = _radial_falloff(nx - 0.84, ny - 0.84, 0.76, 0.70)
            # Distant teal pulsar wisp on upper-right
            n3 = _radial_falloff(nx - 0.86, ny - 0.16, 0.54, 0.50)
            # Gentle swirling organic modulation across the nebula clouds
            swirl = 0.85 + 0.15 * math.sin(nx * 5.2 + ny * 3.8)
            d = b_row[x & 3]
            r = base[0] + (n1 * 24.0 + n2 * 36.0 + n3 * 4.0) * swirl + d
            g = base[1] + (n1 * 11.0 + n2 * 10.0 + n3 * 24.0) * swirl + d
            b = base[2] + (n1 * 48.0 + n2 * 30.0 + n3 * 36.0) * swirl + d
            st = stars.get((x, y))
            if st is not None:
                r += st[0]
                g += st[1]
                b += st[2]
            row[idx] = _clamp_byte(r)
            row[idx + 1] = _clamp_byte(g)
            row[idx + 2] = _clamp_byte(b)
            idx += 3
        rows.append(row)
    write_png(path, w, h, rows)


def gen_tokyo_night(path):
    """Whisper-soft nocturnal indigo corner glow and gentle edge vignette over #1a1b26."""
    w, h = 480, 270
    rows = []
    base = (26.0, 27.0, 38.0)  # #1a1b26
    for y in range(h):
        ny = y / (h - 1)
        b_row = _BAYER4[y & 3]
        row = bytearray(w * 3)
        idx = 0
        for x in range(w):
            nx = x / (w - 1)
            # Subtle sapphire glow upper-left, faint violet haze bottom-right
            sap = _radial_falloff(nx - 0.14, ny - 0.12, 0.85, 0.78)
            vio = _radial_falloff(nx - 0.88, ny - 0.88, 0.80, 0.75)
            # Soft vignette deepening outer edges slightly
            edge = ((nx - 0.5) * 2.0) ** 2 + ((ny - 0.5) * 2.0) ** 2
            vig = max(0.0, edge - 0.65) * 3.5
            d = b_row[x & 3]
            r = base[0] + sap * 4.0 + vio * 9.0 - vig + d
            g = base[1] + sap * 7.0 + vio * 4.0 - vig + d
            b = base[2] + sap * 15.0 + vio * 13.0 - vig + d
            row[idx] = _clamp_byte(r)
            row[idx + 1] = _clamp_byte(g)
            row[idx + 2] = _clamp_byte(b)
            idx += 3
        rows.append(row)
    write_png(path, w, h, rows)


def gen_abyssal(path):
    """Calm vertical pelagic depth gradient: faint surface teal drifting into deep trench slate."""
    w, h = 480, 270
    rows = []
    base = (11.0, 22.0, 28.0)  # #0b161c
    for y in range(h):
        ny = y / (h - 1)
        b_row = _BAYER4[y & 3]
        # Smooth cubic fade from faint upper-water light to deep floor
        top_light = (1.0 - ny) ** 2.2
        deep_floor = ny ** 1.8
        row = bytearray(w * 3)
        idx = 0
        for x in range(w):
            nx = x / (w - 1)
            # Gentle horizontal centering of overhead surface light
            horiz = 0.7 + 0.3 * math.cos((nx - 0.5) * math.pi)
            lift = top_light * horiz
            d = b_row[x & 3]
            r = base[0] + lift * 3.0 - deep_floor * 3.0 + d
            g = base[1] + lift * 13.0 - deep_floor * 5.0 + d
            b = base[2] + lift * 15.0 - deep_floor * 6.0 + d
            row[idx] = _clamp_byte(r)
            row[idx + 1] = _clamp_byte(g)
            row[idx + 2] = _clamp_byte(b)
            idx += 3
        rows.append(row)
    write_png(path, w, h, rows)


GENERATORS = {
    "dusk-atelier": gen_dusk_atelier,
    "aurora-glass": gen_aurora_glass,
    "risograph": gen_risograph,
    "outrun-grid": gen_outrun_grid,
    "blueprint": gen_blueprint,
    "jade-mist": gen_jade_mist,
    "nebula-drift": gen_nebula_drift,
    "tokyo-night": gen_tokyo_night,
    "abyssal": gen_abyssal,
}


def main():
    out_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "backgrounds"
    )
    os.makedirs(out_dir, exist_ok=True)
    for slug, fn in GENERATORS.items():
        fn(os.path.join(out_dir, f"{slug}.png"))


if __name__ == "__main__":
    main()
