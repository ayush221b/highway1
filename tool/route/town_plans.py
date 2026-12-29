"""North-up plan plates drawn only from the published road and ground tiles."""

import math
from collections import Counter
from pathlib import Path

import numpy as np
from check_towns import records, street_lines
from common import ROAD, ROOT, read
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage as nd
from towns import origin

OUT = ROOT / "next"
SHOTS = Path(".work/towns")
W, H = 3440, 1440
INK = "#163d44"
WATER = (94, 166, 179)
COLOURS = {
    "park": "#9abd91",
    "pitch": "#86b891",
    "farm": "#c7cb91",
    "orchard": "#9bb87a",
    "water": "#5ea6b3",
    "sand": "#ead7aa",
    "lot": "#cdd0ca",
    "plaza": "#f3ebd9",
    "cemetery": "#afc5ad",
    "golf": "#a1c787",
}
# Scale is metres per pixel. Lock intersections to their mapped street nodes.
VIEWS = [
    ("Golden Gate Bridge", "Golden Gate Bridge", 2.85),
    ("19th Avenue at Judah Street", "Judah Street", 0.45),
    ("Pacifica", "Pacifica", 0.8),
    ("Half Moon Bay at Highway 92", "San Mateo Road", 0.56),
    ("Santa Cruz", "Santa Cruz", 0.62),
    ("Moss Landing", "Moss Landing", 0.76),
    ("Monterey", "Monterey", 0.68),
    ("Bixby Creek Bridge", "Bixby Creek Bridge", 0.64),
    ("Big Sur", "Big Sur Village", 0.86),
    ("San Simeon", "San Simeon", 0.79),
]


def font(size):
    return ImageFont.truetype("assets/fonts/Overpass.ttf", size)


def terrain(lo, scale):
    h = np.zeros((H, W), np.float32)
    for folder, size, n, unit in [("f", 8192, 129, 0.03), ("n", 1024, 513, 0.025)]:
        for x in range(math.floor(lo[0] / size), math.ceil((lo[0] + W * scale) / size)):
            for z in range(math.floor(lo[1] / size), math.ceil((lo[1] + H * scale) / size)):
                path = OUT / folder / f"{x}_{z}.h"
                if not path.exists():
                    continue
                a = np.fromfile(path, "<u2").reshape(n, n).astype("f") * unit - 60
                dx, dz = np.array([x, z]) * size - lo
                left, top = max(0, math.ceil(dx / scale)), max(0, math.ceil(dz / scale))
                right, bottom = min(W, math.ceil((dx + size) / scale)), min(H, math.ceil((dz + size) / scale))
                yy, xx = np.mgrid[top:bottom, left:right]
                h[top:bottom, left:right] = nd.map_coordinates(
                    a,
                    [(yy * scale - dz) * (n - 1) / size, (xx * scale - dx) * (n - 1) / size],
                    order=1,
                    mode="nearest",
                )
    slope = nd.gaussian_filter(h, max(0.8, 3 / scale))
    dz, dx = np.gradient(slope, scale)
    light = np.clip(18 * (dz + dx), -42, 19)
    contour = np.abs(np.remainder(slope + 5, 10) - 5) < np.hypot(dx, dz) * scale * 0.65
    rgb = np.array([221, 226, 212], dtype="f") + light[:, :, None] - contour[:, :, None] * 14
    rgb[h < 0] = WATER
    return Image.fromarray(rgb.astype("u1"))


def center(name, road, places):
    if name in places:
        i = min(len(road) - 1, round(places[name] / 4))
        return np.array([road[i]["x"], road[i]["z"]])
    key = "44_-176" if name == "Judah Street" else "48_-144"
    data, lines, _ = street_lines(key, OUT)
    nodes = [v for v in data["nodes"] if any(lines[i][1]["n"] == name for i in v["st"])]
    p = origin(key) + np.array([[v["x"], v["z"]] for v in nodes])
    from scipy.spatial import cKDTree

    return p[cKDTree(np.c_[road["x"], road["z"]]).query(p)[0].argmin()]


