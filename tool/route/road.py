"""Build the road, feature ranges and road.bin format description."""

import re

import numpy as np
from common import ROAD, ROOT, dump, geographic, geometry, put, runs, world
from elevation import sample
from osm import context
from landmarks import PINS, TOWERS
from levels import slide
from pathway import chain, gate_context, interp, lines, residual
from scipy import ndimage as nd
from scipy.spatial import cKDTree
from scipy.interpolate import PchipInterpolator

ARCHES = {
    207427371: "Wildcat Creek",
    346400869: "Malpaso Creek",
    207427372: "Granite Canyon",
    349374503: "Garrapata Creek",
    120271130: "Rocky Creek",
    120270844: "Bixby Creek",
    121810897: "Big Creek",
}
# Settlement limits surveyed on Highway 1. Project them onto each direction.
TOWNS = [
    ("San Francisco", (-122.472720, 37.786317), (-122.472713, 37.717142)),
    ("Daly City", (-122.472713, 37.717142), (-122.485160, 37.668495)),
    ("Pacifica", (-122.488242, 37.658048), (-122.504466, 37.595326)),
    ("Montara", (-122.512311, 37.548163), (-122.517902, 37.534630)),
    ("Moss Beach", (-122.517902, 37.534630), (-122.500433, 37.517708)),
    ("El Granada", (-122.492243, 37.512913), (-122.451668, 37.491122)),
    ("Half Moon Bay", (-122.445667, 37.482436), (-122.427966, 37.441581)),
    ("Davenport", (-122.200476, 37.014134), (-122.184969, 37.005313)),
    ("Santa Cruz", (-122.082049, 36.962222), (-121.990675, 36.987664)),
    ("Capitola", (-121.990675, 36.987664), (-121.924308, 36.982751)),
    ("Aptos", (-121.924308, 36.982751), (-121.882169, 36.973574)),
    ("Watsonville", (-121.792955, 36.921992), (-121.770245, 36.872053)),
    ("Moss Landing", (-121.783954, 36.807602), (-121.783731, 36.792344)),
    ("Castroville", (-121.769333, 36.773858), (-121.765689, 36.757247)),
    ("Marina", (-121.793639, 36.718878), (-121.813672, 36.668609)),
    ("Seaside", (-121.829034, 36.638665), (-121.861438, 36.603407)),
    ("Monterey", (-121.861438, 36.603407), (-121.904543, 36.580072)),
    ("Carmel-by-the-Sea", (-121.912753, 36.567888), (-121.913272, 36.535502)),
    ("Carmel Highlands", (-121.936439, 36.516346), (-121.937737, 36.487288)),
    ("Big Sur Village", (-121.816498, 36.272764), (-121.791559, 36.260386)),
]


def towns(line):
    tree = cKDTree(line.xy)
    for name, a, b in TOWNS:
        i, j = tree.query([world(*a), world(*b)])[1]
        yield dict(name=name, start=int(i * 4), end=int(j * 4))


DESCRIPTIONS = {
    "Pacifica": "The road follows the coast toward the tunnels at Devil’s Slide.",
    "Montara": "The highway passes Montara State Beach at the foot of the mountain.",
    "Moss Beach": "The tide pools at Fitzgerald Marine Reserve lie west of town.",
    "El Granada": "The fishing boats in Pillar Point Harbor shelter behind the breakwater.",
    "Half Moon Bay": "Fields and beaches line the highway south of town.",
    "Davenport": "The road passes a small town above the cliffs north of Santa Cruz.",
    "Santa Cruz": "Highway 1 turns inland here to cross the San Lorenzo River.",
    "Capitola": "The village sits below the highway at the mouth of Soquel Creek.",
    "Aptos": "The freeway crosses Aptos Creek near the redwoods of Nisene Marks.",
    "Watsonville": "The highway skirts the farm fields of the Pajaro Valley.",
    "Moss Landing": "The highway runs between the harbor and Elkhorn Slough.",
    "Castroville": "Artichoke fields surround the town on the way to Monterey Bay.",
    "Marina": "Sand dunes separate the freeway from Monterey Bay.",
    "Seaside": "The road follows the dunes along the southern shore of Monterey Bay.",
    "Monterey": "The highway climbs away from the bay toward Carmel.",
    "Carmel-by-the-Sea": "The road leaves the divided highway and heads toward the Carmel River.",
    "Carmel Highlands": "The houses stand among pines on the slopes above the water.",
    "Big Sur Village": "The highway winds through redwoods beside the Big Sur River.",
    "Ragged Point": "The road descends from the cliffs toward the beaches of San Luis Obispo County.",
    "Lucia": "The highway runs along a narrow shelf above the Pacific.",
    "Gorda": "The road passes a small settlement on a bend above the ocean.",
    "San Simeon": "San Simeon Bay lies just west of the road to Hearst Castle.",
    "Pigeon Point": "A lighthouse stands on the headland west of the highway.",
    "Pescadero": "A side road follows the creek inland to the village.",
    "San Gregorio": "The road crosses the creek near San Gregorio State Beach.",
}


