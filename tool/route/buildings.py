"""Project OSM footprints to their near tiles. Sample roof interiors in the photo."""

import argparse
import os
import re
from concurrent.futures import ProcessPoolExecutor
from functools import lru_cache

import numpy as np
from common import RAW, ROOT, dump, geographic, geometry, read
from footprints import intervals
from PIL import Image, ImageDraw
from scipy import ndimage as nd
from scipy.spatial import cKDTree
from sources import plan, route_points


def rings(members):
    """Join all the fragments of an outer or inner ring, in either direction."""
    parts = [list(m["geometry"]) for m in members]
    while parts:
        poly = parts.pop()
        while poly[-1] != poly[0]:
            for k, p in enumerate(parts):
                if p[-1] == poly[-1]:
                    p.reverse()
                if p[0] == poly[-1]:
                    poly.extend(parts.pop(k)[1:])
                    break
            else:
                raise ValueError("open ring")
        yield geometry({"geometry": poly})[:-1]


def outlines(stage):
    objects = {}
    for key, _ in intervals(stage):
        for item in read(RAW / (key + ".json"))["elements"]:
            objects[item["type"], item["id"]] = item
    used = set()
    for (typ, ident), item in objects.items():
        if typ != "relation" or item["tags"].get("building") == "no":
            continue
        members = [m for m in item["members"] if m["type"] == "way"]
        outer = [m for m in members if m["role"] in ("outer", "outline", "")]
        inner = [m for m in members if m["role"] == "inner"]
        if not outer:
            # Hospital relation 8107345 only has a courtyard member. Its
            # independently tagged outline is way 569205134.
            if ident == 8107345 and ("way", 569205134) in objects:
                print("OSM relation 8107345 uses separately mapped outer 569205134")
                outer = [dict(objects["way", 569205134], ref=569205134)]
            else:
                print("OSM relation without an outline", ident, item["tags"].get("type"))
                continue
        try:
            polygons = list(rings(outer))
            holes = list(rings(inner))
        except ValueError as e:
            raise ValueError(f"relation {ident}: {e}") from e
        used.update(m["ref"] for m in outer)
        for polygon in polygons:
            yield ident, polygon, holes, item["tags"]
    for (typ, ident), item in objects.items():
        if typ == "way" and ident not in used and item["tags"].get("building") != "no":
            xy = geometry(item)
            if not np.array_equal(xy[0], xy[-1]):
                print("OSM open outline, closing", ident)
            else:
                xy = xy[:-1]
            yield ident, xy, [], item["tags"]


def numeric(value):
    n = re.match(r"\s*(\d+(?:[.,]\d+)?)", str(value))
    return float(n[1].replace(",", ".")) if n else 0.0


def height(tags, area):
    value = str(tags.get("height", tags.get("building:height", ""))).lower()
    measured = numeric(value)
    if measured:
        if any(unit in value for unit in ("ft", "feet", "'")):
            measured *= 0.3048
            if "'" in value:
                measured += numeric(value.split("'")[1]) * 0.0254
        elif "cm" in value:
            measured *= 0.01
        return round(measured, 2)
    levels = numeric(tags.get("building:levels"))
    if levels:
        return round(levels * 3.1 + numeric(tags.get("roof:height")), 2)
    if tags["building"] in ("garage", "shed", "carport", "garages"):
        return 3.0
    if area < 45:
        return 3.2
    if area < 170:
        return 4.5
    if area < 400:
        return 6.4
    return 9.0 if area < 1300 else 12.0


def footprint(poly):
    # Shift the coordinates to keep the centroid stable in double precision.
    origin = poly[0]
    p = poly - origin
    q = np.roll(p, -1, axis=0)
    cross = p[:, 0] * q[:, 1] - p[:, 1] * q[:, 0]
    if abs(cross.sum()) < 0.02:
        return 0, None
    return abs(cross.sum()) / 2, origin + ((p + q) * cross[:, None]).sum(0) / (3 * cross.sum())


def near_road(poly, center, d, tree):
    if d <= 700:
        return True
    if d > 701 + np.linalg.norm(poly - center, axis=1).max():
        return False
    # Test the edges of large footprints that straddle the 700 m limit.
    for p, q in zip(poly, np.roll(poly, -1, axis=0)):
        length = max(1, int(np.ceil(np.linalg.norm(q - p) / 4)))
        if tree.query(np.linspace(p, q, length, endpoint=False))[0].min() <= 700:
            return True
    return False


