"""Rebuild the northern tiles on a copy of the Lake Street release.

ROUTE_ROOT must point to the copy under next/. Read old stations from the
original every time so rerunning the build can never shift a building twice.
"""
import os
import subprocess
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np
from scipy.ndimage import map_coordinates
from scipy.spatial import cKDTree

import buildings
import tiles
from common import ROOT, ROAD, dump, put, read
from sources import plan


def name(tile):
    return "%d_%d" % tile


def produce(fn, jobs):
    results, failed = tiles.run(fn, jobs, fn.__name__)
    if failed:
        raise ValueError(f"{fn.__name__} failed on {list(failed)}")
    return results


def fit(grid, road, focus=None, folder="n"):
    """Cut/fill the two approaches, keeping the natural ground at crossings."""
    tree = cKDTree(np.column_stack((road["x"], road["z"])))
    for i, j in grid:
        x0, z0 = i * 1024, j * 1024
        nearby = tree.query_ball_point([x0 + 512, z0 + 512], 740)
        if not nearby:
            continue
        path = ROOT / folder / (name((i, j)) + ".h")
        if not path.exists():
            continue
        h = np.fromfile(path, "<u2").reshape(513, 513)
        # Only sample a narrow strip. Project to the tangent at the nearest
        # station, including the grade so interpolation preserves the hill.
        r = road[nearby]
        if focus is not None:
            r = r[focus.query(np.column_stack((r["x"], r["z"])))[0] < 18]
            if not len(r):
                continue
        offsets = np.arange(-6, 7)
        x = np.rint((r["x"] - x0) / 2).astype(int)[:, None, None] + offsets[None, :, None]
        z = np.rint((r["z"] - z0) / 2).astype(int)[:, None, None] + offsets[None, None, :]
        x, z = np.broadcast_arrays(x, z)
        inside = (x >= 0) & (x <= 512) & (z >= 0) & (z <= 512)
        z, x = np.divmod(np.unique(z[inside] * 513 + x[inside]), 513)
        xy = np.column_stack((x0 + 2 * x, z0 + 2 * z))
        dist, k = tree.query(xy)
        r = road[k]
        dx, dz = xy[:, 0] - r["x"], xy[:, 1] - r["z"]
        along = dx * np.sin(r["heading"]) - dz * np.cos(r["heading"])
        target = r["y"] + r["grade"] * along
        mix = np.clip((11 - dist) / 7, 0, 1) * np.isin(r["kind"], [0, 3])
        if focus is not None:
            mix *= np.clip((14 - focus.query(xy)[0]) / 10, 0, 1)
        h[z, x] = np.rint(h[z, x] * (1 - mix) + mix * ((target + 60) / .025))
        put(path, h.tobytes())


def fit_coast():
    """Correct isolated cuts and abutments in the existing 2 m ground grids.

    Sample from the published terrain, not the DEM. This also catches void
    filling and pond processing. Limit grading to the immediate neighbourhood
    of the discrepancy and process both sides of every tile boundary.
    """
    from check import road_samples

    south, north = [np.fromfile(ROOT / f, ROAD) for f in ("road.bin", "north.bin")]
    misses = []
    for (i, j), groups in road_samples(south, north).items():
        raw = np.fromfile(ROOT / "n" / f"{i}_{j}.h", "<u2").reshape(513, 513)
        for _, _, r in groups:
            x, z = r["x"], r["z"]
            height = map_coordinates(raw, [(z - j * 1024) / 2, (x - i * 1024) / 2], order=1)
            bad = abs(height * .025 - 60 - r["y"]) > 1
            if bad.any():
                misses.extend(zip(x[bad], z[bad]))
    if misses:
        cells = {(int((x + dx) // 1024), int((z + dz) // 1024))
                 for x, z in misses for dx in (-15, 15) for dz in (-15, 15)}
        print("Fitting at-grade cuts", len(misses), "stations across", len(cells), "tiles")
        fit(cells, np.concatenate((south, north)), cKDTree(misses))


def footprints(grid, delta):
    additions = buildings.group("gate")
    with ProcessPoolExecutor(min(4, int(os.getenv("HEAVY_JOBS", "4")))) as pool:
        print("Gate footprints", sum(pool.map(buildings.write_tile, additions.items())))
    for src in (ROOT.parent / "n").glob("*.b"):
        dest = ROOT / "n" / src.name
        # The new query overlaps the previous northernmost blocks. A current
        # outline owns its station in the overlap, including real off-road pins.
        rows = read(dest) if src.stem in grid else []
        seen = {str(row["polygon"]) for row in rows}
        for old in read(src):
            if str(old["polygon"]) not in seen:
                rows.append({**old, "s": old["s"] + delta})
        dump(dest, sorted(rows, key=lambda row: row["s"]))
    subprocess.run([sys.executable, str(Path(__file__).with_name("houses.py"))], check=True, timeout=600)


def build():
    if ROOT.name != "next":
        raise ValueError("Use a staging directory named next")
    import ponds

    old = ROOT.parent
    index = read(old / "index.json")
    meta = read(ROOT / "road.json")
    south = np.fromfile(ROOT / "road.bin", ROAD)
    lake = meta["lakeStreet"] // 4
    original = np.fromfile(old / "road.bin", ROAD)
    for key in ("x", "z"):
        np.testing.assert_array_equal(south[key][lake:], original[key])
    grid = plan("gate")
    near = produce(tiles.near, grid["n"])
    stats = {}
    for key, (info, stat) in near.items():
        stats[key] = stat
        index["near"][key] = info
        for ext in (".h", ".c", ".p"):
            (ROOT / "raw" / "dry" / (key + ext)).unlink(missing_ok=True)
        (ROOT / "n" / (key + ".w")).unlink(missing_ok=True)
        _, count, _ = ponds.work(key)
        info.update(ponds=count, plants=(ROOT / "n" / (key + ".p")).stat().st_size // 12)
    north = np.fromfile(ROOT / "north.bin", ROAD)
    first = meta["northSections"][0]
    join = np.argmin(np.hypot(north["x"][:first["count"]] - south["x"][lake],
                              north["z"][:first["count"]] - south["z"][lake]))
    fit(grid["n"], np.concatenate([south[:lake], north[:join]]))
    shift = tiles.transfers(grid["f"], stats)
    far = produce(tiles.far, [(*t, shift[t]) for t in grid["f"]])
    for key, (info,) in far.items():
        index["far"][key] = info
    index["credits"].append("Bay bathymetry: NOAA National Centers for Environmental Information")
    dump(ROOT / "index.json", index)
    footprints(near, lake * 4)
    fit_coast()


if __name__ == "__main__":
    build()
