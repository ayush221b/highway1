"""Near and far ground tiles for the game. usage: tiles.py <bigsur|all> [near] [far] [index]   formats: docs/ROAD_DATA.md"""
import os
import io, json, math, sys, time, traceback
from concurrent.futures import ProcessPoolExecutor
from functools import lru_cache
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as nd
from scipy.spatial import cKDTree
import bay
import elevation
from common import PLANT, RAW, ROAD, ROOT, dump, geographic, geometry, put, read
from sources import basemap_range, plan, usgs_path, web_pixels

PAD = 144
lin = lambda c: (c.astype(np.float32)/255)**2.2


def jpeg(a, quality):
    b = io.BytesIO(); Image.fromarray(a).save(b, 'JPEG', quality=quality, subsampling=0 if quality > 90 else 2); return b.getvalue()


@lru_cache(1)
def roads():
    parts = [np.fromfile(ROOT/f, ROAD) for f in ('road.bin', 'north.bin') if (ROOT/f).exists()]
    r = np.concatenate(parts); half = np.where(r['divided'] > 0, np.maximum(r['lanesSouth'], r['lanesNorth'])*r['laneWidth']/2, np.maximum(r['lanesSouth'], r['lanesNorth'])*r['laneWidth'])+r['shoulder']
    return r, half, cKDTree(np.column_stack((r['x'], r['z'])))


@lru_cache(1)
def coast():
    """Mapped coastline as closely spaced points, each with the direction it runs. Water is on its right."""
    P, D = [], []
    for w in read(RAW/'coast.json')['elements']:
        g = geometry(w); d = np.diff(g, axis=0); l = np.hypot(*d.T)
        for a, v, n in zip(g[:-1], d, l):
            if n < .01: continue
            k = max(1, int(n/5)); t = (np.arange(k)+.5)/k; P.append(a+v*t[:, None]); D.append(np.repeat([v/n], k, 0))
    P = np.concatenate(P); return cKDTree(P), P, np.concatenate(D)


def seaward(x, z):
    """True on the ocean side of the mapped coastline. The same answer whichever tile asks."""
    tree, P, D = coast(); X, Z = np.meshgrid(x[::4], z[::4]); q = np.column_stack((X.ravel(), Z.ravel())); _, i = tree.query(q, k=2, workers=1); v = q[:, None]-P[i]; d = D[i]
    side = (d[..., 0]*v[..., 1]-d[..., 1]*v[..., 0])  # x east, z south: right of travel is positive
    m = (side.sum(1) > 0).reshape(X.shape).astype(np.float32); return nd.zoom(m, 4, order=1, grid_mode=True, mode='nearest')[:len(z), :len(x)] > .5


@lru_cache(1)
def side_roads():
    out = []
    for w in read(ROOT/'features.json').get('sideRoads', []):
        p = np.array(w['points'], float); out.append((p.min(0), p.max(0), p, {0: 3.5, 1: 7, 2: 9, 3: 12}.get(w.get('widthClass', 1), 7)))
    return out


def photo(ix, iz, px):
    """The aerial photo of one tile in UTM, feathered between flight quads, plus where it has data."""
    s = 1024/px; x = ix*1024+(np.arange(px)+.5)*s; z = iz*1024+(np.arange(px)+.5)*s; X, Z = np.meshgrid(x, z); lon, lat = geographic(X, Z)
    total = np.zeros((px, px, 3), np.float32); weight = np.zeros((px, px), np.float32)
    for name, (w, so, e, n) in read(RAW/'naip'/f'{ix//2}_{iz//2}.json'):
        with Image.open(RAW/'naip'/name) as im: a = np.asarray(im.convert('RGBA')).astype(np.float32)
        h, wd = a.shape[:2]; u = (lon-w)/(e-w)*wd-.5; v = (n-lat)/(n-so)*h-.5
        if u.max() < 0 or v.max() < 0 or u.min() > wd or v.min() > h: continue
        good = nd.binary_erosion((a[..., 3] > 250) & (a[..., :3].sum(-1) > 6), iterations=3, border_value=0); feather = np.minimum(nd.distance_transform_edt(good), 60).astype(np.float32)
        k = nd.map_coordinates(feather, [v, u], order=1, mode='constant'); w3 = k[..., None]
        total += np.dstack([nd.map_coordinates(a[..., c], [v, u], order=1, mode='nearest') for c in range(3)])*w3; weight += k
    ok = weight > .5; return np.where(ok[..., None], total/np.maximum(weight, 1e-3)[..., None], 0), ok