def group(stage):
    grid = {cell: [] for cell in plan(stage)["n"]}
    road = route_points("all")
    tree = cKDTree(road)
    urban = np.zeros(len(road), dtype=bool)
    for town in read(ROOT / "features.json")["towns"]:
        if town["name"] not in ("Davenport", "Big Sur Village", "Carmel Highlands"):
            urban[town["start"] // 4 : town["end"] // 4] = True
    for ident, poly, holes, tags in outlines(stage):
        area, c = footprint(poly)
        if not area:
            print("Degenerate outline", ident)
            continue
        key = tuple(map(int, c // 1024))
        d, k = tree.query(c)
        if not near_road(poly, c, d, tree):
            continue
        if key not in grid:
            if stage == "all":
                raise ValueError(f"Building {ident} outside near tile grid")
            continue
        pitched = tags.get("roof:shape")
        if pitched:
            pitched = pitched not in ("flat", "terrace")
        else:
            pitched = tags["building"] in ("house", "detached", "bungalow", "cabin", "barn") or (
                tags["building"] in ("residential", "yes") and area < 220 and not urban[k]
            )
        record = dict(
            polygon=poly.round(2).tolist(),
            height=height(tags, area),
            s=int(k * 4),
            pitched=bool(pitched),
            city=bool(urban[k]),
        )
        grid[key].append((record, holes))
    return grid


@lru_cache(6)
def crop(path):
    with Image.open(path) as im:
        return np.array(im.convert("RGBA"))


def photo(i, j):
    """Reproject NAIP independently of the renderer tile resolution or availability."""
    folder = RAW / "naip"
    entries = read(folder / f"{i // 2}_{j // 2}.json")
    out = np.zeros((1024, 1024, 3), np.uint8)
    # The geographic transform is nearly affine within 32 m.
    t = np.arange(0, 1025, 32) + 0.5
    lon, lat = geographic(i * 1024 + t[None, :], j * 1024 + t[:, None])
    grid = np.indices((1024, 1024), dtype=np.float32) / 32
    lon, lat = [nd.map_coordinates(v, grid, order=1) for v in (lon, lat)]
    for filename, (w, s, e, n) in entries:
        mask = (lon > w) & (lon < e) & (lat > s) & (lat < n) & (out.max(2) == 0)
        if mask.any():
            pixels = crop(folder / filename)
            x = ((lon[mask] - w) / (e - w) * pixels.shape[1]).astype(int)
            z = ((n - lat[mask]) / (n - s) * pixels.shape[0]).astype(int)
            rgb = pixels[z, x]
            out[mask] = np.where(rgb[:, 3:] != 0, rgb[:, :3], 0)
    return out


def roof_color(img, base, record, holes):
    poly = np.array(record["polygon"]) - base
    lo = np.clip(np.floor(poly.min(0)).astype(int), 0, 1023)
    hi = np.clip(np.ceil(poly.max(0)).astype(int), 1, 1024)
    mask = Image.new("L", tuple(hi - lo))
    pen = ImageDraw.Draw(mask)
    pen.polygon([tuple(p) for p in poly - lo], fill=1)
    for h in holes:
        pen.polygon([tuple(p) for p in h - base - lo], fill=0)
    inside = np.asarray(mask) > 0
    inset = nd.binary_erosion(inside)
    if inset.sum() > 6:
        inside = inset
    area = img[lo[1] : hi[1], lo[0] : hi[0]]
    values = area[inside].astype(int)
    values = values[values.max(axis=1) > 0]
    if not len(values):
        # Very small roofs, courtyards and thin polygons can miss pixel centres.
        values = area.reshape(-1, 3)
        values = values[values.max(axis=1) > 0].astype(int)
    if not len(values):
        raise ValueError(f"No roof pixels at s={record['s']}, tile {base // 1024}")
    unshaded = values[(values.max(1) > 38) & (values[:, 1] < values[:, 0] * 1.13 + 6)]
    if len(unshaded) > len(values) * 0.2:
        values = unshaded
    return "#%02x%02x%02x" % tuple(np.median(values, axis=0).astype(int))


def write_tile(job):
    (i, j), features = job
    tile = ROOT / "n" / f"{i}_{j}.b"
    if features:
        img = photo(i, j)
        origin = np.array([i, j]) * 1024
        for row, holes in features:
            row["roofColor"] = roof_color(img, origin, row, holes)
    dump(tile, sorted([row for row, _ in features], key=lambda r: r["s"]))
    return len(features)


def build(stage):
    grid = group(stage)
    print(stage, len(grid), "tiles", sum(map(len, grid.values())), "buildings", flush=True)
    jobs = min(4, int(os.getenv("HEAVY_JOBS", "4")))
    with ProcessPoolExecutor(jobs) as pool:
        counts = list(pool.map(write_tile, sorted(grid.items()), chunksize=4))
    print(f"{sum(counts)} footprints in {sum(v > 0 for v in counts)} populated tiles")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("stage", choices=["gate", "bigsur", "all"])
    build(parser.parse_args().stage)