def number(value, default):
    m = re.match(r"[0-9.]+", str(value))
    return float(m[0]) if m else default


def tangent(xy):
    """Use only the current station and the station on either side.

    Unit heading follows the two-step chord. Signed Menger curvature is the
    inverse radius of the three-point circle, positive for a right turn.
    """
    dx, dz = np.gradient(xy, axis=0).T
    edges = np.diff(xy, axis=0)
    u, v = edges[:-1], edges[1:]
    lengths = np.linalg.norm(edges, axis=1)
    cross = u[:, 0] * v[:, 1] - u[:, 1] * v[:, 0]
    k = 2 * cross / (lengths[:-1] * lengths[1:] * np.linalg.norm(u + v, axis=1))
    return np.arctan2(dx, -dz), np.pad(k, 1, mode="edge")


def profile(h, kind, speed):
    surface = np.where((kind == 1) | (kind == 2), np.nan, h)
    for i, j in runs(~np.isfinite(surface)):
        # Start the fit just outside the DEM pixels at the portals/abutments.
        surface[max(0, i - 2) : j + 2] = np.nan
    good = np.flatnonzero(np.isfinite(surface))
    y = np.interp(np.arange(len(h)), good, surface[good])
    y = nd.gaussian_filter1d(nd.median_filter(y, 5), 3)
    # Bound vertical acceleration at the posted speed, retaining long grades.
    for _ in range(80):
        grade = np.gradient(y, 4)
        hard = (abs(grade) > 0.132) | (abs(np.gradient(grade, 4)) * speed**2 > 2.2)
        if not hard.any():
            break
        mix = nd.gaussian_filter1d(nd.maximum_filter1d(hard, 17).astype(float), 4)
        y += mix * (nd.gaussian_filter1d(y, 3) - y)
    return fit_ground(y, surface, speed)


def fit_ground(y, ground, speed):
    # Adjust whole vertical curves, including their lead-in and run-out.
    # Do not chase isolated DEM cliffs at the expense of grade or ride.
    original = y.copy()
    valid = np.isfinite(ground)
    for _ in range(3):
        delta = np.where(valid, ground - y, 0)
        error = abs(delta)
        misses = np.flatnonzero(error > 1.12)
        for k in misses[np.argsort(-error[misses])]:
            if abs(ground[k] - y[k]) < 1.12:
                continue
            lo, hi = max(0, k - 30), min(len(y), k + 31)
            z = y[lo:hi]
            g = ground[lo:hi]
            target = np.sign(ground[k] - y[k]) * min(0.25, abs(g[k - lo] - z[k - lo]) - 1.09)
            for width in (9, 6, 4, 3):
                w = np.exp(-0.5 * ((np.arange(lo, hi) - k) / width) ** 2)
                candidate = z + target * w
                if np.max(abs(candidate - original[lo:hi])) > 0.3:
                    continue
                dist = np.nan_to_num(abs(g - candidate))
                if np.any(dist > np.maximum(1.14, np.nan_to_num(abs(g - z)) + 0.001)):
                    continue
                grade = np.diff(candidate) / 4
                if (
                    abs(grade).max() < 0.134
                    and np.max(abs(np.diff(grade) / 4) * speed[lo + 1 : hi - 1] ** 2) < 2.4
                ):
                    z[:] = candidate
                    break
    return y


