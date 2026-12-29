"""Build the compact road atlas (relief raster and vector data).

Usage:
  ROUTE_ROOT=/path/to/route_data python3 tool/route/atlas.py [--out assets/atlas]

Reads road.bin, features.json, raw/coast.json, raw/creeks.json, f/*.h and n/*.c from ROUTE_ROOT. Writes:
  - relief.jpg   shaded relief + forest + urban tint + ocean shelf (1344x2176)
  - atlas.bin    compact vector atlas (ATL1): coastlines, islands, creeks,
                 Highway 1 (coarse & fine), spatially-bucketed side roads,
                 intersections/exits, bridges/tunnels, towns, places, landmarks
Use tool/route/postcards.mjs with a game build for the place photographs.
"""
from __future__ import annotations

import argparse
import io
import json
import math
import re
import struct
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as nd
from scipy.spatial import cKDTree

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import ROAD, ROOT, geometry, read

# World bounding box (UTM 10N easting - 500000, 4000000 - northing), metres.
MIN_X, MAX_X = 16384.0, 188416.0
MIN_Z, MAX_Z = -204800.0, 73728.0
PIXEL_M = 128.0
IMG_W = int(round((MAX_X - MIN_X) / PIXEL_M))  # 1344
IMG_H = int(round((MAX_Z - MIN_Z) / PIXEL_M))  # 2176
CELL_SIZE = 4096.0


def slugify(name: str) -> str:
    s = name.lower().replace("’", "").replace("'", "")
    s = re.sub(r"[^a-z0-9]+", "_", s).strip("_")
    return s


def simplify_rdp(pts: np.ndarray, tol: float) -> np.ndarray:
    """Iterative Ramer-Douglas-Peucker simplification for an (N, 2) polyline."""
    n = len(pts)
    if n <= 2:
        return pts
    keep = np.zeros(n, dtype=bool)
    keep[0] = keep[-1] = True
    stack = [(0, n - 1)]
    tol2 = tol * tol
    while stack:
        a, b = stack.pop()
        if b <= a + 1:
            continue
        p0 = pts[a]
        v = pts[b] - p0
        v2 = float(v[0] * v[0] + v[1] * v[1])
        seg = pts[a + 1 : b] - p0
        if v2 < 1e-9:
            d2 = seg[:, 0] ** 2 + seg[:, 1] ** 2
        else:
            t = np.clip((seg[:, 0] * v[0] + seg[:, 1] * v[1]) / v2, 0.0, 1.0)
            proj_x = t * v[0] - seg[:, 0]
            proj_y = t * v[1] - seg[:, 1]
            d2 = proj_x * proj_x + proj_y * proj_y
        idx = int(np.argmax(d2))
        if d2[idx] > tol2:
            mid = a + 1 + idx
            keep[mid] = True
            stack.append((a, mid))
            stack.append((mid, b))
    return pts[keep]