def heights(ix, iz):
    x = ix*1024+(np.arange(513+2*PAD)-PAD)*2; z = iz*1024+(np.arange(513+2*PAD)-PAD)*2; h = elevation.lattice(x, z, 2); bad = ~np.isfinite(h) | (abs(h) > 5000)
    if bad.any(): bad = nd.maximum_filter(bad, size=7)
    low = np.where(bad, 0, h); med = nd.median_filter(low[::2, ::2], 5); med = np.repeat(np.repeat(med, 2, 0), 2, 1)[:h.shape[0], :h.shape[1]]; spike = low > med+60
    return np.where(bad, np.nan, np.where(spike & (med < 8), med, low)).astype(np.float32)


def near(tile):
    ix, iz = tile; base = ROOT/'n'/f'{ix}_{iz}'; X0, Z0 = ix*1024, iz*1024
    r, half, tree = roads(); hub = tree.query([X0+512, Z0+512])[0]; close = hub < 512*1.42+60; px = 2048 if close else 1024
    rgb, ok = photo(ix, iz, px); full = heights(ix, iz); inner = slice(PAD, PAD+513)
    # --- sea: low ground that also looks like water, or has no height at all
    f = px//512; small = rgb.reshape(512, f, 512, f, 3).mean((1, 3)); L = lin(small); lum = L.mean(-1); mx, mn = small.max(-1), small.min(-1)
    void = ~np.isfinite(full); gx = X0+(np.arange(513+2*PAD)-PAD)*2.; gz = Z0+(np.arange(513+2*PAD)-PAD)*2.; ocean = seaward(gx, gz)[:len(gz), :len(gx)]
    if ocean.shape != full.shape: ocean = np.pad(ocean, ((0, full.shape[0]-ocean.shape[0]), (0, full.shape[1]-ocean.shape[1])), mode='edge')
    h = np.where(void, 0, full); inland = void & ~ocean
    if inland.any() and not void.all(): q = nd.distance_transform_edt(void, return_distances=False, return_indices=True); h = np.where(inland, full[q[0], q[1]], h)
    sea = ocean & (void | (h < 2.4)); near_road = np.flatnonzero((abs(r['x']-X0-512) < 860) & (abs(r['z']-Z0-512) < 860) & (r['kind'] != 1))
    if len(near_road) and sea.any():
        j, i = np.nonzero(sea); d2, k2 = cKDTree(np.column_stack((r['x'][near_road], r['z'][near_road]))).query(np.column_stack((gx[i], gz[j]))); safe = d2 < half[near_road][k2]+5; sea[j[safe], i[safe]] = False
    sea = nd.binary_opening(sea, iterations=1); has = bool(sea[inner, inner].any())
    if sea.any():
        d = nd.gaussian_filter(nd.distance_transform_edt(sea).astype(np.float32), 2)*2; u = nd.gaussian_filter(nd.distance_transform_edt(~sea).astype(np.float32), 2)*2; ground = np.where(sea, -np.minimum(.4+d*.09, 22), np.maximum(h, .12+np.minimum(u*.16, 1.2)))
    else: d = np.zeros_like(h); ground = h
    # The Golden Gate is a tidal channel, not a Pacific surf beach.
    tidal = has and bay.BED.exists() and Z0 < -183000 and 42000 <= X0 < 50000
    if tidal:
        ground, flow, measured = bay.channel(gx, gz, sea, d, ground)
    g = ground[inner, inner]; put(base.with_suffix('.h'), np.clip(np.round((g+60)/.025), 0, 65535).astype('<u2').tobytes()); seaT = sea[inner, inner][:512, :512]; dT = d[inner, inner][:512, :512]
    # --- surf: foam seen in the photo, turquoise shallows, closeness to shore
    if has:
        c = small/255; v = c.mean(-1); sat = (c.max(-1)-c.min(-1))/np.maximum(c.max(-1), 1e-3); foam = np.clip((v-.42)/.33, 0, 1)*np.clip((.62-sat)/.3, 0, 1); glare = nd.gaussian_filter((nd.uniform_filter(foam, 45) > .28).astype(np.float32)*(dT > 80), 9)
        foam *= np.clip(1-3*glare, 0, 1)*(dT < 420); teal = np.clip((c[..., 1]-c[..., 0]-.08)/.22, 0, 1)*np.clip((c[..., 1]/np.maximum(c[..., 2], .05)-.72)/.3, 0, 1)*(1-np.clip(3*glare, 0, 1)); s = np.dstack([foam*seaT, nd.gaussian_filter(teal, 2)*seaT, np.where(seaT, np.exp(-dT/28), 1)])
        if tidal:
            s[..., 0] = flow[inner, inner][:512, :512]
            s[..., 1] = measured[inner, inner][:512, :512]
        b = io.BytesIO(); Image.fromarray((np.clip(s, 0, 1)*255).astype(np.uint8)).save(b, 'PNG'); put(base.with_suffix('.s.png'), b.getvalue())
    else: base.with_suffix('.s.png').unlink(missing_ok=True)
    # --- paint the photographed road out of the ground: the game lays its own
    pic = Image.new('L', (512, 512)); pen = ImageDraw.Draw(pic); hit = np.flatnonzero((abs(r['x']-X0-512) < 620) & (abs(r['z']-Z0-512) < 620) & (r['kind'] != 2))
    for a in hit[:-1]:
        if abs(r['x'][a+1]-r['x'][a])+abs(r['z'][a+1]-r['z'][a]) > 9: continue
        pen.line([((r['x'][a]-X0)/2, (r['z'][a]-Z0)/2), ((r['x'][a+1]-X0)/2, (r['z'][a+1]-Z0)/2)], fill=1, width=int(np.ceil((half[a]*2+5)/2)))
    lane = np.asarray(pic) > 0
    if lane.any() and not lane.all():
        q = nd.distance_transform_edt(lane | seaT, return_distances=False, return_indices=True); near_c = nd.gaussian_filter(small[q[0], q[1]], (3, 3, 0)); mottled = near_c*(1+.09*nd.gaussian_filter(np.random.default_rng(ix*977+iz).normal(size=(512, 512, 1)), (1.2, 1.2, 0))*3)
        cover = np.repeat(np.repeat(mottled, f, 0), f, 1); w = np.clip(nd.gaussian_filter(np.repeat(np.repeat(lane.astype(np.float32), f, 0), f, 1), f*.8)*1.35, 0, 1)[..., None]; rgb = rgb*(1-w)+cover*w; small = rgb.reshape(512, f, 512, f, 3).mean((1, 3))
    # --- photo with the water filled from the nearest shore, so foam is only drawn by the sea
    keep = ~nd.binary_dilation(seaT, iterations=2) & (small.sum(-1) > 6)
    if keep.all(): out = rgb
    elif keep.any():
        q = nd.distance_transform_edt(~keep, return_distances=False, return_indices=True); fill = nd.gaussian_filter(small[q[0], q[1]], (2, 2, 0))*.75; up = np.repeat(np.repeat(fill, f, 0), f, 1); w = nd.gaussian_filter(np.repeat(np.repeat(keep.astype(np.float32), f, 0), f, 1), f)[..., None]; out = rgb*w+up*(1-w)
    else: out = np.full_like(rgb, (92, 84, 70))
    put(base.with_suffix('.jpg'), jpeg(np.clip(out, 0, 255).astype(np.uint8), 86))
    # --- what is on the ground, every 4 m
    c8 = np.asarray(Image.fromarray(np.clip(out, 0, 255).astype(np.uint8)).resize((256, 256), Image.BOX)).astype(np.float32); C = lin(c8); lum = C.mean(-1); green = C[..., 1]/np.maximum(C[..., 0], 1e-3); blueish = C[..., 2]/np.maximum(C[..., 1], 1e-3)
    H = g[1:512:2, 1:512:2]; gy, gx = np.gradient(g, 2.); slope = np.hypot(gx, gy)[1:512:2, 1:512:2]; rough = nd.generic_gradient_magnitude(lum, nd.sobel); k = np.full((256, 256), 3, np.uint8)
    k[(green < .97) & (lum > .10)] = 1; k[(green > 1.02) & (lum < .115)] = 4; k[(green > .98) & (lum < .046)] = 5; k[(slope > .85) & (green < 1.08)] = 2; k[(slope > 1.25) & (lum > .05)] = 2
    lots = Image.new('L', (256, 256)); draw = ImageDraw.Draw(lots)
    for lo, hi, p, wide in side_roads():
        if hi[0] < X0 or lo[0] > X0+1024 or hi[1] < Z0 or lo[1] > Z0+1024: continue
        draw.line([((a-X0)/4, (b-Z0)/4) for a, b in p], fill=1, width=max(1, round(wide/4)))
    grey = (abs(C[..., 0]/np.maximum(C[..., 1], 1e-3)-1) < .16) & (blueish > .74) & (lum > .06) & (slope < .22); lotsA = np.asarray(lots) > 0; k[grey & (nd.binary_dilation(lotsA, iterations=9))] = 6; k[lotsA & (slope < .4)] = 6; k[seaT.reshape(256, 2, 256, 2).mean((1, 3)) > .5] = 0
    put(base.with_suffix('.c'), np.dstack([np.clip(c8, 0, 255), k]).astype(np.uint8).tobytes())
    # --- trees and tall scrub
    rng = np.random.default_rng((ix+500)*4096+iz+2048); spots = []
    for cls, spacing, cap in ((5, 5.2, 6200), (4, 11., 2600)):
        area = k == cls
        if not area.any(): continue
        m = int(1024/spacing); jx, jz = (rng.random((2, m, m))+np.arange(m)[None, None, :]*[[[1]], [[0]]]+np.arange(m)[None, :, None]*[[[0]], [[1]]])*spacing; jx, jz = jx.ravel(), jz.ravel(); inside = (jx < 1023.9) & (jz < 1023.9); jx, jz = jx[inside], jz[inside]; hit = area[(jz/4).astype(int), (jx/4).astype(int)]; jx, jz = jx[hit], jz[hit]
        far, near_i = tree.query(np.column_stack((jx+X0, jz+Z0))); free = far > half[near_i]+(5 if cls == 5 else 2.5); jx, jz, far = jx[free], jz[free], far[free]; p = np.clip(1.25-far/1500, .25, 1); p *= min(1, cap/max(p.sum(), 1)); pick = rng.random(len(jx)) < p; spots.append((cls, jx[pick], jz[pick]))
    rec = []
    for cls, jx, jz in spots:
        n = len(jx)
        if not n: continue
        a = np.zeros(n, PLANT); i, j = (jx/4).astype(int), (jz/4).astype(int); hh = H[j, i]; dark = np.clip((.046-lum[j, i])/.03, 0, 1); a['x'], a['z'] = np.round(jx*64), np.round(jz*64); a['turn'] = rng.integers(0, 256, n)
        if cls == 4: a['kind'] = 1; tall = 1.3+rng.random(n)**2*2.2
        else:
            # Firs and redwoods in the cool canyons, pine and cypress near the shore, eucalyptus and oaks on the flats.
            local = nd.minimum_filter(H, 41)[j, i]; canyon = (nd.maximum_filter(H, 61)[j, i]-hh > 45) & (hh-local < 60); shore = hub < 9e9; u = rng.random(n); a['kind'] = np.where(canyon, np.where(u < .62, 5, 3), np.where(u < .42, 4, np.where(u < .62, 6, 3))); tall = np.where(a['kind'] == 5, 11+rng.random(n)**1.5*19, np.where(a['kind'] == 6, 10+rng.random(n)*13, np.where(a['kind'] == 4, 7+rng.random(n)*9, 4.5+rng.random(n)*6)))*(.75+.35*dark)
        a['height'] = np.round(tall*100); tint = np.clip(c8[j, i]*(.9+.2*rng.random((n, 1))), 0, 255); a['r'], a['g'], a['b'] = tint.T; rec.append(a)
    data = np.concatenate(rec) if rec else np.zeros(0, PLANT); put(base.with_suffix('.p'), data[:9000].tobytes())
    return f'{ix}_{iz}', dict(low=round(float(g.min()), 1), high=round(float(g.max()), 1), sea=has, tidal=tidal, px=px, plants=len(data)), (small[keep].mean(0).tolist()+small[keep].std(0).tolist()) if keep.sum() > 2000 else None


