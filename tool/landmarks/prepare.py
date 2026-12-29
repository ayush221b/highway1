"""Run before Blender. Reuse the route projection and DataSF's measured roofs."""
import csv
import json
import math
import os
import sys
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'route'))
from common import world
from survey import prepare

cache = Path('.work')
cache.mkdir(exist_ok=True)
sites = {}
for row in csv.DictReader(open('tool/landmarks/sites.csv')):
    lat, lon = float(row['lat']), float(row['lon'])
    x, z = world(lon, lat)
    turn = float(row['bearing']) - (lon+123)*math.sin(math.radians(lat))
    sites[row['name']] = dict(x=round(x, 3), z=round(z, 3), y=float(row['base']),
                              turn=round(math.radians(turn), 7), reach=int(row['reach']),
                              radius=int(row['radius']), ground=row['ground'])
(cache/'catalog.json').write_text(json.dumps(sites))

sf = cache/'sf.json'
if not sf.exists():
    query = urlencode({'$select': 'sf16_bldgid,shape,gnd_min_m,peak_1st_m,hgt_median_m',
                       '$where': 'within_box(shape,37.805,-122.425,37.771,-122.383)'
                                 ' AND hgt_median_m::number > 34',
                       '$limit': 5000, '$order': 'sf16_bldgid'})
    req = Request('https://data.sf.gov/resource/ynuv-fyni.json?'+query,
                  headers={'User-Agent': 'CoastMap/1.0'})
    with urlopen(req, timeout=40) as response:
        sf.write_bytes(response.read())

# Oriented rectangles at skyline distance. Take axes from the longest wall.
out = []
center = sites['skyline']
for row in json.loads(sf.read_text()):
    for polygon in row['shape']['coordinates']:
        x, z = world(*np.array(polygon[0]).T)
        p = np.array([x, -z]).T
        edges = np.diff(p, axis=0)
        u = edges[np.argmax(np.linalg.norm(edges, axis=1))]
        u /= np.linalg.norm(u)
        axes = np.array([u, [-u[1], u[0]]])
        local = p @ axes.T
        mid = (local.min(0)+local.max(0))/2 @ axes
        if any(math.hypot(mid[0]-sites[k]['x'], mid[1]+sites[k]['z']) < 38
               for k in ['pyramid', 'salesforce']):
            continue
        base = float(row['gnd_min_m'])
        height = float(row['peak_1st_m'])-base
        out.append([mid[0]-center['x'], mid[1]+center['z'], base, *np.ptp(local, axis=0),
                    height, math.atan2(u[1], u[0]), row['sf16_bldgid']])
assert 200 < len(out) < 5000
(cache/'roofs.json').write_text(json.dumps(out))
print(len(out), 'footprint masses')

prepare(Path(os.environ.get('ROUTE', 'route_data')), sites)
