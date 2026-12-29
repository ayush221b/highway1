"""Upgrade assets/world/plants.png from 4x5 to 4x6 (24 cells of 384x384).

Run with Blender's bundled Python (has numpy + bpy image I/O, no extra deps):
    blender --background --python tool/plants/atlas_v2.py

Keeps the baked Poly Haven silhouettes in rows 0..4, repairs the blown-out pine
trunks (cells 6-7), replaces the blocky cypress (cell 12) and stiff ice plant
(cell 19), and adds row 5 (cells 20..23) with high-detail 3D foliage sprigs
for hero 3D trees, ferns, palms, and farm crop rows.
"""
import math
import os
import sys
import numpy as np
import bpy

CELL = 384
COLS = 4
ROWS = 6
OUT_PATH = os.path.abspath("assets/world/plants.png")
BACKUP_PATH = os.path.abspath(".work/plants_orig.png")


def load_rgba(path: str) -> np.ndarray:
    img = bpy.data.images.load(path, check_existing=False)
    w, h = img.size
    arr = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(arr)
    bpy.data.images.remove(img)
    # Blender stores bottom-to-top; flip to top-to-bottom (row 0 = top).
    return arr.reshape((h, w, 4))[::-1].copy()


def save_rgba(path: str, arr: np.ndarray) -> None:
    h, w, _ = arr.shape
    flipped = np.clip(arr[::-1], 0.0, 1.0).astype(np.float32).ravel()
    img = bpy.data.images.new("plants_out", width=w, height=h, alpha=True)
    img.colorspace_settings.name = "sRGB"
    img.pixels.foreach_set(flipped)
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)


def alpha_bleed(rgba: np.ndarray, iters: int = 16) -> np.ndarray:
    """Propagate edge RGB into transparent pixels so mipmaps stay clean."""
    out = rgba.copy()
    mask = out[..., 3] > 0.25
    rgb = out[..., :3].copy()
    for _ in range(iters):
        if mask.all():
            break
        acc = np.zeros_like(rgb)
        cnt = np.zeros(mask.shape, dtype=np.float32)
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)):
            s_m = np.roll(np.roll(mask, dy, axis=0), dx, axis=1)
            s_c = np.roll(np.roll(rgb, dy, axis=0), dx, axis=1)
            acc += s_c * s_m[..., None]
            cnt += s_m
        fill = (~mask) & (cnt > 0)
        rgb[fill] = acc[fill] / cnt[fill, None]
        mask = mask | fill
    out[..., :3] = rgb
    return out


def stamp_ellipse(buf, cx, cy, rx, ry, angle, col, alpha=1.0, soft=0.18):
    h, w, _ = buf.shape
    rad = max(rx, ry) * 1.25 + 2.0
    x0 = max(0, int(cx - rad))
    x1 = min(w, int(cx + rad) + 1)
    y0 = max(0, int(cy - rad))
    y1 = min(h, int(cy + rad) + 1)
    if x0 >= x1 or y0 >= y1:
        return
    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx = xx - cx
    dy = yy - cy
    ca, sa = math.cos(angle), math.sin(angle)
    u = (dx * ca + dy * sa) / max(rx, 0.5)
    v = (-dx * sa + dy * ca) / max(ry, 0.5)
    d = np.sqrt(u * u + v * v)
    cov = np.clip((1.0 - d) / max(soft, 0.01), 0.0, 1.0) * alpha
    if not np.any(cov > 0.001):
        return
    # Slight midrib & directional shading across leaf
    shade = 0.88 + 0.14 * np.clip(-v * 0.7 - u * 0.3, -1.0, 1.0)
    src_rgb = np.asarray(col, dtype=np.float32)[None, None, :] * shade[..., None]
    dst = buf[y0:y1, x0:x1]
    out_a = cov + dst[..., 3] * (1.0 - cov)
    safe_a = np.maximum(out_a, 1e-5)
    dst[..., :3] = (src_rgb * cov[..., None] + dst[..., :3] * dst[..., 3:4] * (1.0 - cov[..., None])) / safe_a[..., None]
    dst[..., 3] = out_a