def carriageway(line, ways, divided, north=False):
    road = np.zeros(len(line.s), dtype=ROAD)
    road["x"], road["z"] = line.xy.T
    heading, curvature = tangent(line.xy)
    road["heading"] = heading
    road["curvature"] = curvature
    road["bank"] = np.clip(nd.gaussian_filter1d(road["curvature"], 4) * 4, -0.065, 0.065)
    road["divided"] = divided
    for town in towns(line):
        road["kind"][town["start"] // 4 : town["end"] // 4] = 3
    for idx, i in enumerate(line.ids):
        tags = ways[abs(i)]["tags"]
        a, b = np.searchsorted(line.s, line.edges[idx : idx + 2])
        rec = road[a:b]
        if not len(rec):
            continue
        if tags.get("bridge", "no") != "no":
            rec["kind"] = 1
        if tags.get("tunnel", "no") != "no":
            rec["kind"] = 2
        freeway = tags.get("highway") == "motorway"
        one = divided[a]
        total = int(number(tags.get("lanes"), 1 if one else 2))
        forward = int(number(tags.get("lanes:forward"), max(1, total // 2)))
        reverse = int(number(tags.get("lanes:backward"), max(1, total - forward)))
        south, other = (forward, reverse) if i > 0 else (reverse, forward)
        if one:
            south, other = (0, total) if north else (total, 0)
        rec["lanesSouth"], rec["lanesNorth"] = south, other
        rec["laneWidth"] = (
            np.clip(number(tags.get("width"), 0) / max(1, total), 2.9, 4)
            if "width" in tags
            else (3.66 if freeway else 3.4)
        )
        rec["shoulder"] = number(
            tags.get("shoulder:width"), 0.25 if tags.get("shoulder") == "no" else (2.5 if freeway else 1)
        )
        if a * 4 < line.lake:
            # No full motorway shoulders in the four-lane cut or at the
            # individual toll gates. The two-way deck is 19 m curb to curb.
            if tags.get("name") in ("Veterans Boulevard", "General Douglas MacArthur Tunnel"):
                rec["shoulder"] = .35
            if total == 1 or tags.get("median") == "movable":
                rec["shoulder"] = 0
        speed = tags.get("maxspeed:advisory", tags.get("maxspeed")) if a * 4 < line.lake else tags.get("maxspeed")
        if speed:
            rec["speedLimit"] = number(speed, 55) * (0.44704 if "mph" in speed else 1 / 3.6)
        else:
            rec["speedLimit"] = np.where(rec["kind"] == 3, 35, 65 if freeway else 55) * 0.44704
    side = np.column_stack((np.cos(heading), np.sin(heading)))
    half = 0.5 * (road["lanesSouth"] + road["lanesNorth"]) * road["laneWidth"] + road["shoulder"]
    offsets = np.column_stack(
        (np.zeros(len(road)), *[sign * (half + d) for sign in (-1, 1) for d in (1, 4, 7)])
    )
    h = sample(line.xy[:, None, :] + side[:, None, :] * offsets[:, :, None])
    road["y"] = profile(h[:, 0], road["kind"], road["speedLimit"])
    # Bare earth includes the ravine at Fort Baker, the Marin anchorage,
    # the strait and Fort Point. Follow the elevated approach to a shallow
    # crown over the shipping channel, then descend to the plaza.
    end = np.searchsorted(line.s, line.edges[1])
    y = road["y"]
    mid = int(cKDTree(line.xy).query(world(*PINS["Golden Gate Bridge"][:2]))[1])
    y[:end] = PchipInterpolator(
        [0, mid * .42, mid, end], [h[0, 0], 68, 76, y[end]]
    )(np.arange(end))
    road["grade"] = np.gradient(road["y"], 4)
    slide(road, world)
    return road, h


def structures(line, ways, road, h):
    bridges, tunnels = [], []
    for kind, target in [(1, bridges), (2, tunnels)]:
        for i, j in runs(road["kind"] == kind):
            ids = list(dict.fromkeys(abs(int(k)) for k in line.way_ids[i:j]))
            t = ways[ids[0]]["tags"]
            name = t.get("bridge:name", t.get("tunnel:name", t.get("name") or "Highway 1"))
            item = dict(name=name, start=i * 4, end=j * 4, length=(j - i) * 4, osm=ids)
            if kind == 1:
                arch = next((ARCHES[k] for k in ids if k in ARCHES), None)
                if arch:
                    item["name"] = arch + " Bridge"
                elif "Bridge" not in name:
                    item["name"] = name + " Bridge"
                clearance = road["y"][i:j] - h[i:j, 0]
                item.update(
                    type="arch" if arch else "beam", height=round(max(0, float(np.nanmax(clearance))), 2)
                )
            if t.get("median") == "movable":
                tree = cKDTree(line.xy)
                towers = [int(tree.query(world(*pin))[1] * 4) for pin in TOWERS]
                item.update(type="suspension", median="movable", medianColor="yellow",
                            osm=ways[ids[0]]["osm"], towers=towers, midspan=sum(towers) // 2)
            if 59766608 in ids:
                # One four-lane bore over two separately mapped carriageways.
                other = geometry(ways[23874453])[::-1]
                separation = np.linalg.norm(geometry(ways[59766608])[[0, -1]] - other[[0, -1]], axis=1)
                item.update(centreOffset=-round(float(separation.mean()) / 2, 2), northOsm=23874453)
            target.append(item)
    return bridges, tunnels


def features(line, ways, road, h, objects):
    bridges, tunnels = structures(line, ways, road, h)
    tree = cKDTree(line.xy)
    places = {
        "San Francisco": (line.lake, "Park Presidio Boulevard runs south through the Richmond District."),
        "Hearst Castle Road": (int(line.s[-1]), "The entrance road leads inland from San Simeon Bay."),
    }
    pins = {}
    for b in bridges:
        if b["type"] == "arch":
            name = b["name"]
            pins[name] = line.xy[(b["start"] + b["end"]) // 8]
            places[name] = (
                b["start"] - 120,
                "The concrete arch spans " + name.removesuffix(" Bridge") + " above the coast.",
            )
    for name, lon, lat in [
        ("Pigeon Point", -122.393, 37.182),
        ("Ragged Point", -121.327, 35.783),
        ("Gorda", -121.465, 35.878),
        ("Lucia", -121.573, 36.014),
    ]:
        pins[name] = world(lon, lat)
        places[name] = (int(tree.query(pins[name])[1] * 4), DESCRIPTIONS[name])
    turnouts, side_roads, rails = [], [], []
    classes = {
        "motorway": 4,
        "trunk": 4,
        "primary": 3,
        "secondary": 3,
        "tertiary": 2,
        "residential": 1,
        "unclassified": 1,
        "living_street": 1,
    }
    for obj in objects:
        t = obj.get("tags", {})
        name = t.get("name", "")
        if obj["type"] == "node":
            coords = np.array([world(obj["lon"], obj["lat"])])
        elif obj.get("geometry"):
            coords = geometry(obj)
        elif obj.get("bounds"):
            b = obj["bounds"]
            coords = np.array([world((b["minlon"] + b["maxlon"]) / 2, (b["minlat"] + b["maxlat"]) / 2)])
        else:
            continue
        if t.get("place") and name in DESCRIPTIONS:
            d, k = tree.query(coords[0])
            if d < 4000:
                places[name] = (int(k * 4), DESCRIPTIONS[name])
                pins[name] = coords[0]
        if (
            t.get("tourism") == "viewpoint"
            or t.get("amenity") == "parking"
            or t.get("highway") == "rest_area"
        ):
            point = coords.mean(0)
            d, k = tree.query(point)
            if d <= (400 if t.get("tourism") else 65) and t.get("access") not in (
                "private",
                "customers",
                "no",
            ):
                turnouts.append(
                    dict(
                        name=name,
                        s=int(k * 4),
                        x=round(point[0], 2),
                        z=round(point[1], 2),
                        type="viewpoint" if t.get("tourism") else "turnout",
                    )
                )
        if obj["type"] != "way" or obj["id"] in ways or len(coords) < 2:
            continue
        barrier = t.get("barrier") == "guard_rail"
        if not barrier and "highway" not in t:
            continue
        dist = chain(coords)
        if dist[-1] < 0.1:
            continue
        u = np.unique(np.r_[dist, np.arange(0, dist[-1], 16)])
        pts = interp(u, dist, coords)
        d, k = tree.query(pts)
        for i, j in runs(d <= 400):
            if j - i < 2:
                continue
            keep = np.isin(u[i:j], dist)
            keep[[0, -1]] = True
            poly = pts[i:j][keep].round(2).tolist()
            if barrier:
                start = min(int(k[i:j].min() * 4), int(line.s[-1]) - 4)
                rails.append(
                    dict(start=start, end=max(start + 4, int(k[i:j].max() * 4)), points=poly, source="osm")
                )
            else:
                cls = classes.get(t["highway"].removesuffix("_link"), 0)
                side_roads.append(dict(name=name, widthClass=cls, points=poly,
                                       layer=int(float(t.get("layer", "0").split(";")[0])), osm=obj["id"]))
    for side, probe in [("left", h[:, 1:4]), ("right", h[:, 4:7])]:
        drop = np.any(road["y"][:, None] - probe > 6, axis=1)
        for i, j in runs(nd.binary_closing(drop, iterations=3) & (road["kind"] != 2)):
            rails.append(dict(start=i * 4, end=j * 4, side=side, source="drop"))
    for name, (lon, lat, description) in PINS.items():
        pins[name] = world(lon, lat)
        s = int(tree.query(pins[name])[1] * 4)
        if name == "Vista Point":
            s = 0
        places[name] = (s, description)
    labels = []
    for name, (s, text) in places.items():
        x, z = pins.get(name, line.xy[s // 4])
        labels.append(dict(name=name, s=s, description=text, x=round(x, 2), z=round(z, 2)))
    return dict(
        bridges=bridges,
        tunnels=tunnels,
        towns=list(towns(line)),
        places=sorted(labels, key=lambda p: p["s"]),
        turnouts=sorted(turnouts, key=lambda p: p["s"]),
        sideRoads=side_roads,
        guardRails=rails,
    )


def match_approaches(south, north, road, other):
    # Where the ramps converge, bare earth at the two carriageways can
    # differ by several metres. Ease the northbound line to the same surface
    # well before the edges touch, including the fall across the bank.
    start = np.searchsorted(north.s, north.edges[1])
    stop = north.lake // 4
    xy = north.xy[start:stop]
    k, delta = residual(xy, south.xy[:south.lake // 4 + 1])
    sep = np.linalg.norm(delta, axis=1)
    side = np.column_stack((np.cos(road["heading"][k]), np.sin(road["heading"][k])))
    along = chain(south.xy[:south.lake // 4 + 1])
    at = along[k] + np.linalg.norm(xy - delta - south.xy[k], axis=1)
    height = np.interp(at, along, road["y"][:len(along)]) - np.tan(road["bank"][k]) * (side * delta).sum(1)
    # Leave the original Lake Street station untouched.
    t = np.clip(1 - nd.distance_transform_edt(sep > 12) * 4 / 160, 0, 1) * np.clip((north.lake - north.s[start:stop]) / 100, 0, 1)
    y = other["y"][start:stop]
    y += (height - y) * t**2 * (3 - 2 * t)
    other["grade"] = np.gradient(other["y"], 4)


def build():
    ways, south, north = lines()
    shared = np.intersect1d(south.ids, north.ids)
    a, b = [~np.isin(l.way_ids, shared) for l in (south, north)]
    road, h = carriageway(south, ways, a)
    other, _ = carriageway(north, ways, b, True)
    match_approaches(south, north, road, other)
    sections = []
    offset = 0
    for (i, j), (u, v) in zip(runs(a), runs(b), strict=True):
        sections.append(dict(start=4 * i, end=4 * j, first=offset, count=v - u))
        offset += v - u
    objects = context(south.xy[south.lake // 4 :])
    by_id = {(obj["type"], obj["id"]): obj for obj in objects}
    for obj in gate_context():
        tags = obj.get("tags", {})
        if tags.get("highway") or tags.get("barrier") == "guard_rail" or tags.get("tourism"):
            by_id[obj["type"], obj["id"]] = obj
    data = features(south, ways, road, h, by_id.values())
    fields = [dict(name=k, offset=ROAD.fields[k][1], type=ROAD[k].name) for k in ROAD.names]
    lat = geographic(*south.xy.T)[1]
    big = np.flatnonzero((lat >= 36.24) & (lat <= 36.56))
    meta = dict(
        featuresComplete=True,
        lakeStreet=south.lake,
        count=len(road),
        step=4,
        length=int(south.s[-1]),
        mappedLength=south.mapped,
        byteOrder="little",
        stride=ROAD.itemsize,
        fields=fields,
        frame="x = UTM 10N easting - 500000, z = 4000000 - northing, y = elevation in metres",
        heading="Southbound radians clockwise from north, positive curvature bends right",
        kind=["open", "bridge", "tunnel", "town"],
        northSections=sections,
        northCount=offset,
        curvature="Signed inverse circumradius of consecutive stations, 1/m",
        terrain="Fit terrain to road y at grade (kind 0 or 3). Keep bare ground under bridges and above tunnels.",
        northLayout="Stored southwards every 4 m along the north carriageway. first is a record index. South s ranges are half-open.",
        bigSur=[int(4 * (big[0] - 1)), int(4 * (big[-1] + 1))],
    )
    for name, r in [("road", road), ("north", other[b])]:
        print(name, len(r), "max grade", np.max(abs(r["grade"])))
        put(ROOT / (name + ".bin"), r.tobytes())
    print({k: len(v) for k, v in data.items()}, meta["bigSur"])
    dump(ROOT / "features.json", data)
    dump(ROOT / "road.json", meta, 2)


if __name__ == "__main__":
    build()