def stitch_coastline(coast_path: Path):
    """Stitch OSM coastline ways into mainland chain + closed islands."""
    ways = read(coast_path)["elements"]
    by_start: dict[int, list[int]] = {}
    for i, w in enumerate(ways):
        by_start.setdefault(w["nodes"][0], []).append(i)

    used = set()
    chains: list[list[int]] = []
    for i, w in enumerate(ways):
        if i in used:
            continue
        chain = [i]
        used.add(i)
        while True:
            end_node = ways[chain[-1]]["nodes"][-1]
            if end_node == ways[chain[0]]["nodes"][0]:
                break
            nxt = [j for j in by_start.get(end_node, []) if j not in used]
            if not nxt:
                break
            chain.append(nxt[0])
            used.add(nxt[0])
        chains.append(chain)

    merged = True
    while merged:
        merged = False
        for a in range(len(chains)):
            if chains[a] is None:
                continue
            end_a = ways[chains[a][-1]]["nodes"][-1]
            start_a = ways[chains[a][0]]["nodes"][0]
            if end_a == start_a:
                continue
            for b in range(len(chains)):
                if b == a or chains[b] is None:
                    continue
                if ways[chains[b][0]]["nodes"][0] == end_a:
                    chains[a].extend(chains[b])
                    chains[b] = None  # type: ignore[assignment]
                    merged = True
                    break

    mainland = None
    islands = []
    for c in chains:
        if c is None:
            continue
        pts = np.vstack(
            [
                geometry(ways[i])[:-1] if k < len(c) - 1 else geometry(ways[i])
                for k, i in enumerate(c)
            ]
        )
        closed = ways[c[0]]["nodes"][0] == ways[c[-1]]["nodes"][-1]
        if not closed:
            if mainland is None or len(pts) > len(mainland):
                mainland = pts
        elif len(pts) >= 4:
            # Signed area in x-east, z-south: islands have negative area.
            area = 0.5 * float(
                np.sum(pts[:-1, 0] * pts[1:, 1] - pts[1:, 0] * pts[:-1, 1])
            )
            # Keep islands inside/near atlas bounds and larger than ~0.015 km^2.
            in_box = (
                pts[:, 0].max() >= MIN_X - 8000
                and pts[:, 0].min() <= MAX_X + 8000
                and pts[:, 1].max() >= MIN_Z - 8000
                and pts[:, 1].min() <= MAX_Z + 8000
            )
            if in_box and abs(area) >= 15000.0:
                islands.append((abs(area), pts))
    islands.sort(key=lambda t: -t[0])
    assert mainland is not None, "Could not find mainland coastline"
    return mainland, [p for _, p in islands]