def stamp_segment(buf, x0, y0, x1, y1, r0, r1, col):
    h, w, _ = buf.shape
    pad = max(r0, r1) + 2.0
    bx0 = max(0, int(min(x0, x1) - pad))
    bx1 = min(w, int(max(x0, x1) + pad) + 1)
    by0 = max(0, int(min(y0, y1) - pad))
    by1 = min(h, int(max(y0, y1) + pad) + 1)
    if bx0 >= bx1 or by0 >= by1:
        return
    yy, xx = np.mgrid[by0:by1, bx0:bx1].astype(np.float32)
    vx, vy = x1 - x0, y1 - y0
    l2 = max(vx * vx + vy * vy, 1e-4)
    t = np.clip(((xx - x0) * vx + (yy - y0) * vy) / l2, 0.0, 1.0)
    px = x0 + t * vx
    py = y0 + t * vy
    dist = np.hypot(xx - px, yy - py)
    rad = r0 + (r1 - r0) * t
    cov = np.clip(rad - dist + 0.6, 0.0, 1.0)
    if not np.any(cov > 0.001):
        return
    # Cylindrical shading across branch width
    nx = (xx - px) / np.maximum(rad, 0.5)
    shade = 0.78 + 0.28 * np.clip(0.5 - nx * 0.55, 0.0, 1.0)
    src_rgb = np.asarray(col, dtype=np.float32)[None, None, :] * shade[..., None]
    dst = buf[by0:by1, bx0:bx1]
    out_a = cov + dst[..., 3] * (1.0 - cov)
    safe_a = np.maximum(out_a, 1e-5)
    dst[..., :3] = (src_rgb * cov[..., None] + dst[..., :3] * dst[..., 3:4] * (1.0 - cov[..., None])) / safe_a[..., None]
    dst[..., 3] = out_a


def fix_pine_trunk(cell: np.ndarray) -> np.ndarray:
    """Repair overexposed white trunk pixels in cells 6 and 7."""
    out = cell.copy()
    h, w, _ = out.shape
    yy, xx = np.mgrid[0:h, 0:w]
    in_trunk = (yy > h * 0.48) & (np.abs(xx - w * 0.5) < w * 0.12)
    bright = (out[..., 0] > 0.78) & (out[..., 1] > 0.78) & (out[..., 2] > 0.75) & (out[..., 3] > 0.15)
    mask = in_trunk & bright
    if np.any(mask):
        # Replace bleached pixels with warm dark pine bark matching lower trunk.
        rng = np.random.default_rng(701)
        grain = rng.uniform(0.85, 1.15, size=(h, w))
        out[mask, 0] = 0.44 * grain[mask]
        out[mask, 1] = 0.36 * grain[mask]
        out[mask, 2] = 0.29 * grain[mask]
        out[mask, 3] = np.maximum(out[mask, 3], 0.92)
    return alpha_bleed(out, 10)


