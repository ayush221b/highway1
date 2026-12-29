"""Trace each legal direction through SR 1, keeping way boundaries for tags."""

import heapq
from collections import defaultdict

import numpy as np
from common import geographic, geometry, overpass
from scipy.ndimage import gaussian_filter1d
from scipy.spatial import cKDTree

# The parking loop only feeds northbound US 101. Start abeam Vista Point,
# where the Alexander Avenue ramp joins the southbound carriageway.
START = (37.8324326, -122.4810090)
NORTH = (37.8325302, -122.4809568)
LAKE = (37.7863168, -122.4727203)
LAKE_NORTH = (37.7863233, -122.4725765)
END = (35.6438848, -121.1854529)


def trace(ways, first, last):
    links = defaultdict(list)
    for w in ways:
        p, q = [(g["lat"], g["lon"]) for g in (w["geometry"][0], w["geometry"][-1])]
        d = np.linalg.norm(np.diff(geometry(w), axis=0), axis=1).sum()
        direction = w["tags"].get("oneway")
        if direction != "-1":
            links[p].append((q, d, w["id"]))
        if direction not in ("yes", "1", "true"):
            links[q].append((p, d, -w["id"]))
    queue = [(0, first, [])]
    visited = set()
    while queue:
        cost, p, ids = heapq.heappop(queue)
        if p == last:
            return ids
        if p in visited:
            continue
        visited.add(p)
        for q, d, i in links[p]:
            if q not in visited:
                heapq.heappush(queue, (cost + d, q, ids + [i]))
    raise ValueError(f"No continuous OSM path between {first} and {last}")


def gate_context():
    box = "(37.80,-122.497,37.841,-122.456)"
    return overpass("gate", f"(way[highway]{box};way[barrier]{box};nwr[tourism=viewpoint]{box};);")


def route():
    relation = overpass("osm_relation_2453569", "rel(2453569);way(r);")
    # The CA 1 relation stops at the county boundary in the strait. Follow
    # US 101 to it, then stay on the relation through exit 438, not Doyle Dr.
    marin = [w for w in gate_context() if w["tags"].get("highway") == "motorway"
             and max(g["lat"] for g in w["geometry"]) > 37.826]
    ways = relation + marin
    south = trace(ways, START, LAKE)
    north = [-i for i in reversed(trace(ways, LAKE_NORTH, NORTH))]
    return {w["id"]: w for w in ways}, south, north, relation


def interp(at, distances, points):
    return np.column_stack([np.interp(at, distances, v) for v in points.T])


def chain(points):
    return np.r_[0, np.cumsum(np.linalg.norm(np.diff(points, axis=0), axis=1))]


def residual(points, xy):
    """Displacement from the closest segment, not just the closest station."""
    k = cKDTree(xy).query(points)[1]
    a = np.clip(np.column_stack((k - 1, k)), 0, len(xy) - 2)
    v = xy[a + 1] - xy[a]
    u = points[:, None, :] - xy[a]
    t = np.clip((v * u).sum(2) / (v * v).sum(2), 0, 1)
    delta = u - v * t[:, :, None]
    choice = np.arange(len(points)), np.linalg.norm(delta, axis=2).argmin(1)
    return a[choice], delta[choice]


def constrain(nodes, xy):
    # A chord across a bend cuts farther inside than the continuous fit.
    # Translate both ends along the local normal to retain station spacing.
    for _ in range(6):
        a, delta = residual(nodes[1:-1], xy)
        length = np.linalg.norm(delta, axis=1)
        bad = length > 0.98
        if not bad.any():
            break
        moves = delta[bad] * (1 - 0.95 / length[bad, None])
        correction = np.zeros_like(xy)
        for k in (0, 1):
            np.add.at(correction, a[bad] + k, moves)
        xy += correction / np.maximum(1, np.bincount(np.r_[a[bad], a[bad] + 1], minlength=len(xy)))[:, None]


