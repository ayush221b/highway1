"""Resumable download stage. No networking in image workers."""
from concurrent.futures import ThreadPoolExecutor
import os
import sys
from urllib.error import HTTPError
import numpy as np
from PIL import Image

from common import RAW, ROOT, ROAD, bounds, coverage, geographic, read, fetch, dump, overpass
import elevation
from osm import context

PC = 'https://planetarycomputer.microsoft.com/api'
USGS = 'https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/14'
# Padding in height samples for the 22 m depth cap, blur and no-data filter.
LEVELS = {'n':(1024,1300,2,144,.025),'f':(8192,18000,64,12,.03)}


def route_points(stage):
    r = np.fromfile(ROOT/'road.bin',ROAD)
    if stage=='bigsur':
        a,b = read(ROOT/'road.json')['bigSur']
        r = r[a//4:b//4+1]
    elif stage=='gate':
        r = r[:read(ROOT/'road.json')['lakeStreet']//4+1]
    elif stage!='all':
        raise ValueError(stage)
    return np.column_stack((r['x'],r['z']))


def plan(stage):
    xy = route_points(stage)
    cells = {level:coverage(xy,size,radius) for level,(size,radius,*_) in LEVELS.items()}
    if stage in ("all", "gate"):
        # Include the full airfield and the beach east of the usual corridor.
        cells["n"].update((47, j) for j in (-182, -181, -180))
    return {level:sorted(grid) for level,grid in cells.items()}


def corners(i,j,size):
    return np.array([[i*size,j*size],[(i+1)*size,(j+1)*size]])


def web_pixels(x,z):
    lon,lat = geographic(x,z)
    scale = 256*2**14
    return (lon+180)/360*scale,(1-np.arcsinh(np.tan(np.radians(lat)))/np.pi)/2*scale


def basemap_range(i,j,size):
    x,z = corners(i,j,size).T
    u,v = web_pixels(x[[0,1,0,1]],z[[0,0,1,1]])
    return (range(int((u.min()-3)//256),int((u.max()+3)//256)+1),
            range(int((v.min()-3)//256),int((v.max()+3)//256)+1))


def usgs_path(u,v):
    return RAW/'usgs'/f'{u}_{v}.png'


def catalog(i,j):
    size = 32768
    box = ','.join(f'{n:.7f}' for n in bounds(corners(i,j,size),100))
    url = PC+'/stac/v1/search'
    params = dict(collections='naip',bbox=box,limit=1000,datetime='2022-01-01T00:00:00Z/2024-12-31T23:59:59Z')
    result = []
    for page in range(100):
        path = RAW/'stac'/f'{i}_{j}_{page}.json'
        doc = read(fetch(path,url,params))
        result.extend(doc['features'])
        url = next((v['href'] for v in doc['links'] if v['rel']=='next'),None)
        if not url:
            return result
        params = None
    raise RuntimeError('STAC pagination did not terminate')


def crop_jobs(i,j,items):
    # Each NAIP quadrangle is aligned to UTM. Request only its part of a
    # 2 km patch. Overlap between quadrangles is used for feathering.
    xy = corners(i,j,2048)
    choices = {}
    for f in items:
        p = f['properties']
        year = int(p['datetime'][:4])
        if year not in (2024,2022) or p.get('naip:state')!='ca':
            continue
        a,b,c,d = p['proj:bbox']
        lo = np.maximum([a-500000,4000000-d],xy[0]-12)
        hi = np.minimum([c-500000,4000000-b],xy[1]+12)
        if np.any(hi-lo<4):
            continue
        key = f['id'].split('_10_')[0]
        if key not in choices or year>choices[key][0]:
            choices[key] = year,f['id'],lo,hi
    for _,item,lo,hi in sorted(choices.values(),reverse=True):
        box = bounds(np.array([lo,hi]),3)
        w,h = np.clip(np.ceil((hi-lo+8)*1.4),64,2048).astype(int)
        name = RAW/'naip'/f'{i}_{j}_{item}.png'
        yield name,item,box,int(w),int(h)


def get_crop(task):
    path,item,box,w,h = task
    coords = ','.join(f'{x:.8f}' for x in box)
    url = f'{PC}/data/v1/item/crop/{coords}/{w}x{h}.png'
    fetch(path,url,dict(collection='naip',item=item,assets='image',asset_bidx='image|1,2,3'),size=(w,h))


def get_usgs(task):
    u,v = task
    try:
        fetch(usgs_path(u,v),f'{USGS}/{v}/{u}',size=(256,256),attempts=3)
    except HTTPError as ex:
        if ex.code != 404:
            raise
        # No imagery is published over open sea. The water covers this.
        Image.new('RGB',(256,256),(44,60,72)).save(usgs_path(u,v))


def batch(title,fn,tasks):
    print(title,len(tasks),flush=True)
    with ThreadPoolExecutor(min(5, int(os.getenv("HEAVY_JOBS", "5")))) as pool:
        for n,_ in enumerate(pool.map(fn,tasks),1):
            if n%40==0 or n==len(tasks):
                print(title,n,'/',len(tasks),flush=True)


def dem_jobs(tiles,level):
    size,_,step,pad,_ = LEVELS[level]
    length = elevation.N*step
    origins = set()
    for i,j in tiles:
        lo,hi = corners(i,j,size)
        u,v = (lo-pad*step)//length
        w,h = (hi+pad*step)//length
        for x in range(u,w+1):
            for z in range(v,h+1):
                origins.add((x*length,z*length,step))
    return sorted(origins)


def naip_jobs(tiles):
    groups = sorted({(i//2,j//2) for i,j in tiles})
    catalogs = {(i,j):catalog(i,j) for i,j in sorted({(i//16,j//16) for i,j in groups})}
    tasks = []
    for i,j in groups:
        jobs = list(crop_jobs(i,j,catalogs[i//16,j//16]))
        dump(RAW/'naip'/f'{i}_{j}.json',[(p.name,b) for p,_,b,_,_ in jobs])
        tasks.extend(jobs)
    return tasks


def download(stage,parts):
    tiles = plan(stage)
    print({k:len(v) for k,v in tiles.items()},flush=True)
    if 'osm' in parts:
        overpass('coast','way[natural=coastline](35.28,-123.1,38.13,-120.75);')
        context(route_points(stage),buildings=True)
    if 'dem' in parts:
        if stage in ('gate', 'all'):
            import bay
            bay.download()
        for level in LEVELS:
            batch('dem '+level,lambda task:elevation.obtain(*task),dem_jobs(tiles[level],level))
    if 'naip' in parts:
        batch('naip',get_crop,naip_jobs(tiles['n']))
    if 'usgs' in parts:
        jobs = set()
        for i,j in tiles['f']:
            cols,rows = basemap_range(i,j,8192)
            jobs.update((u,v) for u in cols for v in rows)
        batch('usgs',get_usgs,sorted(jobs))


if __name__=='__main__':
    download(sys.argv[1],sys.argv[2:] or ['osm','dem','naip','usgs'])