def composite_patch(dst: np.ndarray, patch: np.ndarray, cx: float, cy: float,
                    scale: float, angle: float, shade: float = 1.0,
                    tint=(1.0, 1.0, 1.0)):
    """Rotate, scale, and alpha-composite a photographic foliage patch onto dst."""
    ph, pw, _ = patch.shape
    h, w, _ = dst.shape
    rad = math.hypot(pw, ph) * 0.5 * scale + 2.0
    x0 = max(0, int(cx - rad))
    x1 = min(w, int(cx + rad) + 1)
    y0 = max(0, int(cy - rad))
    y1 = min(h, int(cy + rad) + 1)
    if x0 >= x1 or y0 >= y1:
        return
    yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx = (xx - cx) / max(scale, 1e-4)
    dy = (yy - cy) / max(scale, 1e-4)
    ca, sa = math.cos(-angle), math.sin(-angle)
    sx = dx * ca - dy * sa + pw * 0.5
    sy = dx * sa + dy * ca + ph * 0.5
    valid = (sx >= 0) & (sx < pw - 1) & (sy >= 0) & (sy < ph - 1)
    if not np.any(valid):
        return
    # Bilinear sample
    ix = np.clip(np.floor(sx).astype(np.int32), 0, pw - 2)
    iy = np.clip(np.floor(sy).astype(np.int32), 0, ph - 2)
    fx = (sx - ix)[..., None]
    fy = (sy - iy)[..., None]
    p00 = patch[iy, ix]
    p10 = patch[iy, ix + 1]
    p01 = patch[iy + 1, ix]
    p11 = patch[iy + 1, ix + 1]
    samp = (p00 * (1 - fx) + p10 * fx) * (1 - fy) + (p01 * (1 - fx) + p11 * fx) * fy
    cov = np.where(valid, samp[..., 3], 0.0)
    if not np.any(cov > 0.01):
        return
    t = np.asarray(tint, dtype=np.float32) * shade
    src_rgb = np.clip(samp[..., :3] * t[None, None, :], 0.0, 1.0)
    region = dst[y0:y1, x0:x1]
    out_a = cov + region[..., 3] * (1.0 - cov)
    safe_a = np.maximum(out_a, 1e-5)
    region[..., :3] = (
        src_rgb * cov[..., None]
        + region[..., :3] * region[..., 3:4] * (1.0 - cov[..., None])
    ) / safe_a[..., None]
    region[..., 3] = out_a


def extract_foliage_sprigs(cells_list, boxes):
    """Crop clean photographic foliage sub-patches with feathered elliptical mask."""
    sprigs = []
    for cell, (x0, y0, x1, y1) in zip(cells_list, boxes):
        sub = cell[y0:y1, x0:x1].copy()
        h, w, _ = sub.shape
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        u = (xx - w * 0.5) / (w * 0.48)
        v = (yy - h * 0.5) / (h * 0.48)
        fade = np.clip((1.0 - np.hypot(u, v)) / 0.25, 0.0, 1.0)
        sub[..., 3] *= fade
        sprigs.append(sub)
    return sprigs


def make_conifer_bough(src_cells) -> np.ndarray:
    """Cell 20: Crisp photographic conifer/redwood/cypress needle bough spray."""
    rng = np.random.default_rng(2020)
    buf = np.zeros((CELL, CELL, 4), dtype=np.float32)
    cx, cy = CELL * 0.5, CELL * 0.5

    # Extract real photographic conifer boughs from fir (4, 5) and pine (6, 7)
    sprigs = extract_foliage_sprigs(
        [src_cells[4], src_cells[5], src_cells[6], src_cells[7], src_cells[14]],
        [
            (36, 40, 220, 175),
            (150, 50, 345, 195),
            (40, 45, 250, 165),
            (130, 55, 340, 175),
            (55, 80, 265, 240),
        ],
    )

    # Subtle woody branch core
    for i in range(8):
        ang = (i / 8.0) * math.tau + rng.uniform(-0.2, 0.2)
        length = CELL * rng.uniform(0.24, 0.34)
        stamp_segment(
            buf,
            cx,
            cy,
            cx + math.cos(ang) * length,
            cy + math.sin(ang) * length,
            4.0,
            1.4,
            (0.35, 0.28, 0.22),
        )

    # Layer dark inner photographic conifer sprays, then bright outer airy tips
    for layer, (count, r_lo, r_hi, sc_lo, sc_hi, shade) in enumerate([
        (16, 0.02, 0.19, 0.72, 1.05, 0.68),
        (20, 0.12, 0.28, 0.68, 0.98, 0.90),
        (16, 0.16, 0.31, 0.56, 0.84, 1.06),
    ]):
        for i in range(count):
            ang = (i / count) * math.tau + rng.uniform(-0.35, 0.35)
            r = CELL * rng.uniform(r_lo, r_hi)
            px = cx + math.cos(ang) * r
            py = cy + math.sin(ang) * r
            sp = sprigs[int(rng.integers(0, len(sprigs)))]
            composite_patch(
                buf,
                sp,
                px,
                py,
                scale=rng.uniform(sc_lo, sc_hi),
                angle=ang + rng.uniform(-0.4, 0.4),
                shade=shade * rng.uniform(0.90, 1.10),
            )
    return alpha_bleed(buf, 16)