def build_relief_raster(root: Path, mainland: np.ndarray, islands: list[np.ndarray]) -> Image.Image:
    """Create shaded relief + forest + urban tint + ocean shelf raster."""
    elev = np.full((IMG_H, IMG_W), np.nan, dtype=np.float32)

    # 1. Populate elevation from far tiles (f/*.h: 129x129 @ 64m -> 64x64 @ 128m).
    for path in sorted((root / "f").glob("*.h")):
        ix, iz = map(int, path.stem.split("_"))
        x0 = ix * 8192.0
        z0 = iz * 8192.0
        px0 = int(round((x0 - MIN_X) / PIXEL_M))
        pz0 = int(round((z0 - MIN_Z) / PIXEL_M))
        if px0 + 64 <= 0 or px0 >= IMG_W or pz0 + 64 <= 0 or pz0 >= IMG_H:
            continue
        raw = np.fromfile(path, "<u2").reshape(129, 129).astype(np.float32) * 0.03 - 60.0
        sub = raw[:128, :128].reshape(64, 2, 64, 2).mean((1, 3))
        dx0 = max(0, px0)
        dz0 = max(0, pz0)
        dx1 = min(IMG_W, px0 + 64)
        dz1 = min(IMG_H, pz0 + 64)
        sx0 = dx0 - px0
        sz0 = dz0 - pz0
        elev[dz0:dz1, dx0:dx1] = sub[sz0 : sz0 + (dz1 - dz0), sx0 : sx0 + (dx1 - dx0)]

    # Smoothly taper relief & elevation tint where far DEM tiles end (no Voronoi streaks!).
    has_elev = np.isfinite(elev)
    elev_weight = nd.gaussian_filter(has_elev.astype(np.float32), 16.0)
    # Only fade out completely outside DEM; keep full relief inside DEM.
    elev_weight = np.clip(elev_weight * 1.35 - 0.25, 0.0, 1.0)
    if (~has_elev).any() and has_elev.any():
        idx = nd.distance_transform_edt(~has_elev, return_distances=False, return_indices=True)
        elev_filled = np.where(has_elev, elev, elev[idx[0], idx[1]])
    else:
        elev_filled = np.nan_to_num(elev, nan=0.0)
    # Blend unfilled far inland smoothly toward calm Central/Salinas Valley floor (90m).
    elev = elev_filled * elev_weight + 90.0 * (1.0 - elev_weight)

    # 2. Sample ground-cover classes from near tiles (n/*.c: 256x256 @ 4m -> 8x8 @ 128m).
    forest = np.zeros((IMG_H, IMG_W), dtype=np.float32)
    scrub = np.zeros((IMG_H, IMG_W), dtype=np.float32)
    urban = np.zeros((IMG_H, IMG_W), dtype=np.float32)
    for path in (root / "n").glob("*.c"):
        ix, iz = map(int, path.stem.split("_"))
        x0 = ix * 1024.0
        z0 = iz * 1024.0
        px0 = int(round((x0 - MIN_X) / PIXEL_M))
        pz0 = int(round((z0 - MIN_Z) / PIXEL_M))
        if px0 + 8 <= 0 or px0 >= IMG_W or pz0 + 8 <= 0 or pz0 >= IMG_H:
            continue
        arr = np.fromfile(path, np.uint8)
        if arr.size != 256 * 256 * 4:
            continue
        k = arr.reshape(256, 256, 4)[..., 3]
        f8 = (k == 5).reshape(8, 32, 8, 32).mean((1, 3))
        s8 = (k == 4).reshape(8, 32, 8, 32).mean((1, 3))
        u8 = (k == 6).reshape(8, 32, 8, 32).mean((1, 3))
        dx0 = max(0, px0)
        dz0 = max(0, pz0)
        dx1 = min(IMG_W, px0 + 8)
        dz1 = min(IMG_H, pz0 + 8)
        sx0 = dx0 - px0
        sz0 = dz0 - pz0
        forest[dz0:dz1, dx0:dx1] = f8[sz0 : sz0 + (dz1 - dz0), sx0 : sx0 + (dx1 - dx0)]
        scrub[dz0:dz1, dx0:dx1] = s8[sz0 : sz0 + (dz1 - dz0), sx0 : sx0 + (dx1 - dx0)]
        urban[dz0:dz1, dx0:dx1] = u8[sz0 : sz0 + (dz1 - dz0), sx0 : sx0 + (dx1 - dx0)]

    forest = nd.gaussian_filter(forest, 1.3)
    scrub = nd.gaussian_filter(scrub, 1.5)
    urban = nd.gaussian_filter(urban, 1.4)

    # 3. Rasterize exact ocean mask from mainland coastline + islands.
    mask_img = Image.new("L", (IMG_W, IMG_H), 0)
    draw = ImageDraw.Draw(mask_img)

    def to_px(pts: np.ndarray) -> list[tuple[float, float]]:
        return [
            ((float(p[0]) - MIN_X) / PIXEL_M, (float(p[1]) - MIN_Z) / PIXEL_M)
            for p in pts
        ]

    ocean_poly = (
        to_px(mainland)
        + [(-400.0, IMG_H + 400.0), (-400.0, -400.0)]
    )
    draw.polygon(ocean_poly, fill=255)
    for isl in islands:
        draw.polygon(to_px(isl), fill=0)
    sea = np.asarray(mask_img) > 127

    # 4. Compute hillshade on land.
    land_h = np.where(sea, 0.0, np.maximum(elev, 0.0))
    smooth_h = nd.gaussian_filter(land_h, 1.0)
    dz, dx = np.gradient(smooth_h, PIXEL_M)
    # Exaggerate relief slightly for tactile road-atlas readability.
    exag = 2.4
    nx, ny, nz = -dx * exag, -dz * exag, np.ones_like(dx)
    inv = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    nx *= inv
    ny *= inv
    nz *= inv
    # Sun from NW (-0.65, -0.55, 0.52).
    sun = np.array([-0.65, -0.55, 0.52], dtype=np.float32)
    sun /= np.linalg.norm(sun)
    shade = np.clip(nx * sun[0] + ny * sun[1] + nz * sun[2], 0.0, 1.0)
    # Normalize around neutral light so flats stay bright and warm.
    flat_l = float(sun[2])
    relief_delta = np.clip((shade - flat_l) * 0.58, -0.24, 0.17) * elev_weight

    # 5. Compose California road-atlas paper palette.
    # Base coastal parchment -> golden uplands -> pale sierra ridge.
    h_norm = np.clip(land_h / 1100.0, 0.0, 1.0) * elev_weight
    base_r = 241.0 - 13.0 * h_norm
    base_g = 237.0 - 15.0 * h_norm
    base_b = 225.0 - 23.0 * h_norm

    # Blend scrub (soft olive) and forest (coastal redwood/pine green).
    s_w = np.clip(scrub * 0.58, 0.0, 0.45)
    f_w = np.clip(forest * 0.92, 0.0, 0.78)
    # Also gently suggest wooded mountain slopes inland (> 220m, coastal range).
    inland_woods = (
        np.clip((land_h - 220.0) / 520.0, 0.0, 0.28)
        * elev_weight
        * (1.0 - np.clip(urban * 3.0, 0.0, 1.0))
    )
    f_w = np.clip(np.maximum(f_w, inland_woods), 0.0, 0.78)

    r = base_r * (1.0 - s_w) + 206.0 * s_w
    g = base_g * (1.0 - s_w) + 218.0 * s_w
    b = base_b * (1.0 - s_w) + 190.0 * s_w

    r = r * (1.0 - f_w) + 162.0 * f_w
    g = g * (1.0 - f_w) + 198.0 * f_w
    b = b * (1.0 - f_w) + 158.0 * f_w

    # Blend urban/town footprint tint (warm taupe-cream).
    u_w = np.clip(urban * 0.85, 0.0, 0.65)
    r = r * (1.0 - u_w) + 228.0 * u_w
    g = g * (1.0 - u_w) + 218.0 * u_w
    b = b * (1.0 - u_w) + 202.0 * u_w

    # Apply directional hillshade.
    lit = 1.0 + relief_delta
    r = np.clip(r * lit, 0, 255)
    g = np.clip(g * lit, 0, 255)
    b = np.clip(b * lit, 0, 255)

    # The vector layer draws the entire sea. Fade to the canvas colour
    # before the edge of the survey so no rectangular tile seam shows.
    yy, xx = np.ogrid[:IMG_H, :IMG_W]
    inset = np.minimum(np.minimum(yy, IMG_H-1-yy), np.minimum(xx, IMG_W-1-xx))
    weight = np.clip(inset / 60, 0, 1)
    r, g, b = [base + (c-base)*weight for c, base in zip((r,g,b), (241,237,225))]
    rgb = np.dstack([r, g, b]).astype(np.uint8)
    return Image.fromarray(rgb, mode="RGB")


