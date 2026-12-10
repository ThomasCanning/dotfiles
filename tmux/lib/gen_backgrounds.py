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


def gen_space(path):
    """Deep ultraviolet cosmos with a very faint galaxy band, distant stars, and hyperspace streaks."""
    w, h = 960, 540
    rng = random.Random(521)
    n_pix = w * h
    r_buf = [0.0] * n_pix
    g_buf = [0.0] * n_pix
    b_buf = [0.0] * n_pix

    base_r, base_g, base_b = 16.0, 10.0, 31.0  # #100a1f
    cx, cy = 0.50, 0.48
    # Unit direction along diagonal galaxy band (lower-left to upper-right)
    band_angle = -0.52
    cos_a = math.cos(band_angle)
    sin_a = math.sin(band_angle)
    aspect = w / h

    # Layer 1: deep space canvas + faint meandering galactic band + off-center core
    inv_w = 1.0 / (w - 1)
    inv_h = 1.0 / (h - 1)
    for y in range(h):
        ny = y * inv_h
        row_off = y * w
        dy_c = ny - cy
        for x in range(w):
            nx = x * inv_w
            dx_c = (nx - cx) * aspect
            # Gentle dark calm zone around center so code stays effortless to read
            dist_c = math.hypot(dx_c, dy_c)
            center_dip = math.exp(-((dist_c / 0.42) ** 2)) * 3.5

            # Coordinates rotated into the diagonal galaxy band frame
            px = nx - 0.52
            py = ny - 0.48
            along = px * cos_a + py * sin_a
            perp = -px * sin_a + py * cos_a
            # Subtle organic drift of the galactic spine
            meander = 0.032 * math.sin(along * 6.5 + 0.7) + 0.018 * math.cos(along * 11.0 - 0.4)
            dp = perp - meander

            # Soft outer violet halo and narrower core ribbon, split by a delicate dust rift
            outer_band = math.exp(-((dp / 0.25) ** 2))
            inner_band = math.exp(-((dp / 0.10) ** 2))
            rift = 1.0 - 0.34 * math.exp(-(((dp - 0.014) / 0.032) ** 2))
            clump = 0.80 + 0.20 * math.sin(along * 9.5 + dp * 14.0) * math.cos(along * 5.0 - dp * 9.0)
            band = (outer_band * 0.55 + inner_band * 0.45) * rift * clump

            # Faint off-center galactic core bloom (upper-right along band) and cool cyan wisp (lower-left)
            core = _radial_falloff(nx - 0.67, ny - 0.35, 0.36, 0.30)
            cyan_wisp = _radial_falloff(nx - 0.24, ny - 0.68, 0.42, 0.34)
            outer_violet = _radial_falloff(nx - 0.14, ny - 0.18, 0.58, 0.52)

            idx = row_off + x
            r_buf[idx] = base_r - center_dip + band * 13.0 + core * 16.0 + cyan_wisp * 2.0 + outer_violet * 9.0
            g_buf[idx] = base_g - center_dip * 0.6 + band * 7.0 + core * 6.0 + cyan_wisp * 13.0 + outer_violet * 3.0
            b_buf[idx] = base_b - center_dip * 1.2 + band * 24.0 + core * 18.0 + cyan_wisp * 19.0 + outer_violet * 17.0

    def add_pixel(px_i, py_i, dr, dg, db, weight):
        if 0 <= px_i < w and 0 <= py_i < h and weight > 0.0:
            i = py_i * w + px_i
            r_buf[i] += dr * weight
            g_buf[i] += dg * weight
            b_buf[i] += db * weight

    def draw_star(sx, sy, br, bg, bb, radius):
        ix = int(sx)
        iy = int(sy)
        span = int(math.ceil(radius + 1.0))
        inv_r2 = 1.0 / (radius * radius)
        for oy in range(-span, span + 1):
            py_i = iy + oy
            if not (0 <= py_i < h):
                continue
            dy = py_i - sy
            for ox in range(-span, span + 1):
                px_i = ix + ox
                if not (0 <= px_i < w):
                    continue
                dx = px_i - sx
                d2 = dx * dx + dy * dy
                if d2 < (radius + 1.2) ** 2:
                    w_val = math.exp(-d2 * inv_r2 * 1.8)
                    i = py_i * w + px_i
                    r_buf[i] += br * w_val
                    g_buf[i] += bg * w_val
                    b_buf[i] += bb * w_val

    def draw_glint(sx, sy, br, bg, bb, arm):
        # Delicate 4-point diffraction cross for a few distant hero stars
        draw_star(sx, sy, br, bg, bb, 1.15)
        for d in range(1, arm + 1):
            falloff = math.exp(-((d / (arm * 0.55)) ** 2)) * 0.42
            ix = int(round(sx))
            iy = int(round(sy))
            add_pixel(ix + d, iy, br, bg, bb, falloff)
            add_pixel(ix - d, iy, br, bg, bb, falloff)
            add_pixel(ix, iy + d, br, bg, bb, falloff)
            add_pixel(ix, iy - d, br, bg, bb, falloff)

    star_tints = (
        (0.84, 0.90, 1.00),  # cool starlight white-blue
        (0.84, 0.90, 1.00),
        (0.84, 0.90, 1.00),
        (0.50, 0.94, 1.00),  # faint cyan-ice
        (0.50, 0.94, 1.00),
        (0.78, 0.64, 1.00),  # soft lavender-violet
        (1.00, 0.58, 0.84),  # pale synth rose
        (1.00, 0.88, 0.68),  # distant warm gold
    )

    # Layer 2: distant faint starfield (denser along the galaxy band, calmer in center)
    for _ in range(340):
        # Half the stars hug the galaxy band, half scatter across deep space
        if rng.random() < 0.54:
            along = rng.uniform(-0.74, 0.74)
            perp = rng.gauss(0.0, 0.13)
            nx = 0.52 + along * cos_a - perp * sin_a
            ny = 0.48 + along * sin_a + perp * cos_a
            if not (0.01 < nx < 0.99 and 0.01 < ny < 0.99):
                continue
        else:
            nx = rng.uniform(0.01, 0.99)
            ny = rng.uniform(0.01, 0.99)

        # Keep the center reading zone quieter
        dist_c = math.hypot((nx - cx) * aspect, ny - cy)
        if dist_c < 0.32 and rng.random() < 0.65:
            continue

        tint = rng.choice(star_tints)
        bright = rng.uniform(16.0, 52.0) * (0.62 if dist_c < 0.38 else 1.0)
        rad = rng.uniform(0.65, 1.05) if bright < 38.0 else rng.uniform(1.0, 1.35)
        draw_star(nx * (w - 1), ny * (h - 1), bright * tint[0], bright * tint[1], bright * tint[2], rad)

    # A few subtle hero stars along the outer edges of the galaxy band
    for hx_n, hy_n, tint, bright, arm in (
        (0.19, 0.74, (0.55, 0.95, 1.00), 62.0, 5),
        (0.76, 0.25, (0.94, 0.84, 1.00), 64.0, 5),
        (0.86, 0.68, (1.00, 0.68, 0.88), 52.0, 4),
        (0.14, 0.22, (0.86, 0.92, 1.00), 54.0, 4),
        (0.63, 0.37, (1.00, 0.90, 0.72), 48.0, 4),
    ):
        draw_glint(hx_n * (w - 1), hy_n * (h - 1), bright * tint[0], bright * tint[1], bright * tint[2], arm)

    # Layer 3: very faint radial hyperspace starlight streaks accelerating outward from vanishing point
    vp_x = cx * (w - 1)
    vp_y = cy * (h - 1)
    max_r = math.hypot(w * 0.54, h * 0.54)

    n_streaks = 215
    for k in range(n_streaks):
        # Stratified angles with jitter so streaks frame all edges evenly without clumping
        angle = (2.0 * math.pi * (k + rng.uniform(0.05, 0.95))) / n_streaks
        # Skew streaks toward mid-outer radii so the central coding zone stays serene
        r_frac = 0.17 + 0.82 * (rng.random() ** 0.78)
        r0 = r_frac * max_r
        # Perspective elongation: streaks farther from center stretch longer
        streak_len = (14.0 + 115.0 * (r_frac ** 1.75)) * rng.uniform(0.65, 1.30)
        r1 = r0 + streak_len

        ux = math.cos(angle)
        uy = math.sin(angle)
        # Skip streaks that start completely outside the viewport
        x0 = vp_x + ux * r0
        y0 = vp_y + uy * r0
        if x0 < -40 or x0 > w + 40 or y0 < -40 or y0 > h + 40:
            continue

        tint = rng.choice(star_tints)
        peak = rng.uniform(24.0, 62.0) * (0.58 + 0.42 * min(1.0, r_frac))
        sr, sg, sb = peak * tint[0], peak * tint[1], peak * tint[2]

        # Sample sub-pixel steps along the streak with bilinear splatting for silky anti-aliasing
        steps = max(10, int(streak_len * 1.6))
        inv_steps = 1.0 / steps
        for s in range(steps + 1):
            t = s * inv_steps
            rr = r0 + t * streak_len
            px = vp_x + ux * rr
            py = vp_y + uy * rr
            if px < -1.0 or px >= w or py < -1.0 or py >= h:
                break
            # Fade gently from zero at tail to crisp head, tapering softly on the last pixel
            profile = (t ** 1.75) * (1.0 - 0.16 * max(0.0, (t - 0.92) / 0.08))
            w_step = profile * 0.55
            ix = int(math.floor(px))
            iy = int(math.floor(py))
            fx = px - ix
            fy = py - iy
            add_pixel(ix, iy, sr, sg, sb, w_step * (1.0 - fx) * (1.0 - fy))
            add_pixel(ix + 1, iy, sr, sg, sb, w_step * fx * (1.0 - fy))
            add_pixel(ix, iy + 1, sr, sg, sb, w_step * (1.0 - fx) * fy)
            add_pixel(ix + 1, iy + 1, sr, sg, sb, w_step * fx * fy)

        # Tiny faint starhead pinpoint at the outer tip of each streak
        hx = vp_x + ux * r1
        hy = vp_y + uy * r1
        if 0.0 <= hx < w and 0.0 <= hy < h:
            draw_star(hx, hy, sr * 0.90, sg * 0.90, sb * 0.90, 0.95)

    # Layer 4: 4x4 Bayer dithering and RGB pack
    rows = []
    for y in range(h):
        b_row = _BAYER4[y & 3]
        row_off = y * w
        row = bytearray(w * 3)
        o = 0
        for x in range(w):
            d = b_row[x & 3]
            idx = row_off + x
            row[o] = _clamp_byte(r_buf[idx] + d)
            row[o + 1] = _clamp_byte(g_buf[idx] + d)
            row[o + 2] = _clamp_byte(b_buf[idx] + d)
            o += 3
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