def make_broadleaf_cluster(src_cells) -> np.ndarray:
    """Cell 21: Crisp photographic broadleaf/oak/eucalyptus/sycamore cluster."""
    rng = np.random.default_rng(2121)
    buf = np.zeros((CELL, CELL, 4), dtype=np.float32)
    cx, cy = CELL * 0.5, CELL * 0.5

    sprigs = extract_foliage_sprigs(
        [src_cells[8], src_cells[9], src_cells[10], src_cells[11], src_cells[0]],
        [
            (40, 28, 240, 210),
            (130, 35, 330, 210),
            (55, 35, 255, 215),
            (125, 45, 325, 225),
            (60, 40, 260, 220),
        ],
    )

    for layer, (count, r_lo, r_hi, sc_lo, sc_hi, shade) in enumerate([
        (12, 0.0, 0.16, 0.75, 1.02, 0.66),
        (16, 0.10, 0.26, 0.68, 0.94, 0.90),
        (14, 0.14, 0.30, 0.56, 0.80, 1.08),
    ]):
        for i in range(count):
            ang = (i / count) * math.tau + rng.uniform(-0.4, 0.4)
            r = CELL * rng.uniform(r_lo, r_hi)
            px = cx + math.cos(ang) * r
            py = cy + math.sin(ang) * r
            sp = sprigs[int(rng.integers(0, len(sprigs)))]
            composite_patch(
                buf,
                sp,
                px,
                py,
                scale=rng.uniform(sc_lo, sc_hi),
                angle=rng.uniform(0, math.tau),
                shade=shade * rng.uniform(0.88, 1.12),
            )
    return alpha_bleed(buf, 16)


def make_pinnate_frond() -> np.ndarray:
    """Cell 22: Graceful arching pinnate frond for palms and ferns."""
    rng = np.random.default_rng(2222)
    buf = np.zeros((CELL, CELL, 4), dtype=np.float32)

    stem_pts = []
    n_seg = 24
    for i in range(n_seg + 1):
        t = i / n_seg
        x = CELL * 0.5 + math.sin(t * math.pi) * 6.0
        y = CELL * (0.97 - 0.91 * t)
        stem_pts.append((x, y, t))
    for (x0, y0, t0), (x1, y1, t1) in zip(stem_pts, stem_pts[1:]):
        r0 = 5.0 * (1.0 - 0.78 * t0)
        r1 = 5.0 * (1.0 - 0.78 * t1)
        stamp_segment(buf, x0, y0, x1, y1, r0, r1, (0.58, 0.62, 0.40))

    n_pairs = 30
    for i in range(2, n_pairs):
        t = i / n_pairs
        sx = CELL * 0.5 + math.sin(t * math.pi) * 6.0
        sy = CELL * (0.97 - 0.91 * t)
        env = math.sin(math.pow(t, 0.72) * math.pi)
        span = CELL * (0.09 + 0.37 * env)
        width = 3.6 + 3.8 * env
        for side in (-1.0, 1.0):
            sweep = -0.34 - 0.35 * t + rng.uniform(-0.04, 0.04)
            ang = (0.0 if side > 0 else math.pi) + side * sweep
            lx = sx + math.cos(ang) * span * 0.52
            ly = sy + math.sin(ang) * span * 0.52
            val = np.clip((0.62 + 0.34 * t) * rng.uniform(0.88, 1.12), 0.35, 0.96)
            col = (val * 0.80, val * 1.0, val * 0.68)
            stamp_ellipse(buf, lx, ly, span * 0.54, width, ang, col, alpha=0.98, soft=0.14)
    return alpha_bleed(buf, 16)