def assign_stretch(s: float, place_s: dict[str, float]) -> int:
    starts = ("San Francisco", "Sharp Park", "Pillar Point", "Año Nuevo",
              "Watsonville", "Marina", "Garrapata Creek Bridge",
              "Andrew Molera State Park", "Piedras Blancas")
    return sum(s >= place_s[key] for key in starts)


def landmark_icon_for(name: str) -> int:
    """Icon id: 0 none, 1 bridge, 2 lighthouse, 3 tunnel, 4 tower, 5 coaster,
    6 stacks, 7 waterfall, 8 castle, 9 cypress, 10 harbor."""
    low = name.lower()
    if "golden gate" in low or "bixby" in low or "bridge" in low:
        return 1
    if "pigeon point" in low or "point sur" in low or "piedras" in low:
        return 2
    if "devil" in low or "tunnel" in low or "lantos" in low:
        return 3
    if "sutro" in low or "san francisco" in low:
        return 4
    if "santa cruz" in low:
        return 5
    if "moss landing" in low:
        return 6
    if "mcway" in low:
        return 7
    if "hearst" in low or "san simeon" in low:
        return 8
    if "carmel" in low or "lobos" in low or "big sur" in low:
        return 9
    if "el granada" in low or "monterey" in low or "half moon" in low:
        return 10
    return 0


