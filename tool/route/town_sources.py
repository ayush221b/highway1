"""Public, anonymous downloads. Cache validated responses independently."""

import os
import subprocess
import time
from urllib.parse import urlencode

import numpy as np
import rasterio
from common import RAW, bounds, geographic, read
from shapely import LineString

CACHE = RAW / "towns"
PC = "https://planetarycomputer.microsoft.com/api/"
SAMPLE = ("44_-176", "45_-176", "48_-144", "49_-144")
CATALOG = "3dep-lidar-hag"


def download(path, url, params, pause=1, attempts=3):
    if path.exists():
        return path
    path.parent.mkdir(parents=True, exist_ok=True)
    part = path.with_suffix(".part")
    for attempt in range(attempts):
        time.sleep(pause * (2**attempt))
        try:
            query = urlencode(params)
            target = ["--data", query, url] if len(query) > 7000 else [url + "?" + query]
            subprocess.run(
                [
                    "curl",
                    "-q",
                    "-fsSL",
                    "--max-time",
                    "125",
                    "-A",
                    "Highway1-CoastMap/1.0",
                    "-o",
                    str(part),
                    *target,
                ],
                check=True,
                timeout=135,
            )
            if path.suffix == ".json":
                data = read(part)
                if isinstance(data, dict) and any(k in data for k in ("remark", "error", "detail")):
                    raise ValueError(str(data.get("remark", "query failed"))[:160])
            else:
                with rasterio.open(part) as ds:
                    if ds.count not in (1, 2) or ds.dtypes[0] != "float32":
                        raise ValueError("Expected a height raster")
                    ds.read(1)
            part.replace(path)
            print(path.name, path.stat().st_size, flush=True)
            return path
        except (ValueError, OSError, subprocess.SubprocessError) as e:
            part.unlink(missing_ok=True)
            print(path.name, str(e)[:160], flush=True)
            if attempt + 1 == attempts:
                raise


def sf():
    for dataset, geom, fields, order in [
        ("ynuv-fyni", "shape", "mblr,shape,hgt_median_m,hgt_stdcm,hgt_maxcm", "sf16_bldgid"),
        (
            "wv5m-vpq2",
            "the_geom",
            "parcel_number,year_property_built,number_of_stories,use_definition",
            "row_id",
        ),
        ("tkzw-k3nq", "point", "latitude,longitude,species,mapdbh", "treeid"),
    ]:
        for page in range(100):
            params = {
                "$select": fields,
                "$limit": 20000,
                "$offset": page * 20000,
                "$order": order,
                "$where": f"within_box({geom},37.815,-122.505,37.701,-122.446)",
            }
            if geom == "point":
                params["$where"] = (
                    "latitude between 37.701 and 37.815 and longitude between -122.505 and -122.446"
                )
            if geom == "the_geom":
                params["$where"] += " and closed_roll_year=2025"
            path = download(
                CACHE / f"{dataset}-{page}.json", f"https://data.sf.gov/resource/{dataset}.json", params
            )
            if len(read(path)) < 20000:
                break


def extras(name, region):
    filters = [
        'node[highway~"^(traffic_signals|crossing|stop|street_lamp|bus_stop|give_way)$"]',
        "node[emergency=fire_hydrant]",
        "node[traffic_sign]",
        "node[natural=tree]",
        'node[man_made~"^(flagpole|street_cabinet)$"]',
        "node[power=pole]",
        'node[amenity~"^(bench|shelter|waste_basket|fuel|restaurant|cafe|school|hospital)$"]',
        "node[shop]",
        'way[railway~"^(tram|light_rail)$"]',
        'way[highway~"^(path|pedestrian|cycleway|footway)$"][footway!=sidewalk]',
        'way[barrier~"^(fence|wall|hedge)$"]',
        'way[landuse~"^(farmland|farmyard|orchard|vineyard|cemetery|meadow|grass|plant_nursery|greenhouse_horticulture)$"]',
        'way[natural~"^(beach|sand|water)$"]',
        'way[leisure~"^(pitch|park|golf_course)$"]',
        "way[place=square]",
    ]
    query = "[out:json][timeout:30];(" + "".join(f"{f}({region});" for f in filters) + ");out geom;"
    host = os.getenv("OVERPASS_HOST", "overpass-api.de")
    return download(
        CACHE / "osm" / f"{name}.json", f"https://{host}/api/interpreter", {"data": query}, pause=4
    )