def draw(index, title, name, scale, road, north, places):
    mid = center(name, road, places)
    lo = mid - np.array([W, H]) * scale / 2
    img = terrain(lo, scale)
    pen = ImageDraw.Draw(img, "RGBA")

    def coords(p):
        return [tuple(a) for a in np.rint((np.asarray(p) - lo) / scale).astype(int).tolist()]

    street, buildings, trees, things, fences = [], [], [], [], []
    labels = {}
    if name == "Golden Gate Bridge":
        # This long span needs both bridgeheads for orientation.
        for place in read(OUT / "features.json")["places"]:
            if place["name"] in (
                "Vista Point",
                "Marin Headlands",
                "Fort Point",
                "Golden Gate Toll Plaza",
                "Presidio",
                "Crissy Field",
            ):
                x, z = coords([(place["x"], place["z"])])[0]
                labels[place["name"]] = (10000, x, z)
    for ix in range(math.floor(lo[0] / 1024) - 1, math.ceil((lo[0] + scale * W) / 1024) + 1):
        for iz in range(math.floor(lo[1] / 1024) - 1, math.ceil((lo[1] + scale * H) / 1024) + 1):
            key = f"{ix}_{iz}"
            path = OUT / "n" / key
            if not path.with_suffix(".st").exists():
                continue
            base = origin(key)
            data, lines, _ = street_lines(key, OUT)
            for a in data["areas"]:
                p = coords(np.array(a["p"]).reshape(-1, 2) + base)
                pen.polygon(
                    p, fill=COLOURS[a["k"]], outline="#a2b5a1" if a["k"] in ("farm", "orchard") else None
                )
            for line, a in lines:
                p = coords(line.coords)
                street.append((p, a))
                if a["n"] and a["c"] >= 2 and line.length >= 55:
                    point = line.interpolate(0.5, normalized=True)
                    x, z = coords(point.coords)[0]
                    if 170 < x < W - 170 and 95 < z < H - 70:
                        score = line.length * min(3, a["c"])
                        if score > labels.get(a["n"], (0,))[0]:
                            labels[a["n"]] = (score, x, z)
            for f in data["fences"]:
                fences.append(coords(np.array(f["p"]).reshape(-1, 2) + base))
            for x, z, _, diameter, _ in data["trees"]:
                trees.append((*coords([base + (x, z)])[0], max(1, diameter / scale / 2)))
            for v in data["things"]:
                if v["k"] == "signal":
                    things.append(coords([base + (v["x"], v["z"])])[0])
            buildings.extend(records(path.with_suffix(".bl"), base))
    for p in fences:
        pen.line(p, fill="#8b998f", width=1)
    for outline, height, row in buildings:
        p = coords(outline.exterior.coords)
        shade = "#a96a47" if row[3] in (3, 4, 7, 8) else "#52646b" if height > 9 else "#7e8989"
        pen.polygon(p, fill=shade, outline="#42575d")
        if scale < 0.6:
            i = row[-2]
            pen.line(p[i : i + 2], fill=INK, width=2)
    for x, z, r in trees:
        pen.ellipse((x - r, z - r, x + r, z + r), fill=(59, 114, 76, 125))
    for border in (True, False):
        for p, a in street:
            if a.get("hw"):
                continue
            width = max(1, round(a["w"] / scale))
            if a["c"] == 0 and border:
                continue
            pen.line(
                p,
                fill=("#899794" if border else "#fffffc") if a["c"] else "#adb4a7",
                width=width + (2 if border else 0),
                joint="curve",
            )
    for p, a in street:
        if a["tram"]:
            pen.line(p, fill="#7b5a49", width=max(1, round(1 / scale)))
    for section in [road, north]:
        points = np.c_[section["x"], section["z"]]
        mask = np.all(abs(points - mid) < np.array([W, H]) * scale / 2 + 60, axis=1)
        ids = np.flatnonzero(mask)
        if not len(ids):
            continue
        gaps = (
            np.where((np.diff(ids) > 1) | (np.linalg.norm(np.diff(points[ids], axis=0), axis=1) > 15))[0] + 1
        )
        for run in np.split(ids, gaps):
            if len(run) < 2:
                continue
            p = coords(points[run])
            width = max(
                6,
                round(
                    float(
                        np.median(
                            section[run]["laneWidth"]
                            * (section[run]["lanesSouth"] + section[run]["lanesNorth"])
                        )
                    )
                    / scale
                ),
            )
            pen.line(p, fill="#885827", width=width + 3, joint="curve")
            pen.line(p, fill="#ffbc43", width=width, joint="curve")
            # Show the surveyed span limits across coves and canyons.
            bridge = section["kind"][run] == 1
            for start, end in np.flatnonzero(np.diff(np.r_[False, bridge, False])).reshape(-1, 2):
                if end - start < 3:
                    continue
                pen.line(p[start:end], fill=INK, width=width + 6, joint="curve")
                pen.line(p[start:end], fill="#ffbc43", width=width, joint="curve")
    for x, z in things:
        pen.ellipse((x - 4, z - 4, x + 4, z + 4), fill="#b63d28", outline="white")
    face = font(24)
    occupied = []
    for text, (_, x, z) in sorted(labels.items(), key=lambda a: -a[1][0]):
        rect = pen.textbbox((x, z), text, font=face, anchor="mm")
        if rect[0] < 30 or rect[2] > W - 30 or rect[1] < 65 or rect[3] > H - 60:
            continue
        if any(
            a < rect[2] + 100 and c > rect[0] - 100 and b < rect[3] + 65 and d > rect[1] - 65
            for a, b, c, d in occupied
        ):
            continue
        occupied.append(rect)
        pen.text((x, z), text, font=face, anchor="mm", fill=INK, stroke_width=4, stroke_fill="#f8faf3")
        if len(occupied) >= 24:
            break
    pen.rectangle((0, 0, W, 60), fill=INK)
    pen.text((28, 33), title, font=font(35), anchor="lm", fill="white")
    pen.text((W - 30, 33), "Highway 1", font=font(29), anchor="rm", fill="#ffbc43")
    pen.rectangle((0, H - 45, W, H), fill=INK)
    pen.text(
        (26, H - 21),
        "© OpenStreetMap contributors   /   DataSF   /   USGS 3DEP",
        font=font(22),
        anchor="lm",
        fill="white",
    )
    length = 200 if scale > 0.5 else 100
    x = W - 200
    pen.line((x - length / scale, H - 23, x, H - 23), width=4, fill="white")
    for u in (x - length / scale, x):
        pen.line((u, H - 30, u, H - 16), fill="white", width=3)
    pen.text((x + 18, H - 21), f"{length} m", font=font(22), anchor="lm", fill="white")
    pen.text((W - 27, H - 21), "N ↑", font=font(23), anchor="rm", fill="white")
    img.quantize(192, method=Image.Quantize.FASTOCTREE).save(SHOTS / f"{index:02d}.png")
    print(title, mid.round(1), len(buildings), len(street), flush=True)