class Line:
    def __init__(self, ways, ids, *, prefix=False):
        blocks = [geometry(ways[abs(i)])[:: 1 if i > 0 else -1] for i in ids]
        coords = np.vstack([b[:-1] for b in blocks] + [blocks[-1][-1:]])
        s = chain(coords)
        self.ids = np.array(ids)
        self.mapped = float(s[-1])
        self.nodes = coords
        # Smooth at metre spacing. Limit displacement everywhere, then measure
        # chainage again so the final stations remain four metres apart.
        u = np.linspace(0, s[-1], int(np.ceil(s[-1])) + 1)
        raw = interp(u, s, coords)
        delta = gaussian_filter1d(raw, 7, axis=0, mode="nearest") - raw
        delta[[0, -1]] = 0
        smooth = raw + delta / np.maximum(1, np.linalg.norm(delta, axis=1) / 0.92)[:, None]
        distance = chain(smooth)
        edges = s[np.cumsum([0] + [len(b) - 1 for b in blocks])]
        self.edges = np.interp(edges, u, distance)
        # End the extension exactly at the old survey datum. Spread the
        # sub-sample rounding over the approach, never resample the coast.
        if prefix:
            factor = round(distance[-1] / 4) * 4 / distance[-1]
            distance *= factor
            self.edges *= factor
        self.s = np.arange(0, round(distance[-1]) if prefix else distance[-1], 4.0)
        self.xy = interp(self.s, distance, smooth)
        constrain(coords, self.xy)
        self.way = np.searchsorted(self.edges, self.s, side="right") - 1
        self.way_ids = self.ids[self.way]


    def append(self, coast):
        self.lake = len(self.xy) * 4
        self.nodes = np.vstack((self.nodes[:-1], coast.nodes))
        self.mapped += coast.mapped
        self.xy = np.vstack((self.xy, coast.xy))
        self.s = np.r_[self.s, coast.s + self.lake]
        self.ids = np.r_[self.ids, coast.ids]
        self.edges = np.r_[self.edges[:-1], coast.edges + self.lake]
        self.way_ids = np.r_[self.way_ids, coast.way_ids]


def deck(ways, south, north):
    # OSM traces two paths for the reversible lanes. Pair them by distance
    # along the deck, retaining the bend around the Marin anchorage. Ease
    # onto the individual paths as the carriageways fan out at the plaza.
    def points(ids):
        blocks = [geometry(ways[i]) for i in ids]
        return np.vstack([blocks[0]] + [b[1:] for b in blocks[1:]])

    a, b = points(south), points([-k for k in north[::-1]])[::-1]
    u, v = chain(a), chain(b)
    t = np.unique(np.r_[u / u[-1], v / v[-1], np.linspace(0, 1, 301)])
    mid = (interp(t * u[-1], u, a) + interp(t * v[-1], v, b)) / 2
    way = ways[south[-1]]
    for path, d in [(a, u), (b, v)]:
        blend = np.clip((1 - t) * d[-1] / 90, 0, 1)
        xy = mid + (interp(t * d[-1], d, path) - mid) * (1 - blend**2 * (3 - 2 * blend))[:, None]
        lon, lat = geographic(*xy.T)
        yield dict(way, geometry=[dict(lon=x, lat=y) for x, y in zip(lon, lat)],
                   osm=south + [-k for k in north], tags={**way["tags"], "lanes": "6", "width": "19",
                                          "shoulder": "no", "median": "movable"})


def lines():
    ways, a, b, relation = route()
    i, j = a.index(537838948) + 1, b.index(-595194543) + 1
    south_deck, north_deck = deck(ways, a[:i], b[:j])
    shared = south_deck["id"]
    ways[shared] = south_deck
    south = Line(ways, [shared, *a[i:]], prefix=True)
    north = Line({**ways, shared: north_deck}, [shared, *b[j:]], prefix=True)
    south.append(Line(ways, trace(relation, LAKE, END)))
    north.append(Line(ways, [-k for k in reversed(trace(relation, END, LAKE_NORTH))]))
    return ways, south, north
