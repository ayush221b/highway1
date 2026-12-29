"""Audit the published bytes, neighbouring seams, pavement and source heights."""

import argparse
import math
import struct
from collections import Counter, defaultdict
from functools import lru_cache
from pathlib import Path

import numpy as np
import shapely as g
import towns as t
from common import ROOT, dump, read
from scipy import ndimage as nd
from shapely import LineString, Polygon, STRtree
from town_sources import SAMPLE, hag_chunks


def records(path, base):
    blob = path.read_bytes()
    magic, count = struct.unpack_from("<4sH", blob)
    assert magic == b"BL01", path
    offset = 6
    for _ in range(count):
        row = struct.unpack_from("<fHHBBHBB3sBB", blob, offset)
        y, wall, rise, use, levels, _year, _tid, flags, _rgb, front, n = row
        assert math.isfinite(y) and wall > 0 and use <= 15 and levels and flags <= 31
        assert 3 <= n <= 255 and front < n
        offset += 19
        ring = np.frombuffer(blob, "<i2", 2 * n, offset).reshape(n, 2) / 16 + base
        poly = Polygon(ring)
        assert poly.is_valid and poly.area > 0 and not poly.exterior.is_ccw, (path, offset)
        yield poly, (wall + rise) / 100, row
        offset += 4 * n
    assert offset == len(blob), path


def street_lines(key, folder):
    path = folder / "n" / f"{key}.st"
    data = read(path)
    assert data["v"] == 1
    base = t.origin(key)
    lines = []
    for entry in data["streets"]:
        assert all(len(entry[k]) == 2 for k in ("l", "walk", "park"))
        p = np.array(entry["p"]).reshape(-1, 2)
        assert p.min() >= 0 and p.max() <= 1024 and len(p) >= 2
        lines.append((LineString(p + base), entry))
    for node in data["nodes"]:
        assert all(0 <= i < len(lines) for i in node["st"])
    for section in ["areas", "fences"]:
        assert all(
            len(a["p"]) >= (6 if section == "areas" else 4) and len(a["p"]) % 2 == 0 for a in data[section]
        )
    return data, lines, path.stat().st_size


def sample_grid(h, points):
    return nd.map_coordinates(h, points.T[::-1] / 2, order=1, mode="nearest")


