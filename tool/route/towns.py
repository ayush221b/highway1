"""Build contract v1 town tiles from the route, OSM, SF and USGS surveys."""

import argparse
import json
import math
import os
import re
import struct
from collections import Counter, defaultdict
from functools import lru_cache
from pathlib import Path

import numpy as np
import rasterio
import shapely as g
from common import RAW, ROAD, ROOT, dump, geographic, geometry, put, read, world
from PIL import Image, ImageDraw
from scipy import ndimage as nd
from scipy.spatial import cKDTree
from shapely import LineString, Point, Polygon, STRtree, box
from town_sources import (
    CACHE,
    SAMPLE,
    additional_osm,
    hag_chunks,
    places,
    population,
    sf,
)


def number(value, default=0):
    match = re.match(r"\s*(\d+(?:\.\d+)?)", str(value))
    return float(match[1]) if match else default


def metres(value, default=0):
    x = number(value, default)
    if re.search(r"['′]|\bfeet|ft", str(value)):
        x *= 0.3048
    return x


def origin(key):
    return np.array(key.split("_"), dtype=int) * 1024


def key_at(x, z):
    return f"{math.floor(x / 1024)}_{math.floor(z / 1024)}"


def objects(geom, kind):
    if geom.is_empty:
        return
    if isinstance(geom, kind):
        yield geom
    elif hasattr(geom, "geoms"):
        for part in geom.geoms:
            yield from objects(part, kind)


def polygon(p):
    if len(p) < 3:
        return None
    poly = Polygon(p)
    if poly.is_valid:
        return poly
    return max(objects(g.make_valid(poly), Polygon), key=lambda a: a.area, default=None)