def gen_snow(path):
    """Cool winter twilight canvas with delicate 6-fold crystalline snowflakes and soft flurries."""
    w, h = 960, 540
    rng = random.Random(613)
    n_pix = w * h
    r_buf = [0.0] * n_pix
    g_buf = [0.0] * n_pix
    b_buf = [0.0] * n_pix

    base_r, base_g, base_b = 19.0, 28.0, 40.0  # #131c28
    inv_w = 1.0 / (w - 1)
    inv_h = 1.0 / (h - 1)

    # Layer 1: quiet winter night atmosphere with cold moonlight lift above and faint snow glow below
    for y in range(h):
        ny = y * inv_h
        row_off = y * w
        top_light = (1.0 - ny) ** 2.3
        low_snow = math.exp(-(((ny - 1.02) / 0.24) ** 2))
        for x in range(w):
            nx = x * inv_w
            moon = _radial_falloff(nx - 0.22, ny - 0.08, 0.85, 0.65)
            east = _radial_falloff(nx - 0.86, ny - 0.16, 0.62, 0.55)
            center_calm = _radial_falloff(nx - 0.50, ny - 0.50, 0.52, 0.46)
            idx = row_off + x
            r_buf[idx] = base_r + top_light * 5.5 + moon * 9.0 + east * 4.0 + low_snow * 6.5 - center_calm * 2.5
            g_buf[idx] = base_g + top_light * 8.0 + moon * 13.0 + east * 7.5 + low_snow * 9.5 - center_calm * 2.5
            b_buf[idx] = base_b + top_light * 11.5 + moon * 18.0 + east * 11.0 + low_snow * 13.5 - center_calm * 3.0

    def add_pixel(px_i, py_i, dr, dg, db, weight):
        if 0 <= px_i < w and 0 <= py_i < h and weight > 0.0:
            i = py_i * w + px_i
            r_buf[i] += dr * weight
            g_buf[i] += dg * weight
            b_buf[i] += db * weight

    def draw_soft_dot(sx, sy, br, bg, bb, radius, sharpness=1.7):
        ix = int(sx)
        iy = int(sy)
        span = int(math.ceil(radius * 1.45 + 1.0))
        inv_r2 = 1.0 / max(0.15, radius * radius)
        limit = (radius * 1.45 + 1.0) ** 2
        for oy in range(-span, span + 1):
            py_i = iy + oy
            if not (0 <= py_i < h):
                continue
            dy = py_i - sy
            for ox in range(-span, span + 1):
                px_i = ix + ox
                if not (0 <= px_i < w):
                    continue
                dx = px_i - sx
                d2 = dx * dx + dy * dy
                if d2 < limit:
                    w_val = math.exp(-d2 * inv_r2 * sharpness)
                    i = py_i * w + px_i
                    r_buf[i] += br * w_val
                    g_buf[i] += bg * w_val
                    b_buf[i] += bb * w_val

    def draw_seg(x0, y0, x1, y1, cr, cg, cb, alpha):
        length = math.hypot(x1 - x0, y1 - y0)
        if length < 0.2:
            return
        steps = max(2, int(length * 2.0))
        inv_s = 1.0 / steps
        # Normalize per-step deposit so density stays independent of segment length
        step_w = alpha * (length / steps) * 0.85
        for s in range(steps + 1):
            t = s * inv_s
            px = x0 + (x1 - x0) * t
            py = y0 + (y1 - y0) * t
            if px < -1.0 or px >= w or py < -1.0 or py >= h:
                continue
            ix = int(math.floor(px))
            iy = int(math.floor(py))
            fx = px - ix
            fy = py - iy
            add_pixel(ix, iy, cr, cg, cb, step_w * (1.0 - fx) * (1.0 - fy))
            add_pixel(ix + 1, iy, cr, cg, cb, step_w * fx * (1.0 - fy))
            add_pixel(ix, iy + 1, cr, cg, cb, step_w * (1.0 - fx) * fy)
            add_pixel(ix + 1, iy + 1, cr, cg, cb, step_w * fx * fy)

    def draw_snowflake(cx_p, cy_p, radius, rot, bright, tint, variant):
        cr, cg, cb = bright * tint[0], bright * tint[1], bright * tint[2]
        # Subtle frosty halo behind the crystal core
        draw_soft_dot(cx_p, cy_p, cr * 0.14, cg * 0.14, cb * 0.14, max(2.5, radius * 0.55), 1.3)
        two_pi_6 = math.pi / 3.0
        branch_angle = math.pi / 3.0  # 60-degree crystalline dendrite branching

        if variant == 0:
            branches = ((0.38, 0.30), (0.66, 0.28), (0.84, 0.15))
            hex_ring = 0.28
        elif variant == 1:
            branches = ((0.44, 0.34), (0.74, 0.22))
            hex_ring = 0.32
        else:
            branches = ((0.52, 0.32), (0.78, 0.18))
            hex_ring = 0.0

        # Optional delicate inner hexagonal plate ring
        if hex_ring > 0.0 and radius >= 12.0:
            hr = radius * hex_ring
            for k in range(6):
                a0 = rot + k * two_pi_6
                a1 = rot + (k + 1) * two_pi_6
                draw_seg(
                    cx_p + math.cos(a0) * hr, cy_p + math.sin(a0) * hr,
                    cx_p + math.cos(a1) * hr, cy_p + math.sin(a1) * hr,
                    cr, cg, cb, 0.55,
                )

        for k in range(6):
            ang = rot + k * two_pi_6
            ux = math.cos(ang)
            uy = math.sin(ang)
            ex = cx_p + ux * radius
            ey = cy_p + uy * radius
            draw_seg(cx_p, cy_p, ex, ey, cr, cg, cb, 0.85)
            # Tiny ice crystal bead at arm tip
            draw_soft_dot(ex, ey, cr * 0.55, cg * 0.55, cb * 0.55, 0.85)

            for frac, blen_frac in branches:
                bx = cx_p + ux * (radius * frac)
                by = cy_p + uy * (radius * frac)
                blen = radius * blen_frac
                for sign in (-1.0, 1.0):
                    bang = ang + sign * branch_angle
                    tx = bx + math.cos(bang) * blen
                    ty = by + math.sin(bang) * blen
                    draw_seg(bx, by, tx, ty, cr, cg, cb, 0.72)

    flake_tints = (
        (0.88, 0.95, 1.00),  # crisp snow white
        (0.76, 0.91, 1.00),  # pale frost blue
        (0.84, 0.90, 1.00),  # winter silver-periwinkle
        (0.78, 0.96, 0.98),  # glacial ice cyan
    )

    # Layer 2: ultra-faint foreground out-of-focus snow bokeh circles
    for _ in range(18):
        bx = rng.uniform(0.03, 0.97) * (w - 1)
        by = rng.uniform(0.04, 0.96) * (h - 1)
        rad = rng.uniform(5.0, 10.5)
        tint = rng.choice(flake_tints)
        br = rng.uniform(5.0, 10.5)
        draw_soft_dot(bx, by, br * tint[0], br * tint[1], br * tint[2], rad, 1.4)

    # Layer 3: delicate 6-fold geometric snowflakes (well-spaced, quieter across the center)
    placed = []
    attempts = 0
    while len(placed) < 33 and attempts < 550:
        attempts += 1
        nx = rng.uniform(0.04, 0.96)
        ny = rng.uniform(0.05, 0.95)
        in_center = (0.28 < nx < 0.72) and (0.28 < ny < 0.72)
        if in_center and rng.random() < 0.76:
            continue
        sx = nx * (w - 1)
        sy = ny * (h - 1)
        rad = rng.uniform(9.0, 15.0) if in_center else rng.uniform(11.0, 25.0)
        # Keep snowflakes comfortably separated so they read as individual crystals
        if any(math.hypot(sx - px, sy - py) < (rad + pr + 24.0) for px, py, pr in placed):
            continue
        placed.append((sx, sy, rad))
        rot = rng.uniform(0.0, math.pi / 3.0)
        tint = rng.choice(flake_tints)
        bright = rng.uniform(14.0, 22.0) if in_center else rng.uniform(19.0, 35.0)
        variant = rng.randrange(3)
        draw_snowflake(sx, sy, rad, rot, bright, tint, variant)

    # Layer 4: soft falling snow flurries / distant drifting motes
    for _ in range(150):
        nx = rng.uniform(0.01, 0.99)
        ny = rng.uniform(0.01, 0.99)
        in_center = (0.24 < nx < 0.76) and (0.22 < ny < 0.78)
        if in_center and rng.random() < 0.55:
            continue
        tint = rng.choice(flake_tints)
        bright = rng.uniform(10.0, 28.0) * (0.65 if in_center else 1.0)
        rad = rng.uniform(0.7, 2.2)
        draw_soft_dot(nx * (w - 1), ny * (h - 1), bright * tint[0], bright * tint[1], bright * tint[2], rad, 1.8)

    # Layer 5: 4x4 Bayer dithering and RGB pack
    rows = []
    for y in range(h):
        b_row = _BAYER4[y & 3]
        row_off = y * w
        row = bytearray(w * 3)
        o = 0
        for x in range(w):
            d = b_row[x & 3]
            idx = row_off + x
            row[o] = _clamp_byte(r_buf[idx] + d)
            row[o + 1] = _clamp_byte(g_buf[idx] + d)
            row[o + 2] = _clamp_byte(b_buf[idx] + d)
            o += 3
        rows.append(row)
    write_png(path, w, h, rows)