def make_crop_cluster(src_cells) -> np.ndarray:
    """Cell 23: Crisp leafy agricultural crop & wildflower tuft."""
    rng = np.random.default_rng(2323)
    buf = np.zeros((CELL, CELL, 4), dtype=np.float32)
    cx, base_y = CELL * 0.5, CELL * 0.84

    sprigs = extract_foliage_sprigs(
        [src_cells[0], src_cells[1], src_cells[2], src_cells[8]],
        [
            (40, 40, 260, 240),
            (90, 50, 300, 250),
            (60, 40, 280, 240),
            (60, 40, 280, 220),
        ],
    )
    for layer, (count, shade, y_off) in enumerate([
        (10, 0.65, 0.04),
        (12, 0.92, -0.06),
        (10, 1.10, -0.14),
    ]):
        for i in range(count):
            u = (i / max(count - 1, 1)) * 2.0 - 1.0
            px = cx + u * CELL * 0.24 + rng.uniform(-16, 16)
            py = base_y + (y_off - (1.0 - u * u) * 0.14) * CELL + rng.uniform(-14, 14)
            sp = sprigs[int(rng.integers(0, len(sprigs)))]
            composite_patch(
                buf,
                sp,
                px,
                py,
                scale=rng.uniform(0.65, 0.95),
                angle=u * 0.55 + rng.uniform(-0.35, 0.35),
                shade=shade * rng.uniform(0.90, 1.10),
                tint=(0.95, 1.02, 0.92),
            )
    return alpha_bleed(buf, 16)


def make_monterey_cypress(src_cells) -> np.ndarray:
    """Cell 12: Wind-sculpted Monterey cypress from real conifer foliage + gnarled bark."""
    rng = np.random.default_rng(1212)
    buf = np.zeros((CELL, CELL, 4), dtype=np.float32)
    bark = (0.56, 0.54, 0.50)

    # Leaning wind-curved gnarled trunk & forks (with organic bark grain)
    trunk = [(186, 378), (189, 326), (179, 274), (186, 226), (206, 180), (222, 134)]
    w = 12.5
    for a, b in zip(trunk, trunk[1:]):
        stamp_segment(buf, a[0], a[1], b[0], b[1], w, w * 0.78, bark)
        w *= 0.78

    limbs = [
        [(182, 268), (138, 232), (92, 198), (58, 178)],
        [(184, 240), (150, 190), (118, 146), (86, 128)],
        [(194, 210), (242, 182), (288, 158), (324, 146)],
        [(204, 186), (254, 144), (296, 118)],
        [(214, 152), (174, 108), (136, 90)],
        [(220, 136), (248, 96), (272, 82)],
    ]
    canopy_centers = []
    for pts in limbs:
        lw = 5.8
        for a, b in zip(pts, pts[1:]):
            stamp_segment(buf, a[0], a[1], b[0], b[1], lw, lw * 0.72, bark)
            lw *= 0.72
        canopy_centers.append(pts[-1])
        canopy_centers.append(pts[-2])

    sprigs = extract_foliage_sprigs(
        [src_cells[4], src_cells[6], src_cells[7], src_cells[14]],
        [
            (35, 35, 250, 150),
            (40, 40, 265, 145),
            (115, 45, 340, 155),
            (55, 70, 290, 200),
        ],
    )
    pads = canopy_centers + [(198, 74), (146, 102), (256, 102), (114, 156), (296, 146)]
    for cx, cy in pads:
        for layer, shade in ((0, 0.72), (1, 1.02)):
            for _ in range(3):
                sp = sprigs[int(rng.integers(0, len(sprigs)))]
                composite_patch(
                    buf,
                    sp,
                    cx + rng.uniform(-24, 24),
                    cy + rng.uniform(-12, 10) - layer * 6,
                    scale=rng.uniform(0.42, 0.62),
                    angle=rng.uniform(-0.20, 0.20),
                    shade=shade * rng.uniform(0.88, 1.12),
                )
    return alpha_bleed(buf, 16)