def pairs(line, base):
    xy = np.rint((np.asarray(line.coords) - base) * 10).astype(int)
    xy = xy[np.r_[True, np.any(np.diff(xy, axis=0) != 0, axis=1)]]
    return [v // 10 if v % 10 == 0 else v / 10 for v in xy.ravel().tolist()]


def load_road():
    folder = (
        ROOT / "next"
        if all((ROOT / "next" / f).exists() for f in ("road.bin", "north.bin", "features.json", "road.json"))
        else ROOT
    )
    south = np.fromfile(folder / "road.bin", ROAD)
    both = np.concatenate([south, np.fromfile(folder / "north.bin", ROAD)])
    r = both[np.isin(both["kind"], [0, 3])]
    xy = np.c_[south["x"], south["z"]]
    half = (
        np.where(r["divided"] > 0, r["lanesSouth"] / 2, np.maximum(r["lanesSouth"], r["lanesNorth"]))
        * r["laneWidth"]
        + r["shoulder"]
    )
    return xy, cKDTree(xy), r, half, cKDTree(np.c_[r["x"], r["z"]]), read(folder / "features.json")


STYLES = {
    "city": ["San Francisco", "Daly City"],
    "coast": [
        "Pacifica",
        "Montara",
        "Moss Beach",
        "El Granada",
        "Davenport",
        "Santa Cruz",
        "Capitola",
        "Aptos",
    ],
    "coast-farm": [
        "Half Moon Bay",
        "San Gregorio",
        "Pescadero",
        "Watsonville",
        "Moss Landing",
        "Castroville",
        "San Simeon",
    ],
    "bay": ["Marina", "Seaside", "Monterey", "Carmel-by-the-Sea"],
    "big-sur": ["Big Sur Village", "Lucia", "Gorda"],
}


def town_catalog(features, locations):
    pop = population()
    towns = {t["name"]: t for t in features["towns"]}
    stations = {p["name"]: p["s"] for p in features["places"]}
    result = []
    for style, names in STYLES.items():
        for name in names:
            matches = [v for v in locations if v["tags"].get("name") == name]
            center = stations.get(name)
            if matches:

                def distance(v):
                    return south_tree.query(world(v["lon"], v["lat"]))[0]

                place = min(matches, key=distance)
                if center is None:
                    center = int(south_tree.query(world(place["lon"], place["lat"]))[1]) * 4
                tags = place["tags"]
            else:
                tags = {}
            if name in towns:
                start, end = (towns[name][k] for k in ("start", "end"))
            else:
                start, end = max(0, center - 900), min(len(xy) * 4, center + 900)
            mid = xy[int((start + end) / 8)]
            ground = route["y"][road_tree.query(mid)[1]]
            result.append(
                {
                    "name": name,
                    "style": style,
                    "s0": start,
                    "s1": end,
                    "population": pop.get(name, int(number(tags.get("population")))),
                    "elevation_ft": round(number(tags.get("ele"), float(ground)) / 0.3048),
                }
            )
    result.sort(key=lambda t: t["s0"])
    for i, t in enumerate(result):
        t["id"] = i
    return result


def town_at(station):
    return min(towns, key=lambda t: max(t["s0"] - station, station - t["s1"], 0))


def sources(paths, tiles, detail=False):
    """Index once. Retain geometry and the relevant tags, never business names."""
    index = defaultdict(dict)
    for path in sorted(paths):
        for w in read(path)["elements"]:
            t = w.get("tags", {})
            if "geometry" in w:
                b = w["bounds"]
                lo, hi = world(np.array([b["minlon"], b["maxlon"]]), np.array([b["maxlat"], b["minlat"]]))
                x0, x1 = lo
                z0, z1 = hi
            elif "lat" in w:
                x0, z0 = world(w["lon"], w["lat"])
                x1, z1 = x0, z0
            else:
                continue
            if detail:
                if "building" not in t or t["building"] == "no" or "geometry" not in w:
                    continue
                # Match already projected outlines by a shared vertex, independent of ring order.
                p = w["geometry"][0]
                x, z = world(p["lon"], p["lat"])
                index[key_at(x, z)][round(x, 1), round(z, 1)] = t
                continue
            for i in range(math.floor((x0 - 105) / 1024), math.floor((x1 + 105) / 1024) + 1):
                for j in range(math.floor((z0 - 105) / 1024), math.floor((z1 + 105) / 1024) + 1):
                    name = f"{i}_{j}"
                    if name in tiles:
                        index[name][w["type"], w["id"]] = w
    return index


def sf_sources(tiles):
    roll = {}
    for file in sorted(CACHE.glob("wv5m-vpq2-[0-9]*.json")):
        for row in read(file):
            roll[row["parcel_number"].replace(" ", "")] = row
    footprints, trees = defaultdict(list), defaultdict(list)
    for file in sorted(CACHE.glob("ynuv-fyni-[0-9]*.json")):
        for row in read(file):
            if not row.get("shape"):
                continue
            for ring in row["shape"]["coordinates"]:
                a = np.asarray(ring[0])
                p = np.column_stack(world(*a.T))
                key = key_at(*p.mean(0))
                if key in tiles:
                    parcel = row.get("mblr", "").removeprefix("SF").replace(" ", "")
                    footprints[key].append((p, number(row.get("hgt_median_m")), roll.get(parcel, {})))
    for file in sorted(CACHE.glob("tkzw-k3nq-[0-9]*.json")):
        for row in read(file):
            x, z = world(float(row["longitude"]), float(row["latitude"]))
            key = key_at(x, z)
            if key in tiles:
                trees[key].append((x, z, row.get("species", ""), number(row.get("mapdbh"))))
    return footprints, trees


CLASSES = {
    "motorway": 5,
    "trunk": 5,
    "primary": 4,
    "secondary": 4,
    "tertiary": 3,
    "unclassified": 2,
    "residential": 2,
    "living_street": 2,
    "road": 2,
    "service": 1,
    "track": 1,
    "path": 0,
    "cycleway": 0,
    "pedestrian": 0,
    "footway": 0,
}
THINGS = {
    "traffic_signals": "signal",
    "street_lamp": "lamp",
    "stop": "stop",
    "give_way": "sign",
    "bus_stop": "sign",
    "fire_hydrant": "hydrant",
    "waste_basket": "bin",
    "bench": "bench",
    "shelter": "shelter",
    "pole": "pole",
    "flagpole": "flag",
}
AREAS = {
    "park": "park",
    "pitch": "pitch",
    "farmland": "farm",
    "farmyard": "farm",
    "meadow": "farm",
    "orchard": "orchard",
    "vineyard": "orchard",
    "plant_nursery": "farm",
    "greenhouse_horticulture": "farm",
    "beach": "sand",
    "sand": "sand",
    "parking": "lot",
    "square": "plaza",
    "water": "water",
    "cemetery": "cemetery",
    "golf_course": "golf",
    "grass": "park",
}


def street(t, tram):
    h = t["highway"]
    cls = CLASSES[h.removesuffix("_link")]
    one = int(
        t.get("oneway") in ("yes", "1", "true", "-1") or t.get("junction") == "roundabout" or h == "motorway"
    )
    lanes = int(number(t.get("lanes"), 1 if one or cls < 2 else 2))
    fwd = int(number(t.get("lanes:forward"), lanes if one else (lanes + 1) // 2))
    rev = int(number(t.get("lanes:backward"), 0 if one else max(1, lanes - fwd)))
    park, walk = [], []
    for side in ("left", "right"):
        parking = next(
            (
                t[k]
                for k in [f"parking:{side}", "parking:both", f"parking:lane:{side}", "parking:lane:both"]
                if k in t
            ),
            "",
        )
        park.append(
            int(
                parking
                in ("yes", "lane", "parallel", "diagonal", "perpendicular", "street_side", "on_street")
            )
        )
        sw = t.get("sidewalk:" + side, t.get("sidewalk"))
        has = sw in (side, "both", "yes", "separate") or (not sw and cls in (2, 3, 4) and h != "unclassified")
        walk.append(
            round(metres(t.get(f"sidewalk:{side}:width", t.get("sidewalk:width")), 2 if has else 0), 1)
        )
    width = metres(
        t.get("width", t.get("est_width")),
        (
            2.2
            if cls == 0
            else 3.6
            if cls == 1
            else max(1, lanes) * (3.4 if cls >= 4 else 3.1) + 2.1 * sum(park)
        ),
    )
    med = t.get("median", t.get("divider", ""))
    return {
        "n": t.get("name", ""),
        "c": cls,
        "w": round(max(1, min(width, 55)), 1),
        "l": [fwd, rev],
        "one": one,
        "park": park,
        "walk": walk,
        "med": 3
        if med in ("barrier", "guard_rail")
        else 2
        if med in ("grass", "planted")
        else int(med in ("kerb", "curb", "yes", "raised")),
        "tram": int(tram),
        "grade": int(not (t.get("bridge", "no") != "no" or t.get("tunnel", "no") != "no")),
    }


def streets(key):
    base = origin(key)
    tile = box(*base, *(base + 1024))
    region = tile.buffer(82, quad_segs=1)
    data = {"v": 1, "streets": [], "nodes": [], "things": [], "trees": [], "areas": [], "fences": []}
    nodes, ways = [], []
    rails = []
    for w in osm[key].values():
        t = w.get("tags", {})
        if "geometry" not in w:
            x, z = world(w["lon"], w["lat"])
            if key_at(x, z) == key:
                nodes.append((Point(x, z), t))
            continue
        p = geometry(w)
        if len(p) < 2:
            continue
        line = LineString(p)
        if not region.intersects(line) and not np.array_equal(p[0], p[-1]):
            continue
        if t.get("railway") in ("tram", "light_rail"):
            rails.append(line)
        if (
            t.get("highway", "").removesuffix("_link") in CLASSES
            and t.get("footway") not in ("crossing", "sidewalk")
            and t.get("area") != "yes"
        ):
            ways.append((line, t, w))
        area = next(
            (AREAS[t[k]] for k in ("leisure", "landuse", "natural", "amenity", "place") if t.get(k) in AREAS),
            None,
        )
        if area and np.array_equal(p[0], p[-1]):
            poly = polygon(p)
            if poly is not None:
                for part in objects(tile.intersection(poly), Polygon):
                    if part.area < 1 or len(pairs(part.simplify(0.45).exterior, base)) < 6:
                        continue
                    data["areas"].append(
                        {
                            "k": area,
                            "n": t.get("name", "") if area in ("park", "water", "plaza", "cemetery") else "",
                            "crop": t.get("crop", t.get("produce", t.get("trees", ""))),
                            "p": pairs(part.simplify(0.45).exterior, base),
                        }
                    )
        if t.get("barrier") in ("wall", "hedge", "fence"):
            k = t["barrier"]
            if k == "fence":
                k = "wood" if "wood" in t.get("fence_type", t.get("material", "")) else "wire"
            for part in objects(tile.intersection(line), LineString):
                if part.length > 0.3 and len(pairs(part.simplify(0.25), base)) >= 4:
                    data["fences"].append(
                        {"k": k, "h": metres(t.get("height"), 1.2), "p": pairs(part.simplify(0.25), base)}
                    )
    tracks = STRtree(rails)
    groups = defaultdict(list)
    joints = defaultdict(list)
    for line, t, w in ways:
        m = line.interpolate(0.5, normalized=True)
        dist, idx = south_tree.query((m.x, m.y))
        hw = "CA 1" in re.split(r";\s*", t.get("ref", "")) and dist < 75
        if hw and (t["highway"] == "motorway" or not any(a["s0"] <= idx * 4 <= a["s1"] for a in towns)):
            continue
        if t.get("oneway") == "-1":
            line = line.reverse()
        tram = False
        if line.length > 0:
            for idx_rail in tracks.query(m, predicate="dwithin", distance=11):
                rail = rails[idx_rail]
                offset = rail.project(m)
                tangent = np.subtract(
                    rail.interpolate(min(rail.length, offset + 4)).coords[0],
                    rail.interpolate(max(0, offset - 4)).coords[0],
                )
                direction = np.subtract(line.coords[-1], line.coords[0])
                if abs(tangent @ direction) > 0.9 * np.linalg.norm(tangent) * np.linalg.norm(direction):
                    tram = True
                    break
        attr = street(t, tram)
        if hw:
            attr["hw"] = 1
        if attr["c"] >= 1:
            for nid, pt in zip(w["nodes"], line.coords if t.get("oneway") != "-1" else line.reverse().coords):
                if key_at(*pt) == key:
                    joints[nid].append((pt, attr["n"], attr["c"]))
        for part in objects(region.intersection(line), LineString):
            if part.length > 0.15:
                groups[json.dumps(attr)].append(part)
    ground = []
    local = []
    for name, lines in groups.items():
        attr = json.loads(name)
        merged = g.line_merge(g.MultiLineString(lines), directed=True)
        for section in objects(merged, LineString):
            if attr["c"]:
                ground.append((section, attr))
            for segment in objects(tile.intersection(section), LineString):
                p = pairs(segment.simplify(0.22), base)
                if len(p) < 4:
                    continue
                data["streets"].append(dict(**attr, p=p))
                local.append(LineString(np.array(p).reshape(-1, 2) + base))
    lookup = STRtree(local)
    joint_nodes = {}

    def junction(pt, tag):
        ids = sorted(
            int(i) for i in lookup.query(pt, predicate="dwithin", distance=1.8) if data["streets"][i]["c"] > 0
        )
        if not ids:
            return
        x, z = (np.array(pt.coords[0]) - base).round(1).tolist()
        node = joint_nodes.setdefault(
            (x, z), {"k": "cross", "x": x, "z": z, "st": ids, "sig": 0, "zebra": 0, "stop": 0}
        )
        h = tag.get("highway")
        if h == "traffic_signals" or tag.get("crossing") == "traffic_signals":
            node["sig"] = 1
        if h == "crossing" and tag.get("crossing") != "unmarked" and tag.get("crossing:markings") != "no":
            node["zebra"] = 15
        if h == "stop":
            node["stop"] = 1

    for group in joints.values():
        if len(group) > 1 and (len({v[1] for v in group}) > 1 or len(group) > 2):
            junction(Point(group[0][0]), {})
    shops = []
    plants = []
    for pt, t in nodes:
        x, z = (np.array(pt.coords[0]) - base).round(1).tolist()
        if t.get("highway") in ("traffic_signals", "crossing", "stop"):
            junction(pt, t)
        k = next(
            (
                THINGS[t[j]]
                for j in ("highway", "power", "amenity", "man_made", "emergency")
                if t.get(j) in THINGS
            ),
            None,
        )
        if k or "traffic_sign" in t:
            data["things"].append(
                {
                    "k": k or "sign",
                    "x": x,
                    "z": z,
                    "h": metres(t.get("height"), 0),
                    "t": t.get("traffic_sign", ""),
                }
            )
        if t.get("natural") == "tree":
            plants.append((pt.x, pt.y, t.get("species", t.get("genus", "")), 0, metres(t.get("height"))))
        if "shop" in t or t.get("amenity") in ("fuel", "restaurant", "cafe", "school", "hospital"):
            shops.append((pt, t))
    data["nodes"] = list(joint_nodes.values())
    return data, ground, shops, plants


@lru_cache(24)
def raw_ground(key):
    # Preserve the terrain producer's input for resumable, idempotent builds.
    path = Path(".work/input") / f"{key}.h"
    if not path.exists():
        path = ROOT / "next" / "n" / f"{key}.h"
    if not path.exists():
        path = ROOT / "n" / f"{key}.h"
    if path.exists():
        return np.fromfile(path, "<u2").reshape(513, 513) * 0.025 - 60


def grade_limit(grid, band, fixed, *, passes=44, both_axes=False):
    """Project steep apron edges onto a bounded grade with the road pinned.

    Use disjoint pairs in each pass. Only adjust sharp height changes, leaving
    linear profiles (including steep city streets) untouched.
    """
    groups = []
    for dz, dx in ((1, 0), (0, 1)):
        a = grid[: 513 - dz, : 513 - dx]
        b = grid[dz:, dx:]
        mask = band[: 513 - dz, : 513 - dx] & band[dz:, dx:]
        if not both_axes and not np.any(mask & (abs(a - b) > 0.86)):
            continue
        j, i = np.nonzero(mask)
        for parity in (0, 1):
            use = (j + i) % 2 == parity
            left = j[use], i[use]
            right = left[0] + dz, left[1] + dx
            free_a, free_b = ~fixed[left], ~fixed[right]
            divisor = np.maximum(1, free_a.astype(int) + free_b.astype(int))
            groups.append((left, right, free_a / divisor, free_b / divisor))
    for _ in range(passes):
        worst = 0
        for a, b, weight_a, weight_b in groups:
            delta = grid[a] - grid[b]
            error = delta - np.clip(delta, -0.86, 0.86)
            worst = max(worst, np.max(np.abs(error), initial=0))
            grid[a] -= error * weight_a
            grid[b] += error * weight_b
        if worst < 0.02:
            break


def surface(key, lines):
    """Project grid points onto a smoothed height profile for each street.
    Highway 1 takes precedence, with a smooth apron into the side roads."""
    base = origin(key)
    h = raw_ground(key)
    if h is None:
        raise FileNotFoundError(key + ".h")
    grid = h.copy()
    # Reflected padding at the limit of terrain coverage only.
    extended = np.pad(h, 32, mode="reflect")
    for i in range(-1, 2):
        for j in range(-1, 2):
            if not (i or j):
                continue
            src = raw_ground(key_at(*(base + np.array([i, j]) * 1024)))
            if src is not None:
                a, b = 32 + 512 * j, 32 + 512 * i
                y, x = max(0, a), max(0, b)
                r, c = min(577, a + 513), min(577, b + 513)
                extended[y:r, x:c] = src[y - a : r - a, x - b : c - b]

    def interpolate(p):
        return nd.map_coordinates(extended, ((p - base) / 2 + 32).T[::-1], order=1, mode="nearest")

    total = np.zeros_like(grid)
    weight = np.zeros_like(grid)
    for line, attr in lines:
        if attr.get("hw") or not attr.get("grade", 1):
            continue
        extent = attr["w"] / 2 + max(attr["walk"]) + 1
        lo = np.maximum(0, np.floor((np.array(line.bounds[:2]) - base - extent - 7) / 2).astype(int))
        hi = np.minimum(513, np.ceil((np.array(line.bounds[2:]) - base + extent + 7) / 2).astype(int))
        if (lo >= hi).any():
            continue
        s = np.linspace(0, line.length, max(2, math.ceil(line.length / 2) + 1))
        p = g.get_coordinates(g.line_interpolate_point(line, s))
        profile = nd.gaussian_filter1d(interpolate(p), 2.5, mode="nearest")
        # Projection into short longitudinal segments retains grade on hills.
        j, i = np.mgrid[lo[1] : hi[1], lo[0] : hi[0]]
        q = np.c_[i.ravel(), j.ravel()] * 2 + base
        d, k = cKDTree(p).query(q)
        ok = d < extent + 6
        if not ok.any():
            continue
        j, i = j.ravel()[ok], i.ravel()[ok]
        k = k[ok]
        a, b = np.maximum(k - 1, 0), np.minimum(k + 1, len(p) - 1)
        v = p[b] - p[a]
        u = np.clip(np.sum((q[ok] - p[a]) * v, axis=1) / np.maximum(0.01, np.sum(v * v, axis=1)), 0, 1)
        y = profile[a] + u * (profile[b] - profile[a])
        w = np.clip((extent + 6 - d[ok]) / 6, 0, 1)
        w = w * w * (3 - 2 * w)
        total[j, i] += w * y
        weight[j, i] += w
    inside = weight > 0
    grid[inside] += np.minimum(weight[inside], 1) * (total[inside] / weight[inside] - grid[inside])
    fixed = np.zeros_like(grid, dtype=bool)
    indices = road_tree.query_ball_point(base + 512, 780)
    if indices:
        r = route[indices]
        pts = np.c_[r["x"], r["z"]]
        pic = Image.new("1", (513, 513))
        draw = ImageDraw.Draw(pic)
        for x, z in (pts - base) / 2:
            draw.ellipse((x - 19, z - 19, x + 19, z + 19), fill=1)
        j, i = np.nonzero(np.asarray(pic))
        q = np.c_[i, j] * 2 + base
        d, k = road_tree.query(q)
        station = route[k]
        dx, dz = q[:, 0] - station["x"], q[:, 1] - station["z"]
        along = dx * np.sin(station["heading"]) + dz * np.cos(station["heading"])
        y = station["y"] + np.clip(along, -2.1, 2.1) * station["grade"]
        w = np.clip((half[k] + 12 - d) / 8, 0, 1)
        grid[j, i] += w * w * (3 - 2 * w) * (y - grid[j, i])
        fixed[j, i] = d < 3.2
        inside[j, i] |= d < half[k] + 7
    if inside.any():
        grade_limit(grid, inside, fixed)
    return np.clip(np.rint((grid + 60) * 40), 0, 65535).astype("<u2")


def lidar(key):
    base = origin(key)
    a = np.full((640, 640), np.nan, dtype=np.float32)
    if chunks[key]:
        x, z = np.meshgrid(*(v + np.arange(-127, 1154, 64) for v in base))
        grid = np.indices(a.shape, dtype=float) / 32
        lon, lat = [nd.map_coordinates(v, grid, order=1) for v in geographic(x, z)]
        for path in chunks[key]:
            with rasterio.open(path) as ds:
                col, row = (~ds.transform) * (lon, lat)
                window = rasterio.windows.Window.from_slices(
                    (int(np.floor(row.min())), int(np.ceil(row.max())) + 1),
                    (int(np.floor(col.min())), int(np.ceil(col.max())) + 1),
                    boundless=True,
                )
                band = ds.read(1, window=window, boundless=True, fill_value=-9999)
                h = band[
                    np.floor(row - window.row_off).astype(int), np.floor(col - window.col_off).astype(int)
                ]
                ok = np.isnan(a) & (h >= -1) & (h < 110)
                a[ok] = h[ok]
    return a


def roof(poly, base, hag):
    """Exclude mixed boundary pixels and spikes from antennas or vegetation."""
    a, b = np.floor((np.array(poly.bounds[:2]) - base + 128) / 2).astype(int).clip(0, 640)
    c, d = np.ceil((np.array(poly.bounds[2:]) - base + 128) / 2).astype(int).clip(0, 640)
    z, x = np.mgrid[b:d, a:c]
    inside = g.contains_xy(poly, x * 2 + base[0] - 127, z * 2 + base[1] - 127)
    values = hag[b:d, a:c][inside]
    valid = values[np.isfinite(values) & (values > 2)]
    if len(valid) < max(4, len(values) * 0.38):
        return 0, 0
    low, mid, high = np.percentile(valid, [25, 50, 85])
    if high - mid > max(mid * 0.7, 6) or mid > 65:
        return 0, 0
    return float(mid), float(min(4, high - low)) if high - low > 1 and high - mid > 0.4 else 0


def usage(t, roll):
    kind = t.get("building", "")
    poi = t.get("amenity", "")
    use = roll.get("use_definition", "").lower()
    if poi == "fuel":
        return 7
    if poi == "hospital" or kind == "hospital":
        return 14
    if poi in ("school", "library", "university", "college", "fire_station") or kind in (
        "school",
        "public",
        "civic",
        "university",
    ):
        return 9
    if kind in ("church", "chapel", "cathedral") or poi == "place_of_worship":
        return 10
    if kind in ("hotel", "motel") or t.get("tourism") in ("hotel", "motel") or "hotel" in use:
        return 6
    if t.get("shop") in ("supermarket", "department_store", "wholesale"):
        return 8
    if (
        t.get("shop")
        or poi in ("cafe", "restaurant", "fast_food", "bar")
        or kind in ("commercial", "retail")
        or "retail" in use
    ):
        return 4 if kind in ("apartments", "residential") or "mixed" in use else 3
    if kind == "office" or "office" in t or "office" in use:
        return 5
    if kind in ("shed", "barn", "farm_auxiliary", "garage", "garages", "carport", "farm"):
        return 11
    if kind == "greenhouse":
        return 12
    if kind in ("industrial", "warehouse", "manufacture", "hangar") or "industrial" in use:
        return 13
    if kind in ("apartments", "dormitory") or "multi" in use:
        return 2
    return int(kind in ("terrace", "semidetached_house"))


def footprints(key, shops, stats):
    entries = []
    old = ROOT / "next" / "n" / f"{key}.b"
    if not old.exists():
        old = ROOT / "n" / f"{key}.b"
    for row in read(old) if old.exists() else []:
        p = row["polygon"]
        shape = polygon(p)
        if shape is None:
            stats["invalid_outline"] += 1
            continue
        t = {}
        for x, z in p:
            t = tags.get(key_at(x, z), {}).get((round(x, 1), round(z, 1)), {})
            if t:
                break
        entries.append((shape, t, bytes.fromhex(row["roofColor"][1:])))
    tree = STRtree([v[0] for v in entries])
    records = []
    used = set()
    for p, height, roll in sf_buildings[key]:
        poly = polygon(p)
        if poly is None or poly.area < 4:
            stats["small_or_invalid_sf"] += 1
            continue
        if south_tree.query(poly.centroid.coords[0])[0] > 750:
            continue
        matches = []
        for i in tree.query(poly, predicate="intersects"):
            other = entries[i][0]
            area = other.intersection(poly).area
            if area > other.area * 0.20:
                used.add(i)
            matches.append((area, i))
        if matches and max(matches)[0] > poly.area * 0.2:
            _, t, color = entries[max(matches)[1]]
        else:
            t, color = {}, None
        records.append((poly, t, color, height, roll))
    records.extend((*v, 0, {}) for i, v in enumerate(entries) if i not in used)
    store = STRtree([p for p, _ in shops])
    for poly, t, color, h, roll in records:
        points = store.query(poly, predicate="covers")
        if len(points):
            t = dict(t, **shops[min(points)][1])
        yield poly, t, color, h, roll


def obstacles(base, lines):
    shapes = []
    for line, attr in lines:
        if attr["c"] > 0:
            shapes.append(line.buffer(attr["w"] / 2 + 0.48, quad_segs=8))
    ids = road_tree.query_ball_point(base + 512, 861)
    for i in ids:
        r = route[i]
        v = np.array([math.sin(r["heading"]), math.cos(r["heading"])]) * 2.4
        m = np.array([r["x"], r["z"]])
        shapes.append(LineString([m - v, m + v]).buffer(float(half[i]) + 0.25, quad_segs=3))
    return STRtree(shapes)


def facade(poly, lines, tree):
    p = np.array(poly.exterior.coords)
    mid = (p[:-1] + p[1:]) / 2
    vec = np.diff(p, axis=0)
    lengths = np.maximum(np.linalg.norm(vec, axis=1), 0.01)
    normal = np.c_[-vec[:, 1], vec[:, 0]] / lengths[:, None]
    # Clockwise numerically in x,z, thus anticlockwise viewed from above.
    scores = np.full(len(mid), 1000.0)
    drive = False
    fronts = []
    for i in tree.query(poly, predicate="dwithin", distance=55):
        line, attr = lines[i]
        if attr["c"] == 1:
            if line.distance(poly) < 4:
                drive = True
            continue
        if attr["c"] == 0:
            continue
        nearest = g.get_coordinates(g.line_interpolate_point(line, g.line_locate_point(line, g.points(mid))))
        delta = nearest - mid
        dist = np.maximum(0.01, np.linalg.norm(delta, axis=1))
        facing = np.sum(normal * delta, axis=1) / dist
        setback = dist - attr["w"] / 2
        score = setback + (1 - facing) * 23 + np.maximum(0, 4 - lengths) * 3
        idx = score.argmin()
        if score[idx] < 19 and facing[idx] > 0.8:
            fronts.append(normal[idx])
        scores = np.minimum(scores, score)
    front = int(scores.argmin() if scores.min() < 1000 else lengths.argmax())
    corner = any(abs(normal[front] @ v) < 0.55 for v in fronts)
    return front, normal[front], corner, drive


HEADER = struct.Struct("<fHHBBHBB3sBB")


def buildings(key, ground, lines, shops, hag, stats):
    base = origin(key)
    tree = STRtree([s for s, _ in lines])
    blockers = obstacles(base, lines)
    candidates = []
    photo = None
    for poly, t, color, sf_height, roll in footprints(key, shops, stats):
        hits = blockers.query(poly, predicate="intersects")
        if len(hits):
            clipped = poly.difference(g.union_all(blockers.geometries[hits]))
            cut = max(objects(clipped, Polygon), key=lambda p: p.area, default=None)
            if cut is None or cut.area < max(3, poly.area * 0.35):
                stats["road_conflict"] += 1
                continue
            poly = cut
            stats["trimmed"] += 1
        # BL01 has no hole list. Connect an enclosed access court to the
        # outside with a narrow opening instead of filling the drive.
        for ring in list(poly.interiors):
            gap = g.shortest_line(ring, poly.exterior).buffer(0.35)
            poly = max(objects(poly.difference(gap), Polygon), key=lambda p: p.area)
            stats["open_courts"] += 1
        poly = g.set_precision(poly.simplify(0.09), 0.0625)
        if not isinstance(poly, Polygon):
            poly = max(objects(poly, Polygon), key=lambda p: p.area, default=None)
        if not poly or poly.area < 2:
            stats["degenerate"] += 1
            continue
        tol = 0.15
        while len(poly.exterior.coords) > 256:
            poly = poly.simplify(tol)
            tol *= 1.5
        # The file has one ring. Perform subsequent overlays at full precision:
        # buffering an already snapped boundary on the integer grid can create
        # invalid edges around the narrow bays between row houses.
        poly = g.orient_polygons(Polygon(poly.exterior.coords), exterior_cw=True)
        center = poly.centroid
        x, z = np.array(center.coords[0]) - base
        dist, idx = south_tree.query(center.coords[0])
        town = town_at(idx * 4)
        if not color:
            if photo is None:
                image = ROOT / "n" / f"{key}.jpg"
                photo = np.asarray(Image.open(image)) if image.exists() else False
            if photo is not False:
                scale = len(photo) / 1024
                i, j = np.clip(np.array([x, z]) * scale, 2, len(photo) - 3).astype(int)
                color = np.median(photo[j - 2 : j + 3, i - 2 : i + 3, :3], axis=(0, 1)).astype("u1").tobytes()
            else:
                color = bytes([120, 119, 115])
        if 2 <= sf_height <= 200:
            height, rise = sf_height, 0
            source = "sf"
        else:
            height, rise = roof(poly, base, hag)
            source = "lidar"
        use = usage(t, roll)
        levels = int(number(roll.get("number_of_stories")) or number(t.get("building:levels")))
        if not height:
            height = metres(t.get("height") or t.get("building:height"))
            source = "osm"
        if not height:
            if levels:
                height = levels * 3.1 + metres(t.get("roof:height"))
                source = "levels"
            else:
                height = 3 if use == 11 or poly.area < 45 else typical[town["id"]]
                source = "typical"
        shape = t.get("roof:shape")
        if not shape and source in ("typical", "levels") and town["style"] != "city" and use in (0, 1, 11):
            rise = min(1.6, height * 0.25)
        if shape in ("flat", "terrace"):
            rise = 0
        elif shape or t.get("roof:height"):
            rise = metres(t.get("roof:height"), rise or 1.5)
        rise = max(0, min(rise, height * 0.55))
        levels = levels or max(1, round((height - rise) / 3.1))
        year = int(number(roll.get("year_property_built")) or number(t.get("start_date")))
        front, normal, corner, drive = facade(poly, lines, tree)
        flags = (4 if corner else 0) | (16 if dist > 300 else 0)
        if drive or t.get("garage") == "yes" or t.get("building") in ("garage", "garages"):
            flags |= 8
        points = np.array(poly.exterior.coords)[:-1]
        y = (
            nd.map_coordinates(ground, [[z / 2], [x / 2]], output=float, order=1, mode="nearest")[0] * 0.025
            - 60
        )
        candidates.append(
            (
                poly,
                points,
                front,
                normal,
                y,
                height,
                rise,
                use,
                levels,
                year,
                town["id"],
                flags,
                color,
                source,
            )
        )
    neighbours = STRtree([v[0] for v in candidates])
    packed = bytearray(b"BL01" + struct.pack("<H", len(candidates)))
    audit = []
    for i, (
        poly,
        p,
        front,
        normal,
        y,
        height,
        rise,
        use,
        levels,
        year,
        tid,
        flags,
        color,
        source,
    ) in enumerate(candidates):
        side = np.array([normal[1], -normal[0]])
        for j in neighbours.query(poly, predicate="dwithin", distance=0.55):
            if i == j:
                continue
            other = candidates[j][0]
            if poly.boundary.intersection(other.boundary.buffer(0.55)).length < 3:
                continue
            delta = np.array(other.centroid.coords[0]) - poly.centroid.coords[0]
            if abs(side @ delta) > abs(normal @ delta):
                flags |= 1 if side @ delta < 0 else 2
        if flags & 3 and use == 0:
            use = 1
        if use == 1 and levels >= 2 and towns[tid]["name"] == "San Francisco":
            flags |= 8
        local = np.rint((p - base) * 16)
        if abs(local).max() > 32767:
            raise ValueError(f"{key} exceeds int16 bounds")
        packed.extend(
            HEADER.pack(
                y,
                min(65535, max(1, round((height - rise) * 100))),
                round(rise * 100),
                use,
                min(levels, 255),
                year if 0 < year < 65536 else 0,
                tid,
                flags,
                color,
                front,
                len(p),
            )
        )
        packed.extend(local.astype("<i2").tobytes())
        stats[source] += 1
        stats[f"town_{tid}"] += 1
        audit.append((source, round(height, 4)))
    return packed, neighbours, audit


def vegetation(key, plants, buildings, lines, hag, stats):
    result = []
    base = origin(key)
    occupied = set()
    roads = STRtree([s for s, _ in lines])

    def add(x, z, h, crown, kind, source):
        if not (0 <= x < 1024 and 0 <= z < 1024):
            return
        if raw_ground(key)[round(z / 2), round(x / 2)] <= 0:
            stats["tree_in_water"] += 1
            return
        cell = (round(x / 3), round(z / 3))
        if cell in occupied:
            stats["duplicate_tree"] += 1
            return
        point = Point(x + base[0], z + base[1])
        if len(buildings.query(point, predicate="dwithin", distance=0.4)):
            stats["tree_in_building"] += 1
            return
        d, k = road_tree.query(point.coords[0])
        if d < half[k] or any(
            lines[i][0].distance(point) < lines[i][1]["w"] / 2
            for i in roads.query(point, predicate="dwithin", distance=25)
        ):
            stats["tree_in_street"] += 1
            return
        occupied.add(cell)
        result.append(
            [round(float(x), 1), round(float(z), 1), round(float(h), 1), round(float(crown), 1), kind]
        )
        stats[source] += 1

    for X, Z, species, dbh, known in [(*v, 0) for v in sf_trees[key]] + plants:
        x, z = X - base[0], Z - base[1]
        i, j = int((x + 128) / 2), int((z + 128) / 2)
        patch = hag[j - 1 : j + 2, i - 1 : i + 2]
        peak = np.max(patch, initial=0, where=np.isfinite(patch))
        h = known or (peak if 2 < peak < 50 else min(22, 3 + (dbh or 10) * 0.39))
        crown = (
            2 * np.sqrt(max(1, (patch > h / 2).sum()) * 4 / np.pi)
            if peak > 2
            else min(12, 2 + (dbh or 10) * 0.23)
        )
        kind = next(
            (
                k
                for k, s in enumerate(
                    (
                        "",
                        "palm|phoenix|washingtonia",
                        "pine|pinus|fir|picea",
                        "cypress|cupressus",
                        "eucalyptus",
                        "redwood|sequoia",
                    ),
                    0,
                )
                if s and re.search(s, species, re.IGNORECASE)
            ),
            0,
        )
        add(x, z, h, crown, kind, "mapped_tree")
    # Local canopy maxima away from footprints, in the immediate street corridor.
    heights = np.nan_to_num(hag, nan=0)
    smooth = nd.gaussian_filter(heights, 0.85)
    j, i = np.nonzero((smooth == nd.maximum_filter(smooth, 5)) & (smooth > 3.5) & (smooth < 50))
    if len(i):
        points = np.c_[i, j] * 2 - 127
        d, _ = south_tree.query(points + base)
        for k in np.argsort(d):
            if d[k] > 300:
                break
            x, z = points[k]
            a, b = int(i[k]), int(j[k])
            patch = heights[max(0, b - 3) : b + 4, max(0, a - 3) : a + 4]
            height = patch.max()
            if height > 55 or np.std(patch) < 1.2:
                continue
            crown = 2 * np.sqrt((patch > height * 0.5).sum() * 4 / np.pi)
            add(x, z, height, crown, 0, "lidar_tree")
    return result


def compact(data):
    return (json.dumps(data, ensure_ascii=False, allow_nan=False, separators=(",", ":")) + "\n").encode()


def limit(data, base, stats):
    # Keep mapped objects ahead of inferred canopy when a forest fills a tile.
    excess = len(compact(data)) - 120000
    if excess <= 0:
        return

    def integers(value):
        if isinstance(value, float) and value.is_integer():
            return int(value)
        if isinstance(value, list):
            return [integers(a) for a in value]
        if isinstance(value, dict):
            return {k: integers(v) for k, v in value.items()}
        return value

    data.update(integers(data))
    excess = len(compact(data)) - 120000
    trees = data["trees"]
    count = min(stats["lidar_tree"], len(trees))
    while excess > 0 and count:
        remove = min(count, math.ceil(excess / 24))
        del trees[-remove:]
        stats["thinned_canopy"] += remove
        count -= remove
        excess = len(compact(data)) - 120000
    if excess > 0:
        for area in data.get("areas", []):
            poly = polygon(np.asarray(area["p"]).reshape(-1, 2))
            if poly is None:
                continue
            reduced = pairs(poly.simplify(2.0).exterior, np.zeros(2))
            if len(reduced) >= 6 and len(reduced) < len(area["p"]):
                stats["simplified_areas"] += 1
                area["p"] = reduced
        excess = len(compact(data)) - 120000
    if excess > 0:
        # Footpaths never participate in junction references. Keep paths near
        # the player first, preserving all named streets and vehicle access.
        order = []
        for i, v in enumerate(data["streets"]):
            if v["c"] == 0:
                distance = south_tree.query(np.array(v["p"]).reshape(-1, 2) + base)[0].min()
                order.append((distance, i))
        cut = set()
        for distance, i in sorted(order, reverse=True):
            if excess <= 0:
                break
            excess -= len(compact(data["streets"][i]))
            cut.add(i)
        if cut:
            ids = {i: k for k, i in enumerate(i for i in range(len(data["streets"])) if i not in cut)}
            data["streets"] = [data["streets"][i] for i in ids]
            for node in data["nodes"]:
                node["st"] = [ids[i] for i in node["st"]]
            stats["distant_paths"] = len(cut)
    if len(compact(data)) > 120000:
        # Consolidate approach crossings into the junction record. Preserve
        # controlled approaches in the things list and union street indices.
        junctions = [n for n in data["nodes"] if len(n["st"]) >= 2 and not n["zebra"]]
        if junctions:
            tree = cKDTree([(a["x"], a["z"]) for a in junctions])
            keep = []
            for node in data["nodes"]:
                if node["zebra"] and not node["stop"]:
                    dist, k = tree.query([node["x"], node["z"]])
                    target = junctions[k]
                    if dist < 16 and set(node["st"]).intersection(target["st"]):
                        target["zebra"] |= node["zebra"]
                        target["sig"] |= node["sig"]
                        target["st"] = sorted(set(target["st"] + node["st"]))
                        stats["joined_crossings"] += 1
                        continue
                keep.append(node)
            data["nodes"] = keep
    if len(compact(data)) > 120000:
        # A service entrance with no controls is already encoded by the
        # endpoints of its polylines. Keep the explicit controlled junctions.
        keep = []
        for node in data["nodes"]:
            service = any(data["streets"][i]["c"] == 1 for i in node["st"])
            if service and not (node["zebra"] or node["stop"] or node["sig"]):
                stats["implicit_entrances"] += 1
            else:
                keep.append(node)
        data["nodes"] = keep
    if len(compact(data)) > 120000 and trees:
        # On park tiles preserve the street trees nearest the drive first.
        distances = south_tree.query(np.asarray(trees)[:, :2] + base)[0]
        trees[:] = [trees[k] for k in np.argsort(distances, kind="stable")]
        while trees and (extra := len(compact(data)) - 120000) > 0:
            n = min(len(trees), math.ceil(extra / 22))
            del trees[-n:]
            stats["distant_mapped_trees"] += n
    if len(compact(data)) > 120000:
        stats["over_budget"] = len(compact(data)) - 120000


def tile(key):
    stats = Counter()
    data, lines, shops, plants = streets(key)
    ground = surface(key, lines)
    hag = lidar(key)
    packed, neighbours, audit = buildings(key, ground, lines, shops, hag, stats)
    data["trees"] = vegetation(key, plants, neighbours, lines, hag, stats)
    limit(data, origin(key), stats)
    encoded = compact(data)
    path = output / "n" / key
    put(path.with_suffix(".st"), encoded)
    put(path.with_suffix(".bl"), packed)
    put(path.with_suffix(".h"), ground.tobytes())
    stats.update({k: len(v) for k, v in data.items() if isinstance(v, list)})
    stats.update(
        buildings=len(audit), bytes=len(encoded), coverage=int(np.isfinite(hag[64:-64, 64:-64]).sum())
    )
    dump(audit_dir / f"{key}.json", {"counts": stats, "heights": audit})
    return key, stats


def prepare(keys, sample):
    global osm, tags, sf_buildings, sf_trees, chunks, typical
    sf()
    extra = additional_osm(xy, sample)
    chunks = defaultdict(list)
    for path, cover in hag_chunks(keys):
        for key in cover:
            chunks[key].append(path)
    print("Survey cache ready", flush=True)

    def paths(folder):
        for path in (RAW / folder).glob("*.json"):
            if sample:
                s, w, n, e = map(float, path.stem.split("_")[-4:])
                if not any(
                    s < lat + 0.02 and n > lat - 0.02 and w < lon + 0.02 and e > lon - 0.02
                    for lon, lat in [(-122.477, 37.762), (-122.433, 37.468)]
                ):
                    continue
            yield path

    osm = sources(list(paths("context")) + extra, keys)
    tags = sources(list(paths("buildings")) + [p for p in extra if p.stem == "marin"], keys, True)
    sf_buildings, sf_trees = sf_sources(keys)
    known = defaultdict(list)
    for key, records in tags.items():
        idx = south_tree.query(origin(key) + 512)[1]
        town = town_at(idx * 4)
        for t in records.values():
            h = metres(t.get("height")) or number(t.get("building:levels")) * 3.1
            if 2 < h < 25:
                known[town["id"]].append(h)
    typical = {
        t["id"]: float(np.median(known[t["id"]]))
        if known[t["id"]]
        else (7.6 if t["style"] == "city" else 5.2)
        for t in towns
    }
    print("OSM and SF indexes ready", flush=True)


def stitch(keys):
    # Reconcile all owners of a shared grid vertex, including four-way corners.
    corners = {}
    for key in sorted(keys, key=lambda k: tuple(origin(k))):
        path = output / "n" / f"{key}.h"
        grid = np.fromfile(path, "<u2").reshape(513, 513)
        base = origin(key)
        for i, j in [(-1, 0), (0, -1)]:
            other = key_at(*(base + np.array([i, j]) * 1024))
            if other in keys:
                a = np.fromfile(output / "n" / f"{other}.h", "<u2").reshape(513, 513)
                if i:
                    grid[:, 0] = a[:, -1]
                else:
                    grid[0] = a[-1]
        for x, z in [(0, 0), (0, 512), (512, 0), (512, 512)]:
            coord = tuple(base + np.array([x, z]) * 2)
            grid[z, x] = corners.setdefault(coord, grid[z, x])
        put(path, grid.tobytes())


def finish_approaches(key):
    """Relevel adjoining streets after the shared edge has been reconciled."""
    path = output / "n" / key
    streets = read(path.with_suffix(".st"))["streets"]
    if not streets:
        return
    band = Image.new("1", (513, 513))
    pen = ImageDraw.Draw(band)
    for a in streets:
        if not a["grade"] or not a["c"]:
            continue
        p = (np.array(a["p"]).reshape(-1, 2) / 2).round().astype(int).tolist()
        width = math.ceil((a["w"] + sum(a["walk"])) / 2) + 6
        pen.line([tuple(v) for v in p], fill=1, width=width, joint="curve")
        for x, z in (p[0], p[-1]):
            pen.ellipse((x - 4, z - 4, x + 4, z + 4), fill=1)
    grid = np.fromfile(path.with_suffix(".h"), "<u2").reshape(513, 513) * 0.025 - 60
    mask = np.asarray(band)
    abrupt = mask & ((nd.maximum_filter(grid, size=3) - nd.minimum_filter(grid, size=3)) > 2.0)
    if not abrupt.any():
        return
    band = mask & nd.maximum_filter(abrupt, size=29)
    j, i = np.nonzero(band)
    d, _ = road_tree.query(np.c_[i, j] * 2 + origin(key))
    fixed = np.zeros_like(band)
    fixed[j, i] = d < 3.2
    fixed[[0, -1], :] = True
    fixed[:, [0, -1]] = True
    grade_limit(grid, band, fixed, passes=145, both_axes=True)
    quant = np.clip(np.rint((grid + 60) * 40), 0, 65535).astype("<u2")
    put(path.with_suffix(".h"), quant.tobytes())
    # Footprints close to the apron share the final ground surface.
    blob = bytearray(path.with_suffix(".bl").read_bytes())
    offset = 6
    while offset < len(blob):
        n = blob[offset + 18]
        p = np.frombuffer(blob, "<i2", 2 * n, offset + 19).reshape(-1, 2) / 16
        x, z = Polygon(p).centroid.coords[0]
        if band[round(np.clip(z / 2, 0, 512)), round(np.clip(x / 2, 0, 512))]:
            y = (
                nd.map_coordinates(quant, [[z / 2], [x / 2]], output=float, order=1, mode="nearest")[0]
                * 0.025
                - 60
            )
            struct.pack_into("<f", blob, offset, y)
        offset += 19 + n * 4
    put(path.with_suffix(".bl"), bytes(blob))


def main():
    global output, audit_dir, xy, south_tree, route, half, road_tree, towns
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sample", action="store_true")
    parser.add_argument("--resume", action="store_true")
    parser.add_argument("--fetch", action="store_true")
    args = parser.parse_args()
    output = ROOT / ("town_sample" if args.sample else "next")
    audit_dir = Path(".work") / output.name
    xy, south_tree, route, half, road_tree, features = load_road()
    towns = town_catalog(features, places())
    keys = set(SAMPLE if args.sample else read(output / "index.json")["near"])
    if args.fetch:
        sf()
        additional_osm(xy, args.sample)
        list(hag_chunks(keys))
        return
    if not args.sample:
        for key in keys:
            path = Path(".work/input") / f"{key}.h"
            if not path.exists():
                put(path, (output / "n" / f"{key}.h").read_bytes())
    dump(output / "towns.json", towns)
    todo = sorted(
        k
        for k in keys
        if not args.resume
        or not (
            (audit_dir / f"{k}.json").exists()
            and all((output / "n" / f"{k}.{ext}").exists() for ext in ("st", "bl", "h"))
        )
    )
    if todo:
        prepare(keys, args.sample)
    workers = min(int(os.getenv("HEAVY_JOBS", "1")), len(todo), 6)
    if workers > 1:
        import multiprocessing

        with multiprocessing.get_context("fork").Pool(workers) as pool:
            for key, stats in pool.imap_unordered(tile, todo):
                print(key, dict(stats), flush=True)
    else:
        for key in todo:
            print(*tile(key), flush=True)
    stitch(keys)
    for key in sorted(keys):
        finish_approaches(key)
    print("Wrote", len(keys), "tiles to", output, flush=True)


if __name__ == "__main__":
    main()
