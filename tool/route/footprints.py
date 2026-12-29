"""Fetch OSM buildings in bounded intervals. Dense city blocks get smaller queries."""

import sys
import time

from common import RAW, ROOT, bounds, overpass, read
from sources import route_points


def intervals(stage):
    xy = route_points("all")
    lake = read(ROOT / "road.json")["lakeStreet"] // 4
    if stage in ("gate", "all"):
        w, s, e, n = bounds(xy[:lake + 1], 850)
        yield "buildings/gate", f"({s:.6f},{w:.6f},{n:.6f},{e:.6f})"
        if stage == "gate":
            return
    # Keep the original cache keys relative to Lake Street.
    xy = xy[lake:]
    a, b = read(ROOT / "road.json")["bigSur"]
    # Extra stations include buildings in tiles that straddle the handoff.
    a, b = a // 4 - lake - 1200, b // 4 - lake + 1200
    parts = [(a, b, 3000)]
    if stage == "all":
        parts += [
            (0, 3000, 600),
            (3000, 6600, 1200),
            (6600, 28500, 3600),
            (28500, 34000, 1100),
            (34000, 42500, 1750),
            (42500, a, 1000),
            (b, len(xy), 5000),
        ]
    for i, j, step in parts:
        for start in range(i, j, step):
            end = min(start + step, j)
            w, s, e, n = bounds(xy[start : end + 1], 850)
            box = f"({s:.6f},{w:.6f},{n:.6f},{e:.6f})"
            key = f"buildings/{start}_{end}_{s:.6f}_{w:.6f}_{n:.6f}_{e:.6f}"
            yield key, box


def download(stage):
    for key, box in intervals(stage):
        if (RAW / (key + ".json")).exists():
            continue
        rows = overpass(key, f"(way[building]{box};relation[building]{box};);")
        print(key, len(rows), flush=True)
        time.sleep(4)


if __name__ == "__main__":
    download(sys.argv[1])