def additional_osm(xy, sample):
    if sample:
        return [
            extras("judah", "37.757,-122.491,37.770,-122.463"),
            extras("hmb", "37.461,-122.446,37.475,-122.419"),
        ]
    paths = [
        download(
            CACHE / "osm" / "marin.json",
            "https://overpass-api.de/api/interpreter",
            {
                "data": "[out:json][timeout:100];(way[highway](37.786,-122.50,37.85,-122.461);"
                "way[building](37.786,-122.50,37.85,-122.461););out geom;"
            },
            pause=4,
        )
    ]
    for i in range(0, len(xy) - 1, 4500):
        line = LineString(xy[i : i + 4501]).simplify(65)
        # In sparsely mapped country a box is cheaper than a long polygon.
        if line.bounds[1] > 0:
            w, s, e, n = bounds(xy[i : i + 4501], 1050)
            paths.append(extras(f"{i}_{s:.6f}_{w:.6f}", f"{s:.6f},{w:.6f},{n:.6f},{e:.6f}"))
            continue
        edge = line.buffer(1030).simplify(65).exterior
        lon, lat = geographic(*edge.xy)
        poly = " ".join(f"{y:.6f} {x:.6f}" for x, y in zip(lon, lat))
        paths.append(extras(f"{i}_{poly[:18].replace(' ', '_')}", f'poly:"{poly}"'))
    return paths


def catalog():
    path = download(
        CACHE / "lidar.json",
        PC + "stac/v1/search",
        {"collections": CATALOG, "bbox": "-122.6,35.5,-121.06,37.91", "limit": 1000},
    )
    data = read(path)
    if any(link["rel"] == "next" for link in data["links"]):
        raise ValueError("Incomplete lidar catalog")
    return sorted(data["features"], key=lambda f: f["properties"]["end_datetime"], reverse=True)


def hag_chunks(tiles):
    # Fetch public, uncoloured float windows, retaining 2 m horizontal spacing.
    windows = {}
    for key in tiles:
        origin = np.array(key.split("_"), int) * 1024
        windows[key] = bounds(np.array([origin, origin + 1024]), 128)
    for f in catalog():
        w, s, e, n = f["bbox"]
        cover = {k: b for k, b in windows.items() if b[0] < e and b[2] > w and b[1] < n and b[3] > s}
        if not cover:
            continue
        l, b, r, t = np.array(list(cover.values())).T
        x0, y0, x1, y1 = max(l.min(), w), max(b.min(), s), min(r.max(), e), min(t.max(), n)
        width, height = int(np.ceil((x1 - x0) * 45200)), int(np.ceil((y1 - y0) * 55700))
        if min(width, height) < 2:
            continue
        box = f"{x0:.7f},{y0:.7f},{x1:.7f},{y1:.7f}"
        path = CACHE / "hag" / f"{f['id']}_{box}.tif"
        url = PC + f"data/v1/item/bbox/{box}/{width}x{height}.tif"
        params = {"collection": CATALOG, "item": f["id"], "assets": "data", "return_mask": "false"}
        overview = download(path, url, params)
        if max(width, height) <= 2048:
            yield overview, cover.keys()
            continue
        # The public endpoint caps each dimension at 2048. Check where the
        # survey actually returned heights before requesting native windows.
        with rasterio.open(overview) as src:
            mask = src.read(1)
            for j in range(0, height, 2048):
                for i in range(0, width, 2048):
                    dx, dy = min(width - i, 2048), min(height - j, 2048)
                    left = x0 + i * (x1 - x0) / width
                    right = x0 + (i + dx) * (x1 - x0) / width
                    top = y1 - j * (y1 - y0) / height
                    bottom = y1 - (j + dy) * (y1 - y0) / height
                    keys = [
                        k
                        for k, bbox in cover.items()
                        if bbox[0] < right and bbox[2] > left and bbox[1] < top and bbox[3] > bottom
                    ]
                    if not keys:
                        continue
                    window = src.window(left, bottom, right, top)
                    a = mask[window.toslices()]
                    if not ((a > -1) & (a < 110)).any():
                        continue
                    extent = f"{left:.7f},{bottom:.7f},{right:.7f},{top:.7f}"
                    sub = CACHE / "hag" / f"{f['id']}_{extent}.tif"
                    url = PC + f"data/v1/item/bbox/{extent}/{dx}x{dy}.tif"
                    yield download(sub, url, params), keys


def places():
    host = os.getenv("OVERPASS_HOST", "overpass-api.de")
    path = download(
        CACHE / "places.json",
        f"https://{host}/api/interpreter",
        {
            "data": '[out:json][timeout:50];node[place~"^(city|town|village|hamlet|locality)$"]'
            "(35.5,-122.6,37.92,-121.05);out body;"
        },
        pause=4,
    )
    return read(path)["elements"]


def population():
    url = (
        "https://tigerweb.geo.census.gov/arcgis/rest/services/TIGERweb/"
        "Places_CouSub_ConCity_SubMCD/MapServer/"
    )
    pop = {}
    for layer in [25, 26]:
        path = download(
            CACHE / f"population-{layer}.json",
            url + f"{layer}/query",
            {"where": "STATE='06'", "outFields": "BASENAME,POP100", "returnGeometry": "false", "f": "json"},
        )
        data = read(path)
        if data.get("exceededTransferLimit"):
            raise ValueError("Incomplete Census place table")
        for record in data["features"]:
            t = record["attributes"]
            pop[t["BASENAME"]] = int(t["POP100"])
    return pop