def priority_for(name: str) -> int:
    """Label priority: 3 = always at coast overview, 2 = regional, 1 = local."""
    major = {
        "golden gate bridge",
        "mcway falls",
        "san francisco",
        "pacifica",
        "half moon bay",
        "pigeon point",
        "santa cruz",
        "moss landing",
        "monterey",
        "carmel-by-the-sea",
        "bixby creek bridge",
        "big sur village",
        "ragged point",
        "san simeon",
        "hearst castle road",
    }
    regional = {
        "marin headlands",
        "alcatraz",
        "point lobos",
        "point sur",
        "montara",
        "san gregorio",
        "davenport",
        "capitola",
        "watsonville",
        "castroville",
        "marina",
        "carmel highlands",
        "lucia",
        "gorda",
    }
    low = name.lower()
    if low in major:
        return 3
    if low in regional:
        return 2
    return 1


def extract_intersections(road: np.ndarray, side_roads: list[dict]) -> list[dict]:
    """Find named side roads meeting Highway 1, deduplicated along s."""
    # Subsample road every 16m for fast KDTree lookup.
    sub = road[::4]
    tree = cKDTree(np.column_stack((sub["x"], sub["z"])))
    raw_hits = []
    for w in side_roads:
        name = (w.get("name") or "").strip()
        if not name:
            continue
        low = name.lower()
        # Skip generic highway self-labels.
        if low in {
            "highway 1",
            "cabrillo highway",
            "coast highway",
            "pacific coast highway",
            "state route 1",
            "california state route 1",
        }:
            continue
        pts = np.asarray(w["points"], dtype=np.float64)
        if len(pts) < 2:
            continue
        dists, idxs = tree.query(pts, k=1)
        best = int(np.argmin(dists))
        if dists[best] > 26.0:
            continue
        ri = int(idxs[best])
        s_val = float(ri * 16.0)
        rx, rz = float(sub["x"][ri]), float(sub["z"][ri])
        hdg = float(sub["heading"][ri])
        # Determine which side the cross road departs toward (left=-1, right=1, both=0).
        right_x, right_z = math.cos(hdg), math.sin(hdg)
        far_i = int(np.argmax(dists))
        vx, vz = float(pts[far_i, 0] - rx), float(pts[far_i, 1] - rz)
        side = 1 if (vx * right_x + vz * right_z) > 0 else -1
        wc = int(w.get("widthClass", 0))
        raw_hits.append((s_val, rx, rz, name, side, wc))

    # Deduplicate same street name within 350m, keeping highest widthClass.
    raw_hits.sort(key=lambda t: (t[0], -t[5]))
    out = []
    seen: dict[str, float] = {}
    for s_val, rx, rz, name, side, wc in raw_hits:
        prev = seen.get(name.lower())
        if prev is not None and abs(s_val - prev) < 350.0:
            continue
        # Avoid cluttering with too many tiny unnamed-feel alleys; keep wc >= 1 or spaced >= 450m.
        if wc == 0 and out and abs(s_val - out[-1]["s"]) < 450.0:
            continue
        seen[name.lower()] = s_val
        out.append(
            dict(s=s_val, x=rx, z=rz, name=name, side=side, widthClass=wc)
        )
    return out