def counts():
    folder = Path(".work/next")
    checks = read(folder / "checks.json")
    totals = checks["totals"]
    maxima = checks["maxima"]
    raw = Counter()
    keys = read(OUT / "index.json")["near"]
    for key in keys:
        raw.update(read(folder / f"{key}.json")["counts"])
    lines = [
        "# Town plans",
        "",
        (
            "The yellow line follows Highway 1. White streets and paths, building outlines, "
            "tree crowns, parks and fields come from the tile files. Red dots mark signals. Brown lines follow streets with trams. "
            "Each plan faces north."
        ),
        "",
        *[f"{n}. [{v[0]}]({n:02d}.png)" for n, v in enumerate(VIEWS, 1)],
        "",
        "## Counts along the route",
        "",
        (
            "Features in the countryside between sections "
            "belong to the nearer town. Streets count clipped line segments, including paths. "
            "The three height columns count buildings by the source of their height."
        ),
        "",
        "| Section | Streets | Nodes | Buildings | Measured | Levels | Typical | Trees | Areas | Fences |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for row in checks["by_town"] + [dict(totals, name="Total")]:
        row["measured"] = sum(row.get(k, 0) for k in ("sf", "lidar", "osm"))
        columns = [
            "streets",
            "nodes",
            "buildings",
            "measured",
            "levels",
            "typical",
            "trees",
            "areas",
            "fences",
        ]
        lines.append("| " + row["name"] + " | " + " | ".join(f"{row.get(k, 0):,}" for k in columns) + " |")
    lines.extend(
        [
            "",
            "## Checks and limits",
            "",
            (
                f"Across {len(keys):,} ground tiles the largest street file is {maxima['street_bytes']:,.0f} bytes. "
                f"The maximum mismatch along {totals['seams']:,} shared edges is {maxima['tile_seam_m'] * 100:.1f} cm. "
                f"At {totals['highway_stations']:,} Highway 1 stations, the largest ground offset is {maxima['highway_gap_m'] * 100:.1f} cm. "
                f"At half-metre intervals along surface streets, the largest rise over 10 cm of travel is {maxima['street_step_m'] * 100:.1f} cm."
            ),
            "",
            (
                f"Of {totals['measured']:,} buildings with a measurement, {totals['within_1m']:,} are within 1 m "
                "of the source. This compares total roof height with the SF median, the median of valid "
                "interior 3DEP returns, or the mapped OSM height. Coverage is patchy along the coast. "
                "The levels and typical columns have no independent height measurement."
            ),
            "",
            (
                f"Pavement clearance trimmed {raw['trimmed']:,} outlines. "
                f"{raw['road_conflict']:,} outlines had too little area left to represent. "
                f"Small, invalid or degenerate outlines account for {sum(raw[k] for k in ('small_or_invalid_sf', 'invalid_outline', 'degenerate')):,} further omissions. "
                f"To fit dense tiles, the export omitted {raw['distant_paths']:,} path segments, "
                f"{raw['distant_mapped_trees']:,} distant mapped trees and {raw['thinned_canopy']:,} inferred crowns. "
                f"{raw['joined_crossings']:,} crossings share a junction record and {raw['implicit_entrances']:,} "
                "uncontrolled service entrances use the street endpoints. "
                "All downloaded geometries remain in the source cache."
            ),
            "",
            "See the [data credits](../../CREDITS.md).",
            "",
        ]
    )
    (SHOTS / "README.md").write_text("\n".join(lines))


if __name__ == "__main__":
    SHOTS.mkdir(exist_ok=True, parents=True)
    if Path(".work/next/checks.json").exists():
        counts()
    places = {p["name"]: p["s"] for p in read(OUT / "features.json")["places"]}
    road = np.fromfile(OUT / "road.bin", ROAD)
    north = np.fromfile(OUT / "north.bin", ROAD)
    for index, view in enumerate(VIEWS, 1):
        draw(index, *view, road, north, places)
