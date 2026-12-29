"""Public map inputs and gridded terrain for the bay and coastal models."""
import json
from functools import lru_cache
from math import atan2, cos, sin
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen
import numpy as np
from PIL import Image, ImageDraw
from common import world

CACHE = Path('.work')


def snapshot(name, url):
    path = CACHE / (name+'.json')
    if not path.exists():
        with urlopen(Request(url, headers={'User-Agent':'CoastMap/1.0'}), timeout=65) as src:
            data = src.read()
            json.loads(data)
            path.write_bytes(data)
    return json.loads(path.read_text())


def buildings(sites):
    # Retain actual hill elevations. At this range adjacent narrow lots merge
    # into a single row, with the local street direction preserved.
    query = urlencode({'$select':'sf16_bldgid,shape,gnd_min_m,peak_1st_m,hgt_median_m',
                       '$where':'within_box(shape,37.808,-122.451,37.783,-122.389)'
                                ' AND hgt_median_m::number between 6 and 34',
                       '$limit':28000, '$order':'sf16_bldgid'})
    data = snapshot('bayhomes','https://data.sf.gov/resource/ynuv-fyni.json?'+query)
    assert 10000 < len(data) < 28000
    site = sites['skyline']
    rows = []
    for feature in data:
        for poly in feature['shape']['coordinates']:
            x,z = world(*np.array(poly[0]).T)
            p = np.column_stack((x, -z))
            edges = np.diff(p,axis=0)
            u = edges[np.argmax(np.linalg.norm(edges,axis=1))]
            u /= np.linalg.norm(u)
            axes = np.array([u, [-u[1], u[0]]])
            extent = p @ axes.T
            a,b = (extent.min(0),extent.max(0))
            x,y = ((a+b)/2) @ axes
            base = float(feature['gnd_min_m'])
            if base < .5 or x < 48500 or min(b-a)<3:
                continue
            if any((x-sites[k]['x'])**2+(y+sites[k]['z'])**2 < 48**2
                   for k in ['pyramid','salesforce','coit','palace']):
                continue
            height = float(feature['hgt_median_m'])
            rows.append((x-site['x'], y+site['z'], base, *(b-a), height, atan2(u[1],u[0])))
    np.save(CACHE/'housing.npy',np.array(rows))


def prepare(route,sites):
    buildings(sites)
    @lru_cache(maxsize=8)
    def dem(x,z):
        with Image.open(route/f'raw/dem/2_{x}_{z}_2048.tif') as image:
            return np.asarray(image)

    @lru_cache(maxsize=8)
    def terrain(i,j):
        return np.fromfile(route/f'n/{i}_{j}.h',dtype='<u2').reshape(513,513)*.025-60

    for name, bounds, size in [('coit',(-132,-132,134,134),4),
                               ('alcatraz',(-270,-211,251,208),2),
                               ('pigeon',(-106,-70,109,155),2),
                               ('sur',(-82,-242,340,130),2),
                               ('mcway',(-125,-125,125,125),2),
                               ('castle',(-236,-211,217,198),4)]:
        s = sites[name]
        x0,y0,x1,y1 = bounds
        u,v = np.meshgrid(np.arange(x0,x1,size),np.arange(y0,y1,size))
        c,b = cos(s['turn']),sin(s['turn'])
        x = (np.rint((s['x']+u*c+v*b)/2)*2).astype(int)
        z = (np.rint((s['z']+u*b-v*c)/2)*2).astype(int)
        h = np.zeros_like(x,dtype=float)
        near = name in ('pigeon','sur','mcway')
        span = 1024 if near else 4096
        for i in np.unique(x//span):
            for j in np.unique(z//span):
                mask = (x//span==i)&(z//span==j)
                if np.any(mask):
                    tile = terrain(i,j) if near else dem(i*span,j*span)
                    h[mask] = tile[z[mask]%span//2,x[mask]%span//2]
        if name=='alcatraz':
            survey = snapshot('island','https://api.openstreetmap.org/api/0.6/map.json'
                              '?bbox=-122.427,37.823,-122.419,37.830')['elements']
            nodes = {f['id']: f for f in survey if f['type']=='node'}
            mask = Image.new('1',(h.shape[1],h.shape[0]))
            mapped = {}
            for way in survey:
                t = way.get('tags',{})
                shore = t.get('natural')=='coastline'
                if way['type']!='way' or not (shore or 'building' in t):
                    continue
                ll = [(nodes[i]['lon'],nodes[i]['lat']) for i in way['nodes']]
                east,south = world(*np.array(ll).T)
                dx,dz = east-s['x'],south-s['z']
                a,d = dx*c+dz*b,dx*b-dz*c
                if shore:
                    ring = list(zip((a-x0)/size,(d-y0)/size))
                    ImageDraw.Draw(mask).polygon(ring,fill=1)
                else:
                    mapped[way['id']] = np.column_stack((a[:-1],d[:-1])).round(2).tolist()
            land = np.asarray(mask)
            assert land.sum()>15000
            h = np.where(land,np.maximum(1,h),-3)
            (CACHE/'prison.json').write_text(json.dumps(mapped))
        np.savez(CACHE/(name+'-terrain.npz'), heights=h, frame=[x0,y0,size])
