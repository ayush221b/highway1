"""Overpass context by route interval. Each response is independently resumable."""

import time

from common import RAW, bounds, overpass


def context(xy, buildings=False):
    result = {}
    stride = 1500 if buildings else 3000
    for start in range(0, len(xy), stride):
        w, s, e, n = bounds(xy[start : start + stride + 1], 850 if buildings else 1500)
        box = f"({s:.6f},{w:.6f},{n:.6f},{e:.6f})"
        if buildings:
            query = f"(way[building]{box};relation[building]{box};);"
            prefix = "buildings"
        else:
            filters = (
                'way[highway~"^(motorway|trunk|primary|secondary|tertiary|unclassified|residential|service|living_street|track|road)(_link)?$"]',
                "way[barrier=guard_rail]",
                "nwr[tourism=viewpoint]",
                "nwr[amenity=parking]",
                'node[place~"^(city|town|village|hamlet|suburb|locality)$"]',
                "nwr[highway=rest_area]",
                "way[natural=coastline]",
            )
            query = "(" + "".join(f + box + ";" for f in filters) + ");"
            prefix = "context"
        name = f"{prefix}/{start}_{s:.6f}_{w:.6f}_{n:.6f}_{e:.6f}"
        uncached = not (RAW / (name + ".json")).is_file()
        ways = overpass(name, query)
        if uncached:
            time.sleep(4)
        for item in ways:
            result[(item["type"], item["id"])] = item
        print(prefix, start * 4, len(ways), flush=True)
    return list(result.values())


if __name__ == "__main__":
    from pathway import lines

    context(lines()[1].xy)
