"""Shared coordinate frame, binary layouts and cache. All raster rows run south."""
from pathlib import Path
import json
import os
import time
from urllib.request import Request, urlopen
from urllib.parse import urlencode

import numpy as np
from PIL import Image

ROOT = Path(os.getenv("ROUTE_ROOT", Path(__file__).resolve().parents[2]/"route_data"))
RAW = ROOT / "raw"
ROAD = np.dtype([(k, "<f8") for k in ("x", "z")] +
                [(k, "<f4") for k in "y heading grade curvature bank laneWidth shoulder speedLimit".split()] +
                [(k, "u1") for k in "lanesSouth lanesNorth kind divided".split()])
PLANT = np.dtype([(k, "<u2") for k in ("x", "z", "height")] +
                 [(k, "u1") for k in "kind turn r g b spare".split()])
# GRS80 transverse Mercator, central meridian 123 W (EPSG:26910).
A = 6378137.0
E = 0.00669438002290
EP = E / (1 - E)
K = .9996
C0 = 1 - E / 4 - 3 * E**2 / 64 - 5 * E**3 / 256


def world(lon, lat):
    p = np.radians(lat)
    t = np.tan(p)
    c = EP * np.cos(p)**2
    a = np.radians(np.asarray(lon) + 123) * np.cos(p)
    n = A / np.sqrt(1 - E * np.sin(p)**2)
    m = A * (C0*p - (3*E/8 + 3*E**2/32 + 45*E**3/1024)*np.sin(2*p)
             + (15*E**2/256 + 45*E**3/1024)*np.sin(4*p) - 35*E**3/3072*np.sin(6*p))
    x = K*n*(a + (1-t*t+c)*a**3/6 + (5-18*t*t+t**4+72*c-58*EP)*a**5/120)
    y = K*(m + n*t*(a*a/2 + (5-t*t+9*c+4*c*c)*a**4/24
                    + (61-58*t*t+t**4+600*c-330*EP)*a**6/720))
    return x, 4000000 - y


def geographic(x, z):
    mu = (4000000 - np.asarray(z)) / (K*A*C0)
    e = (1 - np.sqrt(1-E)) / (1 + np.sqrt(1-E))
    p = (mu + (1.5*e-27*e**3/32)*np.sin(2*mu)
         + (21*e*e/16-55*e**4/32)*np.sin(4*mu)
         + 151*e**3/96*np.sin(6*mu) + 1097*e**4/512*np.sin(8*mu))
    d = np.asarray(x)*np.sqrt(1-E*np.sin(p)**2)/(K*A)
    t = np.tan(p)
    c = EP*np.cos(p)**2
    lon = (d - (1+2*t*t+c)*d**3/6 +
           (5-2*c+28*t*t-3*c*c+8*EP+24*t**4)*d**5/120) / np.cos(p)
    lat = p - (1+c)*t*(d*d/2 - (5+3*t*t+10*c-4*c*c-9*EP)*d**4/24
                        + (61+90*t*t+298*c+45*t**4-252*EP-3*c*c)*d**6/720)
    return np.degrees(lon)-123, np.degrees(lat)


def geometry(w):
    return np.column_stack(world(*np.array([(p['lon'], p['lat']) for p in w['geometry']]).T))


def bounds(points, pad=0):
    (x, z), (u, v) = points.min(0)-pad, points.max(0)+pad
    lon, lat = geographic([x, u, u, x], [z, z, v, v])
    return lon.min(), lat.min(), lon.max(), lat.max()


def put(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    tmp.write_bytes(data)
    tmp.replace(path)


def dump(path, value, indent=None):
    put(path, (json.dumps(value, ensure_ascii=False, allow_nan=False, indent=indent,
                          separators=(',', ':')) + '\n').encode())


def read(path):
    return json.loads(path.read_bytes())


def fetch(path, url, params=None, attempts=5, timeout=65, size=None):
    if path.is_file():
        return path
    if params:
        url += '?' + urlencode(params, safe=',')
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + '.part')
    for attempt in range(attempts):
        try:
            req = Request(url, headers={'User-Agent': 'CoastMap/1.0'})
            with urlopen(req, timeout=timeout) as r:
                tmp.write_bytes(r.read())
            if path.suffix == '.json':
                obj = read(tmp)
                if 'remark' in obj or 'error' in obj or 'detail' in obj:
                    raise ValueError(str(obj)[:180])
            else:
                with Image.open(tmp) as im:
                    if size and im.size != size:
                        raise ValueError(f'{im.size} != {size}')
                    if path.suffix == '.tif' and im.mode != 'F':
                        raise ValueError(im.mode)
                    # Esri omits 128px TIFF blocks entirely over open water.
                    if path.suffix != '.tif' or 0 not in im.tag_v2.get(324, ()):
                        im.load()
                    elif any(a+b > tmp.stat().st_size for a,b in
                             zip(im.tag_v2[324],im.tag_v2[325]) if a):
                        raise ValueError('incomplete sparse TIFF')
            tmp.replace(path)
            return path
        except (OSError, ValueError, SyntaxError) as ex:
            tmp.unlink(missing_ok=True)
            if attempt + 1 == attempts:
                raise
            wait = max(2**(attempt+1), int(getattr(ex, 'headers', {}).get('Retry-After', 0)))
            print(path.name, str(ex)[:100], 'retry in', wait, flush=True)
            time.sleep(wait)


def overpass(name, query):
    server = ('overpass.private.coffee' if os.getenv('OVERPASS_MIRROR')=='1'
              else 'overpass-api.de')
    path = fetch(RAW / f'{name}.json', f'https://{server}/api/interpreter',
                 {'data': '[out:json][timeout:100];' + query + 'out geom;'}, timeout=120)
    return read(path)['elements']


def runs(mask):
    changes = np.diff(np.r_[False, mask, False].astype(int))
    return zip(np.flatnonzero(changes == 1).tolist(), np.flatnonzero(changes == -1).tolist())


def coverage(points, size, radius):
    """Union of grid cells intersecting discs along the sampled centreline."""
    cells = set()
    # Reject distant cells by centre, then use exact distance to each rectangle.
    from scipy.spatial import cKDTree
    tree = cKDTree(points)
    for i in range(int((points[:, 0].min()-radius)//size), int((points[:, 0].max()+radius)//size)+1):
        for j in range(int((points[:, 1].min()-radius)//size), int((points[:, 1].max()+radius)//size)+1):
            c = (np.array([i,j])+.5)*size
            if tree.query(c)[0] > radius + .708*size + 2:
                continue
            if np.min(np.linalg.norm(np.maximum(abs(points-c)-size/2, 0), axis=1)) <= radius+2:
                cells.add((i,j))
    return cells