def basemap(ix, iz, px):
    s = 8192/px; x = ix*8192+(np.arange(px)+.5)*s; z = iz*8192+(np.arange(px)+.5)*s; X, Z = np.meshgrid(x, z); u, v = web_pixels(X, Z); cols, rows = basemap_range(ix, iz, 8192); A = np.zeros((len(rows)*256, len(cols)*256, 3), np.float32)
    for a, i in enumerate(cols):
        for b, j in enumerate(rows):
            with Image.open(usgs_path(i, j)) as im: A[b*256:(b+1)*256, a*256:(a+1)*256] = np.asarray(im.convert('RGB'))
    return np.dstack([nd.map_coordinates(A[..., c], [v-rows[0]*256-.5, u-cols[0]*256-.5], order=1, mode='nearest') for c in range(3)])


def far(tile):
    ix, iz, _ = tile; base = ROOT/'f'/f'{ix}_{iz}'; pad = 12; x = ix*8192+(np.arange(129+2*pad)-pad)*64; z = iz*8192+(np.arange(129+2*pad)-pad)*64; h = elevation.lattice(x, z, 64); bad = ~np.isfinite(h) | (abs(h) > 5000)
    if bad.any(): bad = nd.maximum_filter(bad, size=7)
    h = np.where(bad, 0, h); med = nd.median_filter(h, 3); sea = bad | (h < .8); lab, n = nd.label(sea); size = np.bincount(lab.ravel(), minlength=n+1); size[0] = 0; sea = size[lab] > 60; h = np.where((h > med+60) & (nd.minimum_filter(h, 5) < 2), med, h)
    d = nd.distance_transform_edt(sea)*64
    h = np.where(sea, -np.minimum(2+d*.05, 40), np.maximum(h, 1.0))
    if bay.BED.exists() and iz in (-25, -24, -23) and ix in (4, 5, 6, 7):
        # Keep small islands and their rocky shores, even where 3DEP is void.
        bed = bay.soundings(x, z)
        h = np.where((bed < -1) | bad, np.maximum(bed, -59.9), h)
    h = h[pad:-pad, pad:-pad]; put(base.with_suffix('.h'), np.clip(np.round((h+60)/.03), 0, 65535).astype('<u2').tobytes())
    a = basemap(ix, iz, 1024); t = tile[2]
    if t is not None:
        u = (np.arange(1024)+.5)/1024; wx = u[None, :, None]; wz = u[:, None, None]; m = t[0]*(1-wx)*(1-wz)+t[1]*wx*(1-wz)+t[2]*(1-wx)*wz+t[3]*wx*wz; a = (a-m[..., 0:3])*m[..., 3:6]+m[..., 6:9]
    put(base.with_suffix('.jpg'), jpeg(np.clip(a, 0, 255).astype(np.uint8), 86)); return f'{ix}_{iz}', dict(low=round(float(h.min()), 1), high=round(float(h.max()), 1), sea=bool(h.min() < 0))


