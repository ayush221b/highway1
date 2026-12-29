"""Finds still water, sinks its bed and lists its surface. Run once after tiles.py, before stitch.py.

Surveyed water is perfectly level in the elevation data, so level patches that also look like
water in the photo are ponds, sloughs and rivers. Writes n/<tile>.w: records of six u16, the
rectangle in metres from the tile's corner (x0, x1, z0, z1), the height code of the surface, and its colour (565)."""
import json, shutil
from multiprocessing import Pool
import numpy as np
import scipy.ndimage as nd
from PIL import Image, ImageDraw
from common import ROOT, ROAD, put

STEP, BASE = .025, -60


def road_points():
    r = np.fromfile(ROOT/'road.bin', ROAD); n = np.fromfile(ROOT/'north.bin', ROAD); return np.concatenate([r, n])


def work(name):
    base = ROOT/'n'/name; dry = ROOT/'raw'/'dry'/name
    for e in '.h', '.c', '.p':  # a rerun starts from the ground as surveyed
        if dry.with_suffix(e).exists(): shutil.copyfile(dry.with_suffix(e), base.with_suffix(e))
    ix, iz = map(int, name.split('_')); code = np.fromfile(base.with_suffix('.h'), '<u2').reshape(513, 513).astype(np.int32)
    level = (nd.maximum_filter(code, 3) == nd.minimum_filter(code, 3)); cover = np.fromfile(base.with_suffix('.c'), np.uint8).reshape(256, 256, 4)
    k = np.pad(np.repeat(np.repeat(cover[..., 3], 2, 0), 2, 1), ((0, 1), (0, 1)), mode='edge'); level &= (k != 0) & (code*STEP+BASE > -2); lab, n = nd.label(level)
    if not n: return name, 0, 0
    rgb = np.pad(np.repeat(np.repeat(cover[..., :3], 2, 0), 2, 1), ((0, 1), (0, 1), (0, 0)), mode='edge').astype(float); lum = ((rgb/255)**2.2).mean(-1); pic = Image.new('L', (513, 513)); pen = ImageDraw.Draw(pic)
    near = ROADS[(abs(ROADS['x']-ix*1024-512) < 560) & (abs(ROADS['z']-iz*1024-512) < 560)]
    for p in near:
        x, z = (p['x']-ix*1024)/2, (p['z']-iz*1024)/2; r = ((max(p['lanesSouth'], 1)+p['lanesNorth'])*p['laneWidth']/2+p['shoulder']+5)/2; pen.ellipse((x-r, z-r, x+r, z+r), fill=1)
    road = np.asarray(pic) > 0; out = np.zeros((513, 513), bool); surface = np.zeros((513, 513), np.int32); recs = []; area = 0
    for i, box in enumerate(nd.find_objects(lab), 1):
        core = lab[box] == i; size = core.sum(); edge = box[0].start == 0 or box[1].start == 0 or box[0].stop == 513 or box[1].stop == 513
        if size < (60 if edge else 260): continue
        kinds = np.bincount(k[box][core], minlength=7)/size; bright = np.median(lum[box][core]); clamp = abs(code[box][core][0]*STEP+BASE-1.32) < .03
        if kinds[6] > .25 or bright > .16 or (clamp and kinds[1] > .5): continue
        full = np.zeros_like(out); full[box] = core; full = nd.binary_dilation(full, np.ones((3, 3))) & ~road; out |= full; h = code[box][core][0]; surface[full] = h; c = np.median(rgb[box][core], 0); area += full.sum()*4
        wide = nd.binary_dilation(full, np.ones((3, 3))); rows = {}
        for j in np.flatnonzero(wide.any(1)):
            d = np.diff(np.concatenate(([0], wide[j].astype(np.int8), [0]))); runs = list(zip(np.flatnonzero(d == 1), np.flatnonzero(d == -1)))
            for a, b in runs:
                key = (a, b)
                if key in rows and rows[key][1] == j: rows[key][1] = j+1
                else:
                    if key in rows: recs.append((a, b, *rows[key], h, c))
                    rows[key] = [j, j+1]
        recs += [(a, b, *v, h, c) for (a, b), v in rows.items()]
    if not recs: return name, 0, 0
    dry.parent.mkdir(parents=True, exist_ok=True)
    for e in '.h', '.c', '.p': shutil.copyfile(base.with_suffix(e), dry.with_suffix(e))
    d = nd.distance_transform_edt(out)*2; code = np.where(out, code-np.round((.12+np.minimum(d*.12, 1.4))/STEP), code); put(base.with_suffix('.h'), np.clip(code, 0, 65535).astype('<u2').tobytes())
    pack = lambda c: (int(c[0]) >> 3) << 11 | (int(c[1]) >> 2) << 5 | int(c[2]) >> 3
    put(base.with_suffix('.w'), np.array([(max(a*2-1, 0), min(b*2-1, 1024), max(y*2-1, 0), min(e*2-1, 1024), h, pack(c)) for a, b, y, e, h, c in recs], '<u2').tobytes())
    cover = cover.copy(); wet = out[:512, :512].reshape(256, 2, 256, 2).mean((1, 3)) > .5; cover[..., 3][wet] = 7; put(base.with_suffix('.c'), cover.tobytes())
    plants = np.fromfile(base.with_suffix('.p'), np.dtype([('x', '<u2'), ('z', '<u2'), ('rest', 'u1', 8)])); keep = ~out[np.minimum(plants['z']//128, 512), np.minimum(plants['x']//128, 512)]; put(base.with_suffix('.p'), plants[keep].tobytes())
    return name, len(recs), area


ROADS = road_points()
if __name__ == '__main__':
    index = json.loads((ROOT/'index.json').read_text()); names = list(index['near'])
    with Pool(5) as pool: done = pool.map(work, names, chunksize=8)
    for name, n, area in done: index['near'][name].update(ponds=n, plants=(ROOT/'n'/f'{name}.p').stat().st_size//12)
    put(ROOT/'index.json', json.dumps(index, separators=(',', ':')).encode()); wet = [d for d in done if d[1]]
    print('tiles', len(done), 'with still water', len(wet), 'rectangles', sum(d[1] for d in wet), 'hectares', round(sum(d[2] for d in wet)/1e4))
    print(sorted(wet, key=lambda d: -d[2])[:12])
