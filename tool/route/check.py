"""Verify published bytes, including disconnected ranges of north.bin separately."""

import argparse
import re
from collections import Counter
from pathlib import Path

import numpy as np
from common import PLANT, ROAD, ROOT, dump, read, runs, world
from pathway import lines, residual
from PIL import Image
from scipy import ndimage as nd
from sources import LEVELS, plan


def require(condition, message):
    if not condition:
        raise ValueError(message)


def records(name, count):
    path = ROOT / (name + ".bin")
    require(path.stat().st_size == count * ROAD.itemsize, f"{path} length")
    r = np.fromfile(path, ROAD)
    for k in ROAD.names:
        require(np.isfinite(r[k]).all(), f"{name} nonfinite {k}")
    require((r["kind"] <= 3).all() and (r["divided"] <= 1).all(), f"{name} invalid codes")
    require((r["speedLimit"] > 0).all() and (r["laneWidth"] > 0).all(), f"{name} dimensions")
    return r


def check_line(r):
    steps = np.linalg.norm(np.diff(np.column_stack([r[k] for k in ("x", "y", "z")]), axis=0), axis=1)
    turns = abs(np.degrees(np.diff(np.unwrap(r["heading"].astype(float)))))
    grade = abs(r["grade"])
    require(steps.min() > 0 and steps.max() <= 4.5, f"step {steps.min()}..{steps.max()}")
    # Hairpins can turn well over six degrees in 4 m. Test whether the
    # recorded direction and curvature describe the actual final path.
    x, z = r["x"], r["z"]
    chord = np.arctan2(x[2:] - x[:-2], z[:-2] - z[2:])
    diff = r["heading"][1:-1] - chord
    require(np.max(abs(np.angle(np.exp(1j * diff)))) < 2e-6, "tangent mismatch")
    turn = np.diff(np.unwrap(np.arctan2(np.diff(x), -np.diff(z))))
    k = 2 * np.sin(turn) / np.hypot(x[2:] - x[:-2], z[2:] - z[:-2])
    require(np.max(abs(k - r["curvature"][1:-1])) < 1e-6, "curvature mismatch")
    require(grade.max() < 0.14 and np.max(abs(np.diff(r["y"])) / 4) < 0.14, f"grade {grade.max()}")
    return steps.max(), turns.max(), grade.max()