def pack_atlas_binary(
    out_path: Path,
    mainland: np.ndarray,
    islands: list[np.ndarray],
    creeks: list[np.ndarray],
    road: np.ndarray,
    side_roads: list[dict],
    intersections: list[dict],
    bridges: list[dict],
    tunnels: list[dict],
    towns: list[dict],
    places: list[dict],
    landmarks: list[dict],
):
    """Write ATL1 compact binary vector atlas."""
    buf = io.BytesIO()

    def write_u16(v: int):
        buf.write(struct.pack("<H", v))

    def write_u32(v: int):
        buf.write(struct.pack("<I", v))

    def write_f32(v: float):
        buf.write(struct.pack("<f", v))

    def write_str(s: str):
        b = s.encode("utf-8")
        write_u16(len(b))
        buf.write(b)

    def write_poly_f32(pts: np.ndarray):
        write_u32(len(pts))
        buf.write(np.asarray(pts, dtype="<f4").tobytes())

    # Header: magic + bounds.
    buf.write(b"ATL1")
    buf.write(struct.pack("<4f", MIN_X, MIN_Z, MAX_X, MAX_Z))

    # 1. Coastline coarse (110m) & fine (14m).
    # Clip mainland to slightly outside atlas bounds to keep size lean.
    def clip_margin(pts: np.ndarray, pad: float = 35000.0) -> np.ndarray:
        in_b = (
            (pts[:, 0] >= MIN_X - pad)
            & (pts[:, 0] <= MAX_X + pad)
            & (pts[:, 1] >= MIN_Z - pad)
            & (pts[:, 1] <= MAX_Z + pad)
        )
        if not in_b.any():
            return pts
        idx = np.flatnonzero(in_b)
        a = max(0, int(idx[0]) - 2)
        b = min(len(pts), int(idx[-1]) + 3)
        return pts[a:b]

    m_clip = clip_margin(mainland)
    m_coarse = simplify_rdp(m_clip, 110.0)
    m_fine = simplify_rdp(m_clip, 14.0)
    write_poly_f32(m_coarse)
    write_poly_f32(m_fine)

    # Islands: coarse (80m, only larger ones > 0.15 km^2) & fine (14m, all kept).
    isl_coarse = [simplify_rdp(p, 80.0) for p in islands[:18]]
    isl_fine = [simplify_rdp(p, 14.0) for p in islands]
    write_u16(len(isl_coarse))
    for p in isl_coarse:
        write_poly_f32(p)
    write_u16(len(isl_fine))
    for p in isl_fine:
        write_poly_f32(p)

    # 2. Creeks.
    c_simp = [simplify_rdp(p, 25.0) for p in creeks if len(p) >= 2]
    write_u16(len(c_simp))
    for p in c_simp:
        write_poly_f32(p)

    # 3. Highway 1 coarse (~180m) & fine (~16m), stored as (x, z, s) float32.
    s_all = np.arange(len(road), dtype=np.float32) * 4.0
    hw_pts = np.column_stack((road["x"], road["z"], s_all)).astype("<f4")
    coarse_idx = list(range(0, len(hw_pts), 45))
    if coarse_idx[-1] != len(hw_pts) - 1:
        coarse_idx.append(len(hw_pts) - 1)
    fine_idx = list(range(0, len(hw_pts), 4))
    if fine_idx[-1] != len(hw_pts) - 1:
        fine_idx.append(len(hw_pts) - 1)

    hw_coarse = hw_pts[coarse_idx]
    hw_fine = hw_pts[fine_idx]
    write_u32(len(hw_coarse))
    buf.write(hw_coarse.tobytes())
    write_u32(len(hw_fine))
    buf.write(hw_fine.tobytes())

    # 4. Side roads spatially bucketed by 4096m grid cell.
    # Quantize vertex offsets relative to cell origin at 1m resolution (int16).
    cells: dict[tuple[int, int], list[tuple[int, np.ndarray]]] = {}
    for w in side_roads:
        pts = np.asarray(w["points"], dtype=np.float64)
        if len(pts) < 2:
            continue
        wc = min(4, max(0, int(w.get("widthClass", 0))))
        simp = simplify_rdp(pts, 4.0 if wc >= 2 else 6.0)
        if len(simp) < 2:
            continue
        # Assign to every cell the road's bounding box touches (usually 1).
        cx0 = int(math.floor(simp[:, 0].min() / CELL_SIZE))
        cx1 = int(math.floor(simp[:, 0].max() / CELL_SIZE))
        cz0 = int(math.floor(simp[:, 1].min() / CELL_SIZE))
        cz1 = int(math.floor(simp[:, 1].max() / CELL_SIZE))
        # Cap huge span outliers just in case.
        if (cx1 - cx0) > 4 or (cz1 - cz0) > 4:
            cx0 = cx1 = int(math.floor(simp[:, 0].mean() / CELL_SIZE))
            cz0 = cz1 = int(math.floor(simp[:, 1].mean() / CELL_SIZE))
        for cx in range(cx0, cx1 + 1):
            for cz in range(cz0, cz1 + 1):
                ox, oz = cx * CELL_SIZE, cz * CELL_SIZE
                rel = np.round(simp - np.array([ox, oz])).astype(np.int32)
                if np.abs(rel).max() > 32000:
                    continue
                cells.setdefault((cx, cz), []).append((wc, rel.astype("<i2")))

    write_f32(CELL_SIZE)
    write_u32(len(cells))
    for (cx, cz), items in sorted(cells.items()):
        buf.write(struct.pack("<hhH", cx, cz, len(items)))
        for wc, rel in items:
            buf.write(struct.pack("<BH", wc, len(rel)))
            buf.write(rel.tobytes())

    # 5. Intersections / exits.
    write_u16(len(intersections))
    for it in intersections:
        buf.write(
            struct.pack(
                "<fffbB",
                float(it["s"]),
                float(it["x"]),
                float(it["z"]),
                int(it["side"]),
                int(it["widthClass"]),
            )
        )
        write_str(it["name"])

    # 6. Notable bridges & tunnels.
    # kind: 0 = bridge, 1 = arch bridge, 2 = tunnel.
    structures = []
    for t in tunnels:
        structures.append(
            dict(
                s0=float(t["start"]),
                s1=float(t["end"]),
                name=t.get("name") or "Tunnel",
                kind=2,
            )
        )
    for b in bridges:
        name = (b.get("name") or "").strip()
        is_arch = b.get("type") == "arch" or b.get("arch") is True
        length = float(b["end"]) - float(b["start"])
        generic = name.lower() in {
            "",
            "highway 1 bridge",
            "cabrillo highway bridge",
            "cabrillo highway south bridge",
        }
        if is_arch or (not generic and length >= 45.0) or length >= 140.0:
            structures.append(
                dict(
                    s0=float(b["start"]),
                    s1=float(b["end"]),
                    name=name if not generic else "Coastal Bridge",
                    kind=1 if is_arch else 0,
                )
            )
    structures.sort(key=lambda d: d["s0"])
    write_u16(len(structures))
    for st in structures:
        mid_i = min(len(road) - 1, max(0, int(round((st["s0"] + st["s1"]) * 0.5 / 4.0))))
        buf.write(
            struct.pack(
                "<ffffB",
                st["s0"],
                st["s1"],
                float(road["x"][mid_i]),
                float(road["z"][mid_i]),
                int(st["kind"]),
            )
        )
        write_str(st["name"])

    # 7. Towns.
    write_u16(len(towns))
    for t in towns:
        s0, s1 = float(t["start"]), float(t["end"])
        mid_i = min(len(road) - 1, max(0, int(round((s0 + s1) * 0.5 / 4.0))))
        buf.write(
            struct.pack(
                "<ffff",
                s0,
                s1,
                float(road["x"][mid_i]),
                float(road["z"][mid_i]),
            )
        )
        write_str(t["name"])

    # 8. Places.
    write_u16(len(places))
    for p in places:
        buf.write(
            struct.pack(
                "<fffBBB",
                float(p["s"]),
                float(p["x"]),
                float(p["z"]),
                int(p["stretch"]),
                int(p["icon"]),
                int(p["priority"]),
            )
        )
        write_str(p["name"])
        write_str(p["description"])
        write_str(p["slug"])

    # 9. Extra map-only landmarks (e.g. Golden Gate, Sutro Tower, Point Lobos, McWay Falls).
    write_u16(len(landmarks))
    for lm in landmarks:
        buf.write(
            struct.pack(
                "<fffBB",
                float(lm["s"]),
                float(lm["x"]),
                float(lm["z"]),
                int(lm["icon"]),
                int(lm["stretch"]),
            )
        )
        write_str(lm["name"])

    data = buf.getvalue()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_bytes(data)
    return len(data), len(m_coarse), len(m_fine), len(cells)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--route", type=Path, default=ROOT)
    parser.add_argument(
        "--out",
        type=Path,
        default=Path(__file__).resolve().parents[2] / "assets" / "atlas",
    )
    args = parser.parse_args()
    root = args.route
    out = args.out
    out.mkdir(parents=True, exist_ok=True)

    road = np.fromfile(root / "road.bin", ROAD)
    features = read(root / "features.json")
    mainland, islands = stitch_coastline(root / "raw" / "coast.json")

    creeks = []
    creeks_path = root / "raw" / "creeks.json"
    if creeks_path.exists():
        for w in read(creeks_path).get("elements", []):
            if "geometry" in w and len(w["geometry"]) >= 2:
                creeks.append(geometry(w))

    # Build enriched places list.
    raw_places = features.get("places", [])
    place_s = {p["name"]: float(p["s"]) for p in raw_places}
    places = []
    for p in raw_places:
        s_val = float(p["s"])
        ri = min(len(road) - 1, max(0, int(round(s_val / 4.0))))
        name = p["name"]
        places.append(
            dict(
                s=s_val,
                x=float(p.get("x", road["x"][ri])),
                z=float(p.get("z", road["z"][ri])),
                heading=float(road["heading"][ri]),
                name=name,
                description=p.get("description", ""),
                slug=slugify(name),
                stretch=assign_stretch(s_val, place_s),
                icon=landmark_icon_for(name),
                priority=priority_for(name),
            )
        )

    # Most landmarks are map pins in features.json. Only the off-route
    # tower and boardwalk need separate coordinates.
    from common import world
    by_name = {p["name"]: p for p in places}
    landmarks = [by_name[name] for name in (
        "Golden Gate Bridge", "Devil’s Slide", "Pigeon Point", "Moss Landing",
        "Point Lobos", "Bixby Creek Bridge", "Point Sur", "McWay Falls",
        "Piedras Blancas", "Hearst Castle")]
    for name, anchor, icon, lon, lat in [
        ("Sutro Tower", "19th Avenue", 4, -122.4528, 37.7552),
        ("Santa Cruz Boardwalk", "Santa Cruz", 5, -122.0180, 36.9641),
    ]:
        x, z = world(lon, lat)
        landmarks.append(dict(by_name[anchor], name=name, icon=icon, x=x, z=z))

    intersections = extract_intersections(road, features.get("sideRoads", []))
    print(f"Extracted {len(intersections)} named intersections/exits")

    relief_img = build_relief_raster(root, mainland, islands)
    relief_path = out / "relief.jpg"
    relief_img.save(relief_path, "JPEG", quality=84, optimize=True)
    relief_bytes = relief_path.stat().st_size

    bin_bytes, mc, mf, n_cells = pack_atlas_binary(
        out / "atlas.bin",
        mainland,
        islands,
        creeks,
        road,
        features.get("sideRoads", []),
        intersections,
        features.get("bridges", []),
        features.get("tunnels", []),
        features.get("towns", []),
        places,
        landmarks,
    )

    thumbs_bytes = sum(p.stat().st_size for p in (out / "places").glob("*.jpg"))
    total = relief_bytes + bin_bytes + thumbs_bytes
    print(
        f"Atlas built in {out}:\n"
        f"  relief.jpg : {relief_bytes / 1024:.1f} KB ({IMG_W}x{IMG_H})\n"
        f"  atlas.bin  : {bin_bytes / 1024:.1f} KB (coast {mc}/{mf} pts, {n_cells} road cells)\n"
        f"  places/    : {thumbs_bytes / 1024:.1f} KB ({len(places)} postcards)\n"
        f"  TOTAL      : {total / (1024 * 1024):.2f} MB (budget < 6.00 MB)"
    )


if __name__ == "__main__":
    main()