def make_ice_plant() -> np.ndarray:
    """Cell 19: Low trailing coastal ice plant mat with fleshy leaves & blooms."""
    rng = np.random.default_rng(1919)
    buf = np.zeros((CELL, CELL, 4), dtype=np.float32)

    # Dense spreading succulent mat near bottom half of cell
    for layer, (count, shade) in enumerate([(70, 0.50), (95, 0.76), (85, 0.92)]):
        for _ in range(count):
            x = rng.uniform(28, CELL - 28)
            arch = 1.0 - ((x - CELL * 0.5) / (CELL * 0.52)) ** 2
            y = CELL * (0.94 - rng.uniform(0.04, 0.44) * max(0.25, arch))
            ang = -math.pi * 0.5 + rng.uniform(-1.25, 1.25)
            rx = rng.uniform(16.0, 30.0)
            ry = rng.uniform(4.2, 7.2)
            val = np.clip(shade * rng.uniform(0.86, 1.12), 0.25, 0.95)
            # Slightly fleshy blue-green / warm bronze tips
            warm = rng.uniform(0.0, 0.25)
            col = (val * (0.78 + warm * 0.45), val * (0.96 - warm * 0.12), val * (0.72 - warm * 0.20))
            stamp_ellipse(buf, x, y, rx, ry, ang, col, alpha=0.96, soft=0.18)

    # Delicate coastal magenta & pale yellow daisy-like ice plant blooms
    for _ in range(26):
        x = rng.uniform(46, CELL - 46)
        arch = 1.0 - ((x - CELL * 0.5) / (CELL * 0.48)) ** 2
        y = CELL * (0.84 - rng.uniform(0.08, 0.36) * max(0.3, arch))
        magenta = rng.random() < 0.72
        petal_col = (0.95, 0.42, 0.74) if magenta else (0.98, 0.90, 0.42)
        for p in range(9):
            a = (p / 9.0) * math.tau + rng.uniform(-0.1, 0.1)
            stamp_ellipse(buf, x + math.cos(a) * 6.5, y + math.sin(a) * 4.5, 6.2, 2.2, a, petal_col, alpha=0.95, soft=0.22)
        stamp_ellipse(buf, x, y, 3.6, 3.0, 0.0, (0.96, 0.86, 0.34), alpha=0.98, soft=0.20)
    return alpha_bleed(buf, 16)


def main():
    src_path = BACKUP_PATH if os.path.exists(BACKUP_PATH) else OUT_PATH
    orig = load_rgba(src_path)
    if not os.path.exists(BACKUP_PATH):
        os.makedirs(os.path.dirname(BACKUP_PATH), exist_ok=True)
        save_rgba(BACKUP_PATH, orig)

    oh, ow, _ = orig.shape
    if ow != CELL * COLS or oh not in (CELL * 5, CELL * 6):
        raise ValueError(f"Unexpected atlas size {ow}x{oh}")

    out = np.zeros((CELL * ROWS, CELL * COLS, 4), dtype=np.float32)
    # Copy existing rows 0..4
    copy_h = min(oh, CELL * 5)
    out[:copy_h, :ow] = orig[:copy_h, :ow]

    def put(idx: int, cell: np.ndarray) -> None:
        r, c = divmod(idx, COLS)
        out[r * CELL:(r + 1) * CELL, c * CELL:(c + 1) * CELL] = cell

    def get(idx: int) -> np.ndarray:
        r, c = divmod(idx, COLS)
        return out[r * CELL:(r + 1) * CELL, c * CELL:(c + 1) * CELL].copy()

    # Repair cells 6 & 7 (blown-out pine trunks)
    put(6, fix_pine_trunk(get(6)))
    put(7, fix_pine_trunk(get(7)))

    src_cells = [get(i) for i in range(16)]

    # New row 5 (cells 20..23): photorealistic 3D branch foliage clusters, fronds, crops
    put(20, make_conifer_bough(src_cells))
    put(21, make_broadleaf_cluster(src_cells))
    put(22, make_pinnate_frond())
    put(23, make_crop_cluster(src_cells))

    # Replace weak cells 12 (cypress) and 19 (ice plant)
    put(12, make_monterey_cypress(src_cells))
    put(19, make_ice_plant())

    save_rgba(OUT_PATH, out)
    print(f"Wrote upgraded 4x6 atlas to {OUT_PATH} ({out.shape[1]}x{out.shape[0]})")


if __name__ == "__main__":
    main()