def check_gate(meta, features, road, north, south_line):
    by_name = {p["name"]: p for p in features["places"]}
    require(len(by_name) == len(features["places"]), "duplicate place names")
    require(by_name["Vista Point"]["s"] == 0, "missing Marin start")
    lake = by_name["Lake Street"]["s"]
    require(lake == meta["lakeStreet"] == south_line.lake, "Lake Street datum")
    require(all(np.isfinite([p["x"], p["z"]]).all() for p in by_name.values()), "map pins")
    bridge = features["bridges"][0]
    require(bridge["name"] == "Golden Gate Bridge" and bridge["median"] == "movable"
            and bridge["medianColor"] == "yellow", "missing movable barrier")
    first, last = bridge["towers"]
    require(abs(last - first - 1280) <= 4 and first < bridge["midspan"] < last, "main span")
    require(by_name["Golden Gate Bridge"]["s"] == bridge["midspan"], "bridge pin")
    split = bridge["end"] // 4
    deck = road[:split]
    require(not deck["divided"].any() and (deck["lanesSouth"] == 3).all()
            and (deck["lanesNorth"] == 3).all(), "six-lane deck")
    require(road["divided"][split:lake // 4].all(), "Presidio carriageways")
    require(161493573 in south_line.ids, "US 101 exit 438")
    links = {p["osm"]: p for p in features["sideRoads"]}
    require(all(links[k]["layer"] == -1 for k in (432042997, 1525327158)), "plaza underpasses")
    require(len(features["tunnels"]) == 2 and "MacArthur" in features["tunnels"][0]["name"]
            and "Lantos" in features["tunnels"][1]["name"], "tunnel order")
    tunnel = features["tunnels"][0]
    require(abs(tunnel["length"] - 396) <= 4 and -4 < tunnel["centreOffset"] < -3, "Presidio bore")
    require((north["kind"][:meta["northSections"][0]["count"]] == 2).any(), "north tunnel")


def check_bay(road):
    index = read(ROOT / "index.json")

    def sample(level, x, z):
        size, _, step, _, scale = LEVELS[level]
        key = f"{int(x // size)}_{int(z // size)}"
        data = np.fromfile(ROOT / level / (key + ".h"), "<u2")
        h = data.reshape((size // step + 1,) * 2)
        return key, h[round(z % size / step), round(x % size / step)] * scale - 60

    for name, pin in [("Alcatraz", (-122.423, 37.8267)), ("Angel Island", (-122.4326, 37.8614)),
                      ("downtown", (-122.407, 37.787))]:
        require(sample("f", *world(*pin))[1] > 0, f"missing far terrain at {name}")
    gate = read(ROOT / "features.json")["bridges"][0]
    p = road[gate["midspan"] // 4]
    x, z = p["x"], p["z"]
    key, height = sample("n", x, z)
    require(height < -40 and p["y"] > 67, "Golden Gate channel and deck clearance")
    require(index["near"][key]["tidal"], "missing tidal map")
    with Image.open(ROOT / "n" / (key + ".s.png")) as im:
        ebb, depth, shore = im.getpixel((int(x % 1024 / 2), int(z % 1024 / 2)))
    require(ebb > 128 and depth > 128 and shore < 10, "midspan current or depth")


def check_road():
    meta = read(ROOT / "road.json")
    require(meta["featuresComplete"], "context is incomplete")
    require(
        meta["step"] == 4 and meta["stride"] == ROAD.itemsize and meta["byteOrder"] == "little", "road format"
    )
    require([field["name"] for field in meta["fields"]] == list(ROAD.names), "missing or reordered fields")
    for field in meta["fields"]:
        dt, off = ROAD.fields[field["name"]]
        require(field["offset"] == off and field["type"] == dt.name, "road layout")
    road = records("road", meta["count"])
    north = records("north", meta["northCount"])
    require(
        ((road["lanesSouth"] >= 1).all() and np.array_equal(road["lanesNorth"] == 0, road["divided"] > 0)),
        "south lanes",
    )
    require(
        north["divided"].all() and not north["lanesSouth"].any() and north["lanesNorth"].all(), "north lanes"
    )
    length = (len(road) - 1) * 4
    _, a, b = lines()
    require(length == meta["length"] and abs(length / a.mapped - 1) < 0.03, "mapped length")

    def deviation(r, nodes):
        xy = np.column_stack((r["x"], r["z"]))
        return np.linalg.norm(residual(nodes, xy)[1], axis=1).max()

    error = deviation(road, a.nodes)
    require(error < 1, f"south OSM deviation {error}")
    metrics = [check_line(road)]
    ranges = list(runs(road["divided"] > 0))
    require(
        [(i * 4, j * 4) for i, j in ranges] == [(s["start"], s["end"]) for s in meta["northSections"]],
        "divided ranges",
    )
    offset = 0
    for section, (lo, hi) in zip(meta["northSections"], runs(~np.isin(b.way_ids, a.ids)), strict=True):
        require(section["first"] == offset and section["count"] == hi - lo, "north offsets")
        piece = north[offset : offset + section["count"]]
        metrics.append(check_line(piece))
        require(
            np.allclose(np.column_stack((piece["x"], piece["z"])), b.xy[lo:hi], rtol=0, atol=0.001),
            "north trace",
        )
        offset += len(piece)
    require(offset == len(north), "north file has unreferenced samples")
    f = read(ROOT / "features.json")
    require(
        len(f["places"]) >= 20
        and all(0 <= p["s"] <= length and p["description"] and p["name"] for p in f["places"]),
        "places",
    )
    require(all(g["start"] < g["end"] for g in f["guardRails"]), "empty rail interval")
    require(sum(b["type"] == "arch" for b in f["bridges"]) >= 7, "missing arch bridges")
    for name, kind in [("bridges", 1), ("tunnels", 2)]:
        require(
            [(i * 4, j * 4) for i, j in runs(road["kind"] == kind)]
            == [(x["start"], x["end"]) for x in f[name]],
            name,
        )
    check_gate(meta, f, road, north, a)
    max_step, max_turn, max_grade = np.max(metrics, axis=0)
    print(f"{length / 1000:.3f} km / {a.mapped / 1000:.3f} mapped, {len(road)} south / {len(north)} north")
    print(
        f"max step {max_step:.3f} m, heading {max_turn:.3f} deg, grade {max_grade:.2%}, OSM offset {error:.3f} m"
    )
    print({k: len(v) for k, v in f.items()})
    return road, north


def check_buildings(tiles, length):
    total = 0
    bad = []
    size = 0
    for i, j in tiles:
        path = ROOT / "n" / f"{i}_{j}.b"
        if not path.is_file():
            bad.append(path.name)
            continue
        rows = read(path)
        require(isinstance(rows, list), f"{path} is not a building list")
        for b in rows:
            require(0 <= b["s"] <= length and 0 < b["height"] < 1000, f"{path} s or height")
            require(type(b["city"]) is bool and type(b["pitched"]) is bool, f"{path} flags")
            require(re.fullmatch(r"#[0-9a-f]{6}", b["roofColor"]), f"{path} roof colour")
            xy = np.asarray(b["polygon"])
            require(
                xy.ndim == 2 and xy.shape[0] >= 3 and xy.shape[1] == 2 and np.isfinite(xy).all(),
                f"{path} polygon",
            )
        total += len(rows)
        size += path.stat().st_size
    print(f"{total:,} footprints, {len(tiles) - len(bad)}/{len(tiles)} .b files, {size / 2**20:.1f} MiB")
    require(not bad, f"{len(bad)} missing .b files, first {bad[:3]}")
    require(total > 0, "no buildings")


def check_image(path, dimensions):
    with Image.open(path) as im:
        require(im.width == im.height and im.width in dimensions, f"{path} resolution {im.size}")
        require(im.mode == "RGB", f"{path} mode {im.mode}")
        im.verify()
        return im.width


def check_near(base, entry):
    tile = base.with_suffix(".c")
    require(tile.stat().st_size == 256 * 256 * 4, f"{tile} dimensions")
    require(np.fromfile(tile, "u1")[3::4].max() <= 7, f"{tile} class")  # 7 is still water, see ponds.py
    plants = base.with_suffix(".p")
    count, remainder = divmod(plants.stat().st_size, PLANT.itemsize)
    require(not remainder and count <= 9000 and count == entry["plants"], f"{plants} count")
    p = np.fromfile(plants, PLANT)
    require(np.isin(p["kind"], [1, 3, 4, 5, 6]).all() and (p["height"] > 0).all(), f"{plants} entries")
    if entry["sea"]:
        check_image(base.with_suffix(".s.png"), (512,))


def road_samples(road, north):
    cells = {}
    for name, r in [("south", road), ("north", north)]:
        ids = np.flatnonzero(np.isin(r["kind"], [0, 3]))
        x, z = r["x"][ids], r["z"][ids]
        key = (x // 1024).astype(int) * 10000 + (z // 1024).astype(int)
        order = np.argsort(key)
        for group in np.split(order, np.flatnonzero(np.diff(key[order])) + 1):
            i = group[0]
            cell = int(x[i] // 1024), int(z[i] // 1024)
            cells.setdefault(cell, []).append((name, ids[group], r[ids[group]]))
    return cells


def check_tiles(tiles, road, north, stage, report):
    index = read(ROOT / "index.json")
    credits = str(index["credits"])
    for required in ("OpenStreetMap", "ODbL", "USDA", "USGS"):
        require(required in credits, f"missing credit {required}")
    stations = road_samples(road, north)
    details = {"road": [], "edges": []}
    problems = []
    for level, section in [("n", "near"), ("f", "far")]:
        entries = index[section]
        _, _, step, _, scale = LEVELS[level]
        dim = 513 if level == "n" else 129
        edges = {}
        seams = []
        heights = []
        failures = []
        sizes = Counter()
        for i, j in tiles[level]:
            name = f"{i}_{j}"
            base = ROOT / level / name
            try:
                entry = entries[name]
                h = base.with_suffix(".h")
                require(h.stat().st_size == dim * dim * 2, "wrong height grid size")
                raw = np.fromfile(h, "<u2").reshape(dim, dim)
                require(raw.min() > 0 and raw.max() < 65535, "height data clipped or missing")
                data = raw.astype(float) * scale - 60
                require(
                    abs(data.min() - entry["low"]) <= 0.07 and abs(data.max() - entry["high"]) <= 0.07,
                    "height range differs from index",
                )
                # Cells are visited in ascending (ix,iz), so only the west
                # and north borders need comparison against earlier tiles.
                for other, border, face in [((i - 1, j), data[:, 0], 0), ((i, j - 1), data[0, :], 1)]:
                    if other in edges:
                        delta = abs(border - edges[other][face])
                        gap = float(delta.max())
                        seams.append((gap, (i, j), other))
                        if gap > 0.01:
                            details["edges"].append(
                                dict(
                                    level=level,
                                    tile=[i, j],
                                    other=other,
                                    delta=round(gap, 3),
                                    sample=int(delta.argmax()),
                                )
                            )
                edges[i, j] = data[:, -1].copy(), data[-1].copy()
                if level == "n":
                    for direction, ids, r in stations.get((i, j), []):
                        u = (r["x"] - i * 1024) / step
                        v = (r["z"] - j * 1024) / step
                        ground = nd.map_coordinates(data, [v, u], order=1)
                        error = abs(ground - r["y"])
                        heights.extend((float(e), direction, int(k), name) for e, k in zip(error, ids))
                        for idx in np.flatnonzero(error > 1.2):
                            details["road"].append(
                                dict(
                                    direction=direction,
                                    sample=int(ids[idx]),
                                    tile=[i, j],
                                    road=round(float(r[idx]["y"]), 3),
                                    ground=round(float(ground[idx]), 3),
                                    kind=int(r[idx]["kind"]),
                                )
                            )
                    check_near(base, entry)
                # The renderer also publishes 2x imagery at the same bounds.
                width = check_image(base.with_suffix(".jpg"), (1024, 2048) if level == "n" else (512, 1024))
                require(width == entry.get("px", width), "image resolution differs from index")
                sizes[width] += 1
            except (ValueError, KeyError, OSError, SyntaxError) as ex:
                failures.append((name, str(ex)))
        bad = [item for item in seams if item[0] > 0.01]
        print(
            f"{section}: {sum(sizes.values())}/{len(tiles[level])} tiles, JPEG widths {dict(sizes)}, "
            f"{len(seams) - len(bad)}/{len(seams)} shared edges within 1 cm"
        )
        if failures:
            problems.append(f"{section} invalid or missing {len(failures)} tiles, first {failures[:3]}")
        if bad:
            problems.append(f"{section} {len(bad)} mismatched edges, worst {max(bad)}")
        if level == "n":
            high = sorted((item for item in heights if item[0] > 1.2), reverse=True)
            print(
                f"{len(heights)} at-grade samples, maximum height error {max(heights, default=(0,))[0]:.3f} m"
            )
            if high:
                worst, direction, id_, name = high[0]
                where = f"s={4 * id_}" if direction == "south" else f"north.bin sample {id_}"
                problems.append(
                    f"{len(high)} road height errors >1.2 m, worst {worst:.3f} m at {where}, n/{name}"
                )
            missing = set(stations) - set(edges)
            if missing and stage == "all":
                problems.append(f"{len(missing)} missing tiles under road")
    if report:
        path = Path(__file__).resolve().parents[2] / ".work" / "terrain-issues.json"
        dump(path, details, 2)
        print("Terrain diagnostics written to", path)
    return problems


def main():
    parser = argparse.ArgumentParser()
    subset = parser.add_mutually_exclusive_group()
    subset.add_argument("--road", action="store_true", help="validate the first handoff only")
    subset.add_argument(
        "--buildings", action="store_true", help="check all .b files independently of imagery"
    )
    parser.add_argument("--bigsur", action="store_true", help="limit the tile checks to Carmel to Big Sur")
    parser.add_argument(
        "--issues",
        action="store_true",
        help="record the failing samples and seams in .work/terrain-issues.json",
    )
    args = parser.parse_args()
    road, north = check_road()
    if args.road:
        return
    stage = "bigsur" if args.bigsur else "all"
    tiles = plan(stage)
    problems = []
    try:
        check_buildings(tiles["n"], 4 * (len(road) - 1))
    except (ValueError, KeyError, OSError) as e:
        problems.append(str(e))
    if not args.buildings:
        problems.extend(check_tiles(tiles, road, north, stage, args.issues))
        if stage == "all":
            check_bay(road)
    files = [ROOT / name for name in ("road.bin", "north.bin", "road.json", "features.json", "index.json")]
    for folder in (ROOT / "n", ROOT / "f"):
        files.extend(folder.glob("*"))
    size = sum(p.stat().st_size for p in files if p.is_file() and not p.name.startswith("."))
    print(f"Total published size {size:,} bytes ({size / 2**20:.1f} MiB), excluding raw cache")
    if problems:
        raise SystemExit("\n".join(problems))


if __name__ == "__main__":
    main()
