"""Packs the .b building lists into compact .hs files, keeping what can be seen from the road.
Per house: Float32 s, Uint16 height cm, Uint8 flags (1 pitched, 2 pitch known, 4 city, 8 plain), Uint8 r, g, b, Uint8 corners, then corners x (Uint16 x, Uint16 z), ((v / 32) - 512) m from the tile's corner."""
import json, struct, sys, numpy as np
from scipy.spatial import cKDTree
from common import ROAD, ROOT, put
r = np.concatenate([np.fromfile(ROOT/f, ROAD) for f in ('road.bin', 'north.bin')]); half = np.where(r['divided'] > 0, np.maximum(r['lanesSouth'], r['lanesNorth'])*r['laneWidth']/2, np.maximum(r['lanesSouth'], r['lanesNorth'])*r['laneWidth'])+r['shoulder']; tree = cKDTree(np.column_stack((r['x'], r['z'])))
city_end = next(t['end'] for t in json.loads((ROOT/'features.json').read_bytes())['towns'] if t['name'] == 'Daly City')
kept = plain = dropped = size = 0
for f in sorted((ROOT/'n').glob('*.b')):
    ix, iz = map(int, f.stem.split('_')); out = b''; rows = json.loads(f.read_bytes())
    for b in rows:
        p = np.array(b.get('polygon') or b.get('footprint'), float)[:, :2]
        if len(p) > 1 and np.hypot(*(p[0]-p[-1])) < .01: p = p[:-1]
        if len(p) < 3: continue
        mid = [(p+np.roll(p, 1, 0))/2, p]; d, i = tree.query(np.concatenate(mid)); gap = (d-half[i]).min(); tall = float(b['height'])
        if float(b['s']) > city_end and tall in (9., 12.): tall = 5.2 if tall == 9 else 7.2  # unmapped heights: outside the city, large footprints are shops and barns, not blocks of flats
        if gap < .8 or gap > (330 if tall < 14 else 700): dropped += 1; continue
        far = gap > 48
        if far and len(p) > 10: # a simple outline is enough at a distance
            lo, hi = p.min(0), p.max(0); p = np.array([[lo[0], lo[1]], [hi[0], lo[1]], [hi[0], hi[1]], [lo[0], hi[1]]]) if np.prod(hi-lo) < 1.5*abs(np.dot(p[:, 0], np.roll(p[:, 1], 1))-np.dot(p[:, 1], np.roll(p[:, 0], 1)))/2 else p
        p = p[:255]; q = np.round((p-[ix*1024, iz*1024]+512)*32)
        if q.min() < 0 or q.max() > 65535: dropped += 1; continue
        c = b.get('roofColor', '#87796e'); c = [int(c[k:k+2], 16) for k in (1, 3, 5)] if isinstance(c, str) else c; pitch = b.get('pitched'); flags = (1 if pitch else 0) | (2 if pitch is not None else 0) | (4 if b['s'] < city_end else 0) | (8 if far else 0)
        out += struct.pack('<fHBBBBB', float(b['s']), min(65535, round(tall*100)), flags, *c, len(p))+q.astype('<u2').tobytes(); kept += 1; plain += far
    path = f.with_suffix('.hs')
    if out: put(path, out); size += len(out)
    else: path.unlink(missing_ok=True)
print(f'kept {kept} ({plain} plain), left out {dropped}, {size/2**20:.1f} MB')