def transfers(tiles, stats):
    """How to shift the distant photo's colours to match the near ones, eased across the map."""
    P, V = [], []
    for name, s in stats.items():
        if s is None: continue
        ix, iz = map(int, name.split('_')); fx, fz = ix//8, iz//8
        try: a = small_far(fx, fz)[(iz % 8)*32:(iz % 8+1)*32, (ix % 8)*32:(ix % 8+1)*32].reshape(-1, 3)
        except FileNotFoundError: continue
        land = a[(a[:, 2] < a[:, 0]*1.12)]
        if len(land) < 300: continue
        P.append((ix*1024+512, iz*1024+512)); V.append(np.r_[land.mean(0), np.clip(np.array(s[3:])/np.maximum(land.std(0), 4), .75, 1.35), s[:3]])
    if not P: return {t: None for t in tiles}
    P, V = np.array(P), np.array(V)
    def at(x, z): w = np.exp(-((P-[x, z])**2).sum(1)/(2*9000.**2))+1e-9; return (V*w[:, None]).sum(0)/w.sum()
    return {(i, j): [at(i*8192, j*8192), at((i+1)*8192, j*8192), at(i*8192, (j+1)*8192), at((i+1)*8192, (j+1)*8192)] for i, j in tiles}


@lru_cache(200)
def small_far(i, j): return basemap(i, j, 256)