def audit(folder, keys, details=True):
    towns = read(folder / "towns.json")
    _, stations, route, half, highway, _ = t.load_road()
    totals = Counter()
    counts = defaultdict(Counter)
    problems = defaultdict(list)
    maxima = defaultdict(float)
    refs = Path(".work") / folder.name
    t.chunks = defaultdict(list)
    if details:
        for path, cover in hag_chunks(keys):
            for key in cover:
                t.chunks[key].append(path)
        sf, _ = t.sf_sources(keys)

    @lru_cache(32)
    def load(key):
        return street_lines(key, folder)

    @lru_cache(20)
    def heights(key):
        return np.fromfile(folder / "n" / f"{key}.h", "<u2").reshape(513, 513) * 0.025 - 60

    def report(metric, key, value, limit):
        maxima[metric] = max(maxima[metric], float(value))
        if value > limit:
            problems[metric].append((key, float(value)))

    for key in sorted(keys):
        base = t.origin(key)
        h = heights(key)
        data, lines, size = load(key)
        report("street_bytes", key, size, 120000)
        in_tile = highway.query_ball_point(base + 512, 725)
        if in_tile:
            route_points = route[in_tile]
            p = np.c_[route_points["x"], route_points["z"]] - base
            mask = np.all((p >= 0) & (p <= 1024), axis=1)
            diff = abs(sample_grid(h, p[mask]) - route_points["y"][mask])
            totals["highway_stations"] += len(diff)
            report("highway_gap_m", key, diff.max(initial=0), 0.1)
        for i, j in [(1, 0), (0, 1)]:
            other = t.key_at(*(base + np.array([i, j]) * 1024))
            if other in keys:
                grid = heights(other)
                gap = h[:, -1] - grid[:, 0] if i else h[-1] - grid[0]
                report("tile_seam_m", key, abs(gap).max(), 0.001)
                totals["seams"] += 1
        # A step is a vertical discontinuity, independent of a hill's rise.
        # Check the ground just before/after every half metre of travel.
        probes = []
        for line, attr in lines:
            if attr["grade"] and attr["c"]:
                s = np.arange(0, line.length + 0.5, 0.5)
                probes.append(
                    g.get_coordinates(
                        g.line_interpolate_point(
                            line, np.clip(np.c_[s - 0.05, s + 0.05].ravel(), 0, line.length)
                        )
                    )
                    - base
                )
        if probes:
            y = sample_grid(h, np.concatenate(probes)).reshape(-1, 2)
            totals["step_probes"] += len(y)
            report("street_step_m", key, abs(y[:, 1] - y[:, 0]).max(), 0.1)
        totals.update({k: len(v) for k, v in data.items() if isinstance(v, list)})
        for name in ("streets", "nodes", "trees", "things", "areas", "fences"):
            if not data[name]:
                continue
            coords = []
            for item in data[name]:
                if name == "trees":
                    point = item[:2]
                elif "p" in item:
                    point = np.asarray(item["p"]).reshape(-1, 2).mean(0)
                else:
                    point = [item["x"], item["z"]]
                coords.append(point)
            for station in stations.query(np.array(coords) + base)[1] * 4:
                tid = min(towns, key=lambda a: max(a["s0"] - station, station - a["s1"], 0))["id"]
                counts[tid][name] += 1
        buildings = list(records(folder / "n" / f"{key}.bl", base))
        totals["buildings"] += len(buildings)
        if not buildings:
            continue
        roads = []
        for i in range(-1, 2):
            for j in range(-1, 2):
                other = t.key_at(*(base + np.array([i, j]) * 1024))
                if other in keys:
                    roads.extend((s, attr["w"] / 2) for s, attr in load(other)[1] if attr["c"] >= 1)
        tree = STRtree([s for s, _ in roads])
        if details:
            survey = [
                (p, height)
                for pts, height, _ in sf[key]
                if 2 <= height <= 200 and (p := t.polygon(pts)) is not None
            ]
            lookup = STRtree([p for p, _ in survey])
            hag = t.lidar(key)
            sources = read(refs / f"{key}.json")["heights"]
            assert len(sources) == len(buildings)
        for index, (poly, height, row) in enumerate(buildings):
            tid = row[6]
            assert 0 <= tid < len(towns)
            counts[tid]["buildings"] += 1
            totals["year_known"] += int(bool(row[5]))
            totals["party_wall"] += int(bool(row[7] & 3))
            totals["garage"] += int(bool(row[7] & 8))
            ids = tree.query(poly, predicate="dwithin", distance=28)
            if any(poly.distance(roads[i][0]) < roads[i][1] for i in ids):
                problems["on_street"].append((key, index))
            center = np.array(poly.centroid.coords[0])
            ids = highway.query_ball_point(
                center, 35 + np.linalg.norm(np.array(poly.exterior.coords) - center, axis=1).max()
            )
            if ids:
                r = route[ids]
                p = np.c_[r["x"], r["z"]]
                v = np.c_[np.sin(r["heading"]), np.cos(r["heading"])] * 2
                segments = g.linestrings(np.stack((p - v, p + v), axis=1))
                if np.any(g.distance(segments, poly) < half[ids]):
                    problems["on_highway"].append((key, index))
            if not details:
                continue
            source, ref = sources[index]
            totals[source] += 1
            counts[tid][source] += 1
            if abs(ref - height) > 0.011:
                problems["packing"].append((key, index))
            if source == "sf":
                opts = lookup.query(poly, predicate="intersects")
                ref = (
                    survey[max(opts, key=lambda j: poly.intersection(survey[j][0]).area)][1]
                    if len(opts)
                    else None
                )
            elif source == "lidar":
                # Re-sample the published (quantized and clipped) ring.
                a, b = np.maximum(0, np.floor((np.array(poly.bounds[:2]) - base + 128) / 2)).astype(int)
                c, d = np.minimum(640, np.ceil((np.array(poly.bounds[2:]) - base + 128) / 2)).astype(int)
                z, x = np.mgrid[b:d, a:c]
                values = hag[b:d, a:c][g.contains_xy(poly, x * 2 + base[0] - 127, z * 2 + base[1] - 127)]
                values = values[np.isfinite(values) & (values > 2)]
                ref = float(np.median(values)) if len(values) else None
            elif source != "osm":
                continue
            totals["measured"] += 1
            totals["within_1m"] += int(ref is not None and abs(ref - height) <= 1)
    if details and totals["within_1m"] < 0.95 * totals["measured"]:
        problems["height_accuracy"].append(totals["within_1m"])
    table = [dict(name=a["name"], **counts[a["id"]]) for a in towns]
    dump(
        refs / "checks.json",
        {"totals": totals, "maxima": maxima, "issues": problems, "by_town": table},
        indent=1,
    )
    print(dict(totals), dict(maxima), flush=True)
    print({k: (len(v), v[:4]) for k, v in problems.items()}, flush=True)
    if problems:
        raise SystemExit(1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sample", action="store_true")
    parser.add_argument("--geometry-only", action="store_true")
    args = parser.parse_args()
    output = ROOT / ("town_sample" if args.sample else "next")
    keys = set(SAMPLE if args.sample else read(output / "index.json")["near"])
    audit(output, keys, not args.geometry_only)