def _ridged_noise(x, phase, octaves):
    """Multi-octave ridged alpine crag profile returning roughly [0, 1]."""
    val = 0.0
    amp = 0.55
    freq = 1.0
    norm = 0.0
    for i in range(octaves):
        # Sharp mountain crag ridges: 1 - |sin| creates crisp angular peaks instead of round hills
        s = math.sin(x * freq + phase + i * 2.17)
        c = math.cos(x * freq * 1.37 - phase * 0.7 + i * 1.43)
        ridge = 1.0 - abs(0.62 * s + 0.38 * c)
        val += (ridge * ridge) * amp
        norm += amp
        freq *= 2.08
        amp *= 0.48
    return val / norm


def _mountain_ridge_y(nx, base_y, peaks, crag_amp, crag_freq, phase):
    """Compute vertical ridge position (0=top, 1=bottom) from sharp hero peaks + ridged crags."""
    elev = 0.0
    for px, height, slope_l, slope_r in peaks:
        dx = nx - px
        slope = slope_l if dx < 0.0 else slope_r
        # Slight concavity gives authentic steep alpine pyramid silhouettes
        dist = abs(dx) * slope
        if dist < 1.0:
            h_val = height * ((1.0 - dist) ** 1.28)
            if h_val > elev:
                elev = h_val
    crag = _ridged_noise(nx * crag_freq, phase, 5) * crag_amp
    return base_y - elev - crag