def attempt(job):
    fn, t = job
    try: return fn(t)
    except Exception: return (f'{t[0]}_{t[1]}', None, traceback.format_exc(limit=3))


def run(fn, jobs, title, workers=4):
    done, failed, t0 = {}, {}, time.time()
    with ProcessPoolExecutor(min(workers, int(os.getenv("HEAVY_JOBS", workers)))) as pool:
        for n, r in enumerate(pool.map(attempt, [(fn, j) for j in jobs], chunksize=2), 1):
            if r[1] is None: failed[r[0]] = r[2]
            else: done[r[0]] = r[1:]
            if n % 25 == 0 or n == len(jobs): print(title, n, '/', len(jobs), 'failed', len(failed), f'{time.time()-t0:.0f}s', flush=True)
    for k, v in list(failed.items())[:3]: print(k, v)
    return done, failed


if __name__ == '__main__':
    stage = sys.argv[1]; parts = set(sys.argv[2:]) or {'near', 'far', 'index'}; tiles = plan(stage); state = ROOT/'raw'/'tiles_state.json'; known = read(state) if state.exists() else dict(near={}, stats={}, far={})
    if 'near' in parts:
        todo = [t for t in tiles['n'] if 'redo' in parts or f'{t[0]}_{t[1]}' not in known['near']]; todo.sort(key=lambda t: roads()[2].query([t[0]*1024+512, t[1]*1024+512])[1]); done, failed = run(near, todo, 'near')
        for k, (info, s) in done.items(): known['near'][k] = info; known['stats'][k] = s
        dump(state, known)
    if 'far' in parts:
        shift = transfers(tiles['f'], known['stats']); done, failed = run(far, [(*t, shift[t]) for t in tiles['f']], 'far')
        for k, (info,) in done.items(): known['far'][k] = info
        dump(state, known)
    credits = ['Road, bridges, places and buildings: © OpenStreetMap contributors, ODbL 1.0', 'Elevation: U.S. Geological Survey, 3D Elevation Program', 'Aerial photos: USDA National Agriculture Imagery Program; USGS National Map']
    dump(ROOT/'index.json', dict(near=known['near'], far=known['far'], credits=credits)); size = sum(p.stat().st_size for d in ('n', 'f') for p in (ROOT/d).glob('*')); print('near', len(known['near']), 'far', len(known['far']), f'{size/2**20:.0f} MB')