def gen_mountains(path):
    """Atmospheric alpine dusk landscape with 5 layered mountain ranges, alpenglow, and pines."""
    w, h = 960, 540
    rng = random.Random(719)
    inv_w = 1.0 / (w - 1)
    inv_h = 1.0 / (h - 1)

    # Precompute 5 layered alpine ridge profiles (back to front) across x
    # Each peak tuple: (center_x, height, left_slope, right_slope)
    far_peaks = (
        (0.11, 0.14, 3.6, 3.1),
        (0.28, 0.25, 3.8, 3.2),
        (0.41, 0.19, 3.2, 4.0),
        (0.61, 0.15, 3.4, 3.0),
        (0.76, 0.28, 3.6, 3.3),
        (0.91, 0.17, 3.0, 3.6),
    )
    mid1_peaks = (
        (0.08, 0.19, 3.2, 2.8),
        (0.22, 0.13, 3.4, 3.0),
        (0.50, 0.17, 3.3, 3.5),
        (0.64, 0.14, 3.6, 2.9),
        (0.87, 0.22, 3.1, 3.4),
    )
    mid2_peaks = (
        (0.18, 0.15, 2.9, 3.2),
        (0.36, 0.11, 3.2, 2.8),
        (0.71, 0.16, 3.0, 3.4),
        (0.95, 0.14, 2.6, 3.0),
    )
    near_peaks = (
        (0.06, 0.14, 2.4, 2.6),
        (0.31, 0.08, 2.8, 2.6),
        (0.60, 0.09, 2.6, 2.8),
        (0.88, 0.13, 2.4, 2.6),
    )
    fore_peaks = (
        (0.02, 0.16, 2.0, 3.2),
        (0.98, 0.17, 3.1, 2.0),
    )

    r1_y = [0.0] * w
    r2_y = [0.0] * w
    r3_y = [0.0] * w
    r4_base = [0.0] * w
    r5_base = [0.0] * w
    r4_y = [0.0] * w
    r5_y = [0.0] * w

    # Procedural pine-spruce silhouette spires along the two nearest ridges
    pine4 = [0.0] * w
    pine5 = [0.0] * w
    for _ in range(190):
        tx = rng.uniform(0.0, w - 1)
        th = rng.uniform(0.008, 0.022)
        tw = rng.uniform(2.0, 4.4)
        for ox in range(int(tx - tw) - 1, int(tx + tw) + 2):
            if 0 <= ox < w:
                d = abs(ox - tx) / tw
                if d < 1.0:
                    spire = th * ((1.0 - d) ** 1.35)
                    if spire > pine4[ox]:
                        pine4[ox] = spire
    for _ in range(130):
        # Cluster foreground evergreens more densely on left/right framing slopes
        if rng.random() < 0.78:
            tx = rng.uniform(0.0, 0.34) if rng.random() < 0.5 else rng.uniform(0.66, 1.0)
            tx *= (w - 1)
        else:
            tx = rng.uniform(0.0, w - 1)
        th = rng.uniform(0.015, 0.042)
        tw = rng.uniform(3.0, 6.8)
        for ox in range(int(tx - tw) - 1, int(tx + tw) + 2):
            if 0 <= ox < w:
                d = abs(ox - tx) / tw
                if d < 1.0:
                    # Slight tiered conifer notches along spire sides
                    tier = 0.85 + 0.15 * math.sin(d * 14.0)
                    spire = th * ((1.0 - d) ** 1.25) * tier
                    if spire > pine5[ox]:
                        pine5[ox] = spire

    for x in range(w):
        nx = x * inv_w
        r1_y[x] = _mountain_ridge_y(nx, 0.60, far_peaks, 0.068, 8.5, 0.4)
        r2_y[x] = _mountain_ridge_y(nx, 0.69, mid1_peaks, 0.056, 10.0, 2.3)
        r3_y[x] = _mountain_ridge_y(nx, 0.77, mid2_peaks, 0.042, 11.5, 4.1)
        r4_base[x] = _mountain_ridge_y(nx, 0.85, near_peaks, 0.028, 9.0, 5.7)
        r5_base[x] = _mountain_ridge_y(nx, 0.935, fore_peaks, 0.022, 7.5, 1.2)
        r4_y[x] = r4_base[x] - pine4[x]
        r5_y[x] = r5_base[x] - pine5[x]

    # Broadly smoothed ridge slopes so rock facets sweep naturally without micro-striping
    def smooth_slopes(arr, half_win):
        raw = [0.0] * w
        for x in range(w):
            x0 = max(0, x - half_win)
            x1 = min(w - 1, x + half_win)
            raw[x] = (arr[x1] - arr[x0]) / max(1, x1 - x0) * w
        # Box-smooth the derivative to remove fine crag jitter from shading
        out = [0.0] * w
        rad = half_win * 2
        acc = sum(raw[:min(w, rad + 1)])
        cnt = min(w, rad + 1)
        for x in range(w):
            out[x] = acc / cnt
            add_i = x + rad + 1
            sub_i = x - rad
            if add_i < w:
                acc += raw[add_i]
                cnt += 1
            if sub_i >= 0:
                acc -= raw[sub_i]
                cnt -= 1
        return out

    s1 = smooth_slopes(r1_y, 7)
    s2 = smooth_slopes(r2_y, 8)
    s3 = smooth_slopes(r3_y, 9)

    # Diagonal spur shading: shifts lookup horizontally with depth so sunlit/shadow faces
    # angle realistically down the mountain flanks instead of forming vertical bands.
    def ridge_facet(slope_arr, x, depth, slant_px, sun_dir):
        sx = int(x - depth * slant_px * sun_dir)
        if sx < 0:
            sx = 0
        elif sx >= w:
            sx = w - 1
        # Soft sigmoid-like remap from slope to [0, 1] illumination
        v = slope_arr[sx] * sun_dir * 0.55
        return 0.5 + 0.5 * math.tanh(v)

    # Pre-place subtle upper-sky evening stars
    stars = []
    for _ in range(36):
        sx = rng.uniform(0.03, 0.97) * (w - 1)
        sy = rng.uniform(0.03, 0.34) * (h - 1)
        br = rng.uniform(22.0, 56.0) * (1.0 - (sy / (h * 0.38)))
        if br > 8.0:
            stars.append((sx, sy, br))

    # Delicate crescent moon in upper-left dusk sky
    moon_x = 0.165 * (w - 1)
    moon_y = 0.165 * (h - 1)
    moon_r = 13.0
    cut_x = moon_x + 5.2
    cut_y = moon_y - 3.0
    cut_r = 12.0

    n_pix = w * h
    r_buf = [0.0] * n_pix
    g_buf = [0.0] * n_pix
    b_buf = [0.0] * n_pix

    # Warm dusk alpenglow focal point behind the central-right saddle
    sun_x, sun_y = 0.54, 0.50

    def sky_rgb(x, y, nx, ny, sky_base_r, sky_base_g, sky_base_b):
        sun_glow = _radial_falloff(nx - sun_x, ny - sun_y, 0.56, 0.36)
        cirrus_band = math.exp(-(((ny - 0.30 - 0.04 * math.sin(nx * 5.0)) / 0.085) ** 2))
        cirrus = (
            cirrus_band
            * (0.5 + 0.5 * math.sin(nx * 14.0 + ny * 26.0))
            * (0.5 + 0.5 * math.cos(nx * 7.5 - 1.1))
        )
        rr = sky_base_r + sun_glow * 34.0 + cirrus * 13.0
        gg = sky_base_g + sun_glow * 18.0 + cirrus * 7.5
        bb = sky_base_b + sun_glow * 7.0 + cirrus * 9.5

        dm = math.hypot(x - moon_x, y - moon_y)
        if dm < moon_r * 4.5:
            halo = math.exp(-((dm / (moon_r * 2.2)) ** 2)) * 14.0
            rr += halo * 0.92
            gg += halo * 0.94
            bb += halo * 1.00
        if dm < moon_r + 1.2:
            dc = math.hypot(x - cut_x, y - cut_y)
            outer = max(0.0, min(1.0, (moon_r + 0.6 - dm) / 1.5))
            inner = max(0.0, min(1.0, (dc - (cut_r - 0.6)) / 1.5))
            cres = outer * inner
            if cres > 0.0:
                rr += cres * 88.0
                gg += cres * 86.0
                bb += cres * 78.0
        return rr, gg, bb

    def layer_rgb(layer, x, nx, ny, y1, y2, y3, y4b, y5b):
        # Smoothly transition sunward lighting direction across sun_x so no seam appears at the saddle
        sun_dir = math.tanh((sun_x - nx) * 6.0)
        if layer == 1:
            depth = max(0.0, ny - y1)
            facet = ridge_facet(s1, x, depth, 220.0, sun_dir)
            crest = math.exp(-((depth / 0.085) ** 2))
            snow_elev = max(0.0, min(1.0, (0.47 - ny) / 0.14))
            snow_lit = snow_elev * (0.30 + 0.70 * facet) * math.exp(-((depth / 0.10) ** 2))
            valley_mist = math.exp(-(((y2 - ny) / 0.09) ** 2))
            return (
                40.0 + facet * crest * 22.0 + snow_lit * 30.0 + valley_mist * 18.0,
                40.0 + facet * crest * 12.0 + snow_lit * 23.0 + valley_mist * 15.0,
                65.0 + facet * crest * 10.0 + snow_lit * 25.0 + valley_mist * 22.0,
            )
        if layer == 2:
            depth = max(0.0, ny - y2)
            facet = ridge_facet(s2, x, depth, 190.0, sun_dir)
            rim = math.exp(-((depth / 0.055) ** 2))
            valley_mist = math.exp(-(((y3 - ny) / 0.085) ** 2))
            return (
                28.0 + facet * rim * 13.0 + valley_mist * 14.0,
                34.0 + facet * rim * 9.5 + valley_mist * 14.0,
                53.0 + facet * rim * 11.0 + valley_mist * 20.0,
            )
        if layer == 3:
            depth = max(0.0, ny - y3)
            facet = ridge_facet(s3, x, depth, 160.0, 1.0)
            rim = math.exp(-((depth / 0.045) ** 2))
            # Use smooth r4_base (without pine tips) so mist sweeps smoothly across the valley
            valley_mist = math.exp(-(((y4b - ny) / 0.075) ** 2))
            return (
                20.0 + facet * rim * 6.5 + valley_mist * 10.0,
                28.0 + facet * rim * 7.5 + valley_mist * 12.0,
                42.0 + facet * rim * 9.5 + valley_mist * 16.0,
            )
        if layer == 4:
            # Smooth r5_base keeps valley mist free of vertical pine-tip streaks
            valley_mist = math.exp(-(((y5b - ny) / 0.065) ** 2)) * (
                0.40 + 0.60 * math.exp(-(((nx - 0.52) / 0.30) ** 2))
            )
            return (
                15.0 + valley_mist * 11.0,
                23.0 + valley_mist * 12.0,
                34.0 + valley_mist * 15.0,
            )
        t_bot = min(1.0, max(0.0, (ny - y5b) / 0.14))
        return (
            12.0 + (17.0 - 12.0) * t_bot,
            18.0 + (24.0 - 18.0) * t_bot,
            28.0 + (36.0 - 28.0) * t_bot,
        )

    aa_span = inv_h * 1.15
    for y in range(h):
        ny = y * inv_h
        row_off = y * w
        t_sky = min(1.0, max(0.0, ny / 0.62))
        t_warm = t_sky ** 2.1
        sky_base_r = 14.0 + 18.0 * t_sky + 46.0 * t_warm
        sky_base_g = 20.0 + 15.0 * t_sky + 22.0 * t_warm
        sky_base_b = 35.0 + 22.0 * t_sky + 10.0 * t_warm

        for x in range(w):
            nx = x * inv_w
            idx = row_off + x
            y1 = r1_y[x]
            y2 = r2_y[x]
            y3 = r3_y[x]
            y4 = r4_y[x]
            y5 = r5_y[x]
            y4b = r4_base[x]
            y5b = r5_base[x]

            # Start with the furthest visible layer at (x, y), then anti-alias boundary crossings
            if ny < y1 - aa_span:
                rr, gg, bb = sky_rgb(x, y, nx, ny, sky_base_r, sky_base_g, sky_base_b)
            elif ny < y2 - aa_span:
                rr, gg, bb = layer_rgb(1, x, nx, ny, y1, y2, y3, y4b, y5b)
                if ny < y1 + aa_span:
                    a = (ny - (y1 - aa_span)) / (2.0 * aa_span)
                    sr, sg, sb = sky_rgb(x, y, nx, ny, sky_base_r, sky_base_g, sky_base_b)
                    rr = sr + (rr - sr) * a
                    gg = sg + (gg - sg) * a
                    bb = sb + (bb - sb) * a
            elif ny < y3 - aa_span:
                rr, gg, bb = layer_rgb(2, x, nx, ny, y1, y2, y3, y4b, y5b)
                if ny < y2 + aa_span:
                    a = (ny - (y2 - aa_span)) / (2.0 * aa_span)
                    pr, pg, pb = layer_rgb(1, x, nx, ny, y1, y2, y3, y4b, y5b)
                    rr = pr + (rr - pr) * a
                    gg = pg + (gg - pg) * a
                    bb = pb + (bb - pb) * a
            elif ny < y4 - aa_span:
                rr, gg, bb = layer_rgb(3, x, nx, ny, y1, y2, y3, y4b, y5b)
                if ny < y3 + aa_span:
                    a = (ny - (y3 - aa_span)) / (2.0 * aa_span)
                    pr, pg, pb = layer_rgb(2, x, nx, ny, y1, y2, y3, y4b, y5b)
                    rr = pr + (rr - pr) * a
                    gg = pg + (gg - pg) * a
                    bb = pb + (bb - pb) * a
            elif ny < y5 - aa_span:
                rr, gg, bb = layer_rgb(4, x, nx, ny, y1, y2, y3, y4b, y5b)
                if ny < y4 + aa_span:
                    a = (ny - (y4 - aa_span)) / (2.0 * aa_span)
                    pr, pg, pb = layer_rgb(3, x, nx, ny, y1, y2, y3, y4b, y5b)
                    rr = pr + (rr - pr) * a
                    gg = pg + (gg - pg) * a
                    bb = pb + (bb - pb) * a
            else:
                rr, gg, bb = layer_rgb(5, x, nx, ny, y1, y2, y3, y4b, y5b)
                if ny < y5 + aa_span:
                    a = (ny - (y5 - aa_span)) / (2.0 * aa_span)
                    pr, pg, pb = layer_rgb(4, x, nx, ny, y1, y2, y3, y4b, y5b)
                    rr = pr + (rr - pr) * a
                    gg = pg + (gg - pg) * a
                    bb = pb + (bb - pb) * a

            r_buf[idx], g_buf[idx], b_buf[idx] = rr, gg, bb

    # Crisp twilight stars only where open sky is visible above Range 1
    for sx, sy, br in stars:
        ix = int(round(sx))
        iy = int(round(sy))
        if 0 <= ix < w and 0 <= iy < h and (iy * inv_h) < r1_y[ix] - 0.015:
            for oy in (-1, 0, 1):
                py_i = iy + oy
                if not (0 <= py_i < h):
                    continue
                for ox in (-1, 0, 1):
                    px_i = ix + ox
                    if not (0 <= px_i < w):
                        continue
                    d2 = (px_i - sx) ** 2 + (py_i - sy) ** 2
                    if d2 < 2.2:
                        w_val = math.exp(-d2 * 1.9)
                        idx = py_i * w + px_i
                        r_buf[idx] += br * 0.94 * w_val
                        g_buf[idx] += br * 0.95 * w_val
                        b_buf[idx] += br * 1.00 * w_val

    # 4x4 Bayer dithering and RGB pack
    rows = []
    for y in range(h):
        b_row = _BAYER4[y & 3]
        row_off = y * w
        row = bytearray(w * 3)
        o = 0
        for x in range(w):
            d = b_row[x & 3]
            idx = row_off + x
            row[o] = _clamp_byte(r_buf[idx] + d)
            row[o + 1] = _clamp_byte(g_buf[idx] + d)
            row[o + 2] = _clamp_byte(b_buf[idx] + d)
            o += 3
        rows.append(row)
    write_png(path, w, h, rows)


GENERATORS = {
    "dusk-atelier": gen_dusk_atelier,
    "aurora-glass": gen_aurora_glass,
    "risograph": gen_risograph,
    "space": gen_space,
    "blueprint": gen_blueprint,
    "jade-mist": gen_jade_mist,
    "nebula-drift": gen_nebula_drift,
    "tokyo-night": gen_tokyo_night,
    "abyssal": gen_abyssal,
    "snow": gen_snow,
    "mountains": gen_mountains,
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
