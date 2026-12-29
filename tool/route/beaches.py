"""Gives every beach a face you can drive down and a shelf you can wade. Run once after ponds.py.

The survey meets the sea as a step of one to four metres, because the coastline is drawn at high
water and the sea floor is made up. Here the sand eases down to the water, the first metres of sea
are ankle deep, and rock is left alone. For each square of sea the red byte of n/<tile>.c, which
nothing else reads, becomes how close the shore is (255 at the water's edge, exp(-metres/28)), so
the car floats on the same waves the picture shows. usage: python3 beaches.py [route folder]"""
import heapq, io, json, os, struct, sys
from functools import lru_cache
from multiprocessing import Pool
from pathlib import Path
import numpy as np
import scipy.ndimage as nd
from PIL import Image, ImageDraw
from scipy.spatial import cKDTree

ROOT = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parents[2]/'route_data')
os.environ['ROUTE_ROOT'] = str(ROOT)
from stitch import join  # noqa: E402  (reads ROUTE_ROOT)
KEEP = ROOT/'raw'/'steep'  # the tiles as they were, so a rerun starts from them
STEP, BASE, PAD = .025, -60, 96
# Beaches with a sandy track down from the highway: name, where to look for the way in
# (metres from the start), and what the map says about it.
BEACHES = [('Pacifica State Beach', 28700, 29500, 'A crescent of surf and firm sand, a few steps from the highway.'),
           ('Surfers Beach', 42500, 43350, 'The highway runs right above the waves south of Pillar Point.'),
           ('San Gregorio State Beach', 64800, 66300, 'A creek reaches the sea between tall yellow bluffs.'),
           ('Pomponio State Beach', 68300, 69700, 'A long strip of sand lies under the bluffs by the creek mouth.'),
           ('Pescadero State Beach', 71000, 72300, 'Dunes and marsh meet a mile of open sand.'),
           ('Waddell Beach', 96300, 97500, 'Kites fill the sky where Waddell Creek comes out of the redwoods.'),
           ('Scott Creek Beach', 103300, 104080, 'The road drops to the sand north of Davenport.'),
           ('Monterey State Beach', 188600, 191800, 'The sand of Monterey Bay runs on for miles, with the town at its end.'),
           ('Monastery Beach', 202300, 203000, 'Coarse pale sand curves below the Carmelite monastery.'),
           ('San Simeon Beach', 341800, 343080, 'A sheltered cove below the castle, with an old pier.')]
WIDE, EASE, CLIMB = 4.2, 7.0, .13  # half width of a track, the bank beside it, and its steepest slope
PLANT = np.dtype([('x', '<u2'), ('z', '<u2'), ('rest', 'u1', 8)])
# Metres of height for metres from the water: a firm, shallow face that steepens into the berm.
FACE_AT, FACE = (0, 6, 20, 40, 60, 76), (0, .33, 1.25, 3.0, 6.6, 40)
INLAND = 60, 90  # the face lets go of the ground between these: no hill behind a beach is touched
CLIFF = 3.5, 7  # sand is lowered by the first at most: ground this much above the face is a cliff, and stays
HIGH = 12, 20  # metres above the sea: no beach reaches this high
ROAD = 12, 26  # metres from the middle of the highway: its ground stays as fitted to it
# Depth for metres out: wading for 25 m, too deep by 32, then the old floor.
SHELF_AT, SHELF = (0, 10, 27, 41, 68), (0, .25, .69, 1.9, 6.52)


def read(name):
    p = KEEP/name if (KEEP/(name+'.h')).exists() else ROOT/'n'/name
    h = np.fromfile(str(p)+'.h', '<u2').reshape(513, 513)*STEP+BASE
    c = np.fromfile(str(p)+'.c', np.uint8).reshape(256, 256, 4)
    return h.astype(np.float32), c


def around(ix, iz, names):
    """The tile with PAD samples of its neighbours, and each sample's ground class."""
    n = 513+2*PAD; H = np.full((n, n), np.nan, np.float32); K = np.full((n, n), 3, np.uint8)
    for b in (-1, 0, 1):
        for a in (-1, 0, 1):
            name = f'{ix+a}_{iz+b}'
            if name not in names: continue
            h, c = read(name); k = np.pad(np.repeat(np.repeat(c[..., 3], 2, 0), 2, 1), ((0, 1), (0, 1)), mode='edge')
            x, z = PAD+a*512, PAD+b*512; u0, v0 = max(0, x), max(0, z); u1, v1 = min(n, x+513), min(n, z+513)
            H[v0:v1, u0:u1] = h[v0-z:v1-z, u0-x:u1-x]; K[v0:v1, u0:u1] = k[v0-z:v1-z, u0-x:u1-x]
    if np.isnan(H).any():
        q = nd.distance_transform_edt(np.isnan(H), return_distances=False, return_indices=True); H, K = H[q[0], q[1]], K[q[0], q[1]]
    return H, K


@lru_cache(1)
def highway():
    from common import ROAD as record
    r = np.concatenate([np.fromfile(ROOT/f, record) for f in ('road.bin', 'north.bin')]); r = r[(r['kind'] == 0) | (r['kind'] == 3)]
    return np.column_stack((r['x'], r['z']))


def beside(x0, z0, n):
    """0 next to the highway to 1 away from it, for each sample of a square."""
    p = highway(); p = p[(p[:, 0] > x0-40) & (p[:, 0] < x0+n*2+40) & (p[:, 1] > z0-40) & (p[:, 1] < z0+n*2+40)]
    if not len(p): return 1.
    x, z = np.meshgrid(x0+np.arange(n)*2., z0+np.arange(n)*2.); d, _ = cKDTree(p).query(np.column_stack((x.ravel(), z.ravel())), distance_upper_bound=ROAD[1]+1)
    return np.clip((d.reshape(x.shape)-ROAD[0])/(ROAD[1]-ROAD[0]), 0, 1)


def surf(name, sea, line, sandy):
    s = np.asarray(Image.open(KEEP/(name+'.s.png')).convert('RGB')).copy(); dry = ~sea
    s[..., 0][dry] = np.round(np.clip(line[dry]/16, 0, 1)*255); s[..., 1][dry] = np.round(sandy[dry]*255)
    b = io.BytesIO(); Image.fromarray(s).save(b, 'PNG'); return b.getvalue()


def work(job):
    name, names, tidal = job; ix, iz = map(int, name.split('_')); H, K = around(ix, iz, names)
    # Harbours and sloughs keep their banks. Fade towards them, or the squares would not meet.
    calm = np.zeros(H.shape, bool)
    for b in (-1, 0, 1):
        for a in (-1, 0, 1):
            if f'{ix+a}_{iz+b}' in tidal: x, z = PAD+a*512, PAD+b*512; calm[max(0, z):max(0, z+513), max(0, x):max(0, x+513)] = True
    calm = np.clip(nd.distance_transform_edt(~calm)/15, 0, 1) if calm.any() else 1.; tidal = name in tidal
    sea = (H < 0) & nd.binary_dilation(K == 0, iterations=2) & (K != 7)
    if not sea.any(): return name, 0, 0
    out = nd.gaussian_filter(nd.distance_transform_edt(sea).astype(np.float32), 1.5)*2
    inn = nd.gaussian_filter(nd.distance_transform_edt(~sea).astype(np.float32), 1.5)*2
    # The coastline is drawn in 2 m steps: a smooth measure crosses from sand to sea without them.
    line = nd.gaussian_filter(np.where(sea, .5-nd.distance_transform_edt(sea), nd.distance_transform_edt(~sea)-.5).astype(np.float32), 2.6)*2
    # Sand is bare, low and not the foot of a cliff. Smoothed, so a beach fades into rocks.
    gz, gx = np.gradient(np.where(sea, 0, H), 2.); steep = np.hypot(gx, gz)
    bare = ((K == 1) | (K == 3) | (K == 6)) & (H < 6.5) & ~sea
    rock = nd.binary_dilation((K == 2) | (H > 9) & (inn < 26) | (steep > .9) & (inn > 9), iterations=3)
    shore = ~sea & (inn < 26); good = nd.gaussian_filter((shore & bare & ~rock).astype(np.float32), 6); all_ = nd.gaussian_filter(shore.astype(np.float32), 6)
    sandy = np.clip((np.where(all_ > 1e-3, good/np.maximum(all_, 1e-3), 0)-.45)/.3, 0, 1)
    q = nd.distance_transform_edt(all_ <= .02, return_distances=False, return_indices=True); sandy = nd.gaussian_filter(sandy[q[0], q[1]], 3)
    sandy *= calm
    face = np.interp(line, FACE_AT, FACE); shelf = -np.interp(-line, SHELF_AT, SHELF); edge = abs(line) < 4
    new = np.where(line < 0, np.where(sea & (line > -68), np.maximum(H, shelf), np.where(edge, shelf, H)), np.where(edge, face, np.minimum(H, face)))
    G = H+(new-H)*sandy*np.clip((INLAND[1]-line)/(INLAND[1]-INLAND[0]), 0, 1)*np.clip((CLIFF[1]-(H-new))/(CLIFF[1]-CLIFF[0]), 0, 1)*np.clip((HIGH[1]-H)/(HIGH[1]-HIGH[0]), 0, 1)
    # A cut leaves a lip where it meets the berm: round it off.
    lip = nd.gaussian_filter(((~sea) & (H-G > .15)).astype(np.float32), 3); G = np.where(sea | (H > 9), G, G+(nd.gaussian_filter(G, 1.6)-G)*np.clip(lip*2, 0, 1)*sandy)
    G = np.where((sandy < .9) & ~edge, np.where(sea, np.minimum(G, -.03), np.maximum(G, .05)), G)
    G = H+(G-H)*np.where(sea, 1, beside(ix*1024-PAD*2, iz*1024-PAD*2, len(H)))
    i = slice(PAD, PAD+513); g = G[i, i]; was = H[i, i]; base = ROOT/'n'/name
    if not (KEEP/(name+'.h')).exists():
        for e in '.h', '.c', '.p': (KEEP/(name+e)).write_bytes((ROOT/'n'/(name+e)).read_bytes())
    put(base.with_suffix('.h'), np.clip(np.round((g-BASE)/STEP), 0, 65535).astype('<u2').tobytes())
    c = np.fromfile(KEEP/(name+'.c'), np.uint8).reshape(256, 256, 4).copy(); o4 = out[i, i][:512, :512].reshape(256, 2, 256, 2).mean((1, 3)); wet = c[..., 3] == 0
    c[..., 0] = np.where(wet, np.round(255*np.exp(-o4/28)), c[..., 0])
    # Grey sand in the photo was taken for paving, and wet sand for grass.
    half4 = lambda v: v[i, i][:512, :512].reshape(256, 2, 256, 2).mean((1, 3)); tone = (c[..., :3]/255.)**2.2; dull = (tone[..., 1] < tone[..., 0]*1.03) | (half4(inn) < 26); c[..., 3][((c[..., 3] == 6) | (c[..., 3] == 3) & dull) & (half4(sandy) > .3) & (half4(inn) < 42)] = 1; put(base.with_suffix('.c'), c.tobytes())
    # How far up the sand a square of land is, in the surf map's red: the shader draws the lip of each wave with it.
    if (KEEP/(name+'.s.png')).exists() and not tidal: put(ROOT/'n'/(name+'.s.png'), surf(name, sea[i, i][:512, :512], line[i, i][:512, :512], sandy[i, i][:512, :512]))
    p = np.fromfile(KEEP/(name+'.p'), PLANT); a, b = np.minimum(p['x']//128, 512), np.minimum(p['z']//128, 512)
    near_, sand_ = inn[i, i][b, a], sandy[i, i][b, a]; tree = p['rest'][:, 2] >= 3
    keep = ~((near_ < 24) & (sand_ > .3) | tree & (near_ < 90) & (sand_ > .3) & (g[b, a] < 5.5)); put(base.with_suffix('.p'), p[keep].tobytes())
    return name, float((abs(g-was) > .1).sum()*4e-4), int((~keep).sum())


def road_columns():
    j = json.loads((ROOT/'road.json').read_text()); raw = np.fromfile(ROOT/'road.bin', np.uint8).reshape(-1, j['stride']); out = {}
    for f in j['fields']:
        t = np.dtype({'float64': '<f8', 'float32': '<f4', 'uint8': 'u1'}[f['type']]); out[f['name']] = raw[:, f['offset']:f['offset']+t.itemsize].copy().view(t)[:, 0].astype(float)
    return out


def houses(name):
    b = (ROOT/'n'/(name+'.bl')).read_bytes() if (ROOT/'n'/(name+'.bl')).exists() else b''; ix, iz = map(int, name.split('_'))
    if b[:4] != b'BL01': return
    o = 6
    for _ in range(struct.unpack_from('<H', b, 4)[0]):
        k = b[o+18]; yield np.frombuffer(b, '<i2', k*2, o+19).reshape(-1, 2)/16+[ix*1024, iz*1024]; o += 19+4*k


class Window:
    """Heights every 2 m over several tiles, which can be written back."""
    def __init__(self, x, z, r, names):
        self.x0, self.z0 = int((x-r)//4*4), int((z-r)//4*4); n = self.n = int(2*r//4*2)+1; self.H = np.full((n, n), np.nan, np.float32); self.K = np.full((n, n), 2, np.uint8); pic = Image.new('L', (n, n)); pen = ImageDraw.Draw(pic); self.tiles = []
        for ix in range(self.x0//1024, (self.x0+2*n)//1024+1):
            for iz in range(self.z0//1024, (self.z0+2*n)//1024+1):
                name = f'{ix}_{iz}'
                if name not in names: continue
                h = np.fromfile(ROOT/'n'/(name+'.h'), '<u2').reshape(513, 513)*STEP+BASE; c = np.fromfile(ROOT/'n'/(name+'.c'), np.uint8).reshape(256, 256, 4)[..., 3]; k = np.pad(np.repeat(np.repeat(c, 2, 0), 2, 1), ((0, 1), (0, 1)), mode='edge')
                s, t = self.cut(ix, iz)
                if s is None: continue
                self.tiles.append((name, ix, iz)); self.H[s] = h[t]; self.K[s] = k[t]
                for q in houses(name): pen.polygon([((a-self.x0)/2, (b-self.z0)/2) for a, b in q], fill=1, outline=1)
        self.house = np.asarray(pic) > 0; self.land = np.nan_to_num(self.H, nan=60.)

    def cut(self, ix, iz):
        a, b = (ix*1024-self.x0)//2, (iz*1024-self.z0)//2; u0, v0, u1, v1 = max(0, a), max(0, b), min(self.n, a+513), min(self.n, b+513)
        if u1 <= u0 or v1 <= v0: return None, None
        return (slice(v0, v1), slice(u0, u1)), (slice(v0-b, v1-b), slice(u0-a, u1-a))


def way_down(w, r, a, b, rails):
    """The cheapest way from the highway's right shoulder to firm sand: its points, and the beach it reaches."""
    n = w.n//2; pick = lambda v: v[:2*n:2, :2*n:2]; H, K = pick(w.land), pick(w.K); house = nd.maximum_filter(w.house, 3)[:2*n:2, :2*n:2]
    gz, gx = np.gradient(H, 4.); slope = np.hypot(gx, gz); water = (K == 0) & (H < 0)
    ball = np.hypot(*np.mgrid[-6:7, -6:7]) < 6.5; inn = nd.distance_transform_edt(~nd.binary_opening(water, ball))*4  # the sea itself, not the creeks
    lab, k = nd.label((inn > 2) & (inn < 40) & (slope < .2) & (H < 4) & (H > .03) & ~house & ~nd.binary_dilation(road_near(w, r, n), iterations=7), np.ones((3, 3))); long = {q: np.hypot(*(np.ptp(np.nonzero(lab == q), axis=1)*4)) for q in range(1, k+1) if (lab == q).sum() > 150}
    goal = (inn > 8) & (inn < 22) & (H < 2) & (H > .1) & (slope < .14) & ~house & np.isin(lab, [q for q, v in long.items() if v > 250])
    block = nd.binary_dilation(house, iterations=2) | water | (K == 7) | (H < .03); cost = 1+(slope/.12)**2*1.2+6*nd.binary_dilation(house, iterations=4); road = np.zeros((n, n), bool)
    u, v = ((r['x']-w.x0)/4).astype(int), ((r['z']-w.z0)/4).astype(int); m = (u >= 0) & (u < n) & (v >= 0) & (v < n); road[v[m], u[m]] = 1; cost[block | nd.binary_dilation(road, iterations=3)] = np.inf
    best = np.full((n, n), np.inf); prev = np.full((n, n), -1, np.int64); heap = []
    for i in range(a//4, b//4, 2):
        if r['kind'][i] not in (0, 3) or any(p-14 <= i*4 <= q+14 for p, q in rails): continue
        half = half_road(r, i); px, pz = edge(r, i, half+14); u, v = int((px-w.x0)/4), int((pz-w.z0)/4)
        if not (0 <= u < n and 0 <= v < n) or not np.isfinite(cost[v, u]): continue
        c = abs(H[v, u]-r['y'][i])*9
        if c < best[v, u]: best[v, u] = c; prev[v, u] = -2-i; heapq.heappush(heap, (c, v, u))
    end = None
    while heap:
        d, v, u = heapq.heappop(heap)
        if d > best[v, u]: continue
        if goal[v, u]: end = v, u; break
        for dv, du in ((0, 1), (1, 0), (0, -1), (-1, 0), (1, 1), (1, -1), (-1, 1), (-1, -1)):
            y, x = v+dv, u+du
            if not (0 <= y < n and 0 <= x < n): continue
            e = d+cost[y, x]*4*np.hypot(dv, du)+abs(H[y, x]-H[v, u])*6
            if e < best[y, x]: best[y, x] = e; prev[y, x] = v*n+u; heapq.heappush(heap, (e, y, x))
    if end is None: return None
    beach = lab[end]; path = []; v, u = end
    while True:
        path.append((w.x0+u*4+2, w.z0+v*4+2)); q = prev[v, u]
        if q <= -2: i = -2-q; break
        v, u = divmod(q, n)
    path = np.array(path[::-1], float); drop = r['y'][i]-H[end]; need = 1.2*drop/CLIMB+10
    if np.hypot(*np.diff(path, axis=0).T).sum() < need:  # too steep straight down: slant along the shore
        gv, gu = np.nonzero(goal & (lab == beach)); gx, gz = w.x0+gu*4+2, w.z0+gv*4+2; ahead = (gx-path[0, 0])*np.sin(r['heading'][i])-(gz-path[0, 1])*np.cos(r['heading'][i]); far = np.hypot(gx-path[0, 0], gz-path[0, 1]); far[(ahead < 0) | (far < need)] = 1e9; k = far.argmin(); path = np.linspace(path[0], (gx[k], gz[k]), int(far[k]/4)+2)
    # The line a car follows along the sand, end to end: the middle of the firm strip, for as long as it runs on.
    bv, bu = np.nonzero((lab == beach) & (inn > 7) & (inn < 17)); pts = np.column_stack((w.x0+bu*4+2, w.z0+bv*4+2)).astype(float); mid = pts.mean(0); axis = np.linalg.svd(pts-mid, full_matrices=False)[2][0]; axis = axis*np.sign(axis[1]); t = (pts-mid)@axis; here = path[-1]
    firm = nd.uniform_filter((lab == beach).astype(np.float32), 7); wide = firm[bv, bu] > .42; pts = pts[wide]  # stop where the sand pinches out under a cliff
    def follow(way):
        at, out, heading = here, [], axis*way
        while len(out) < 400:
            ahead = pts-at; go = ahead@heading; near = (go > 8) & (go < 24) & (np.hypot(*ahead.T) < 30)
            if not near.any(): return out
            q = pts[near].mean(0); q = pts[near][np.hypot(*(pts[near]-q).T).argmin()] if np.hypot(*(pts-q).T).min() > 6 else q
            step = (q-at)/np.hypot(*(q-at)); heading = heading*.6+step*.4; heading /= np.hypot(*heading); at = q; out.append(q)
        return out
    fine = np.hypot(*np.gradient(w.land, 2.)) < .3
    def room(q):  # metres of level, dry ground across, the narrowest way
        out = []
        for a in np.arange(0, np.pi, np.pi/12):
            n_ = 0
            for way in (1, -1):
                for d in range(1, 30):
                    j, i_ = int((q[1]+np.sin(a)*d*way-w.z0)/2), int((q[0]+np.cos(a)*d*way-w.x0)/2)
                    if not (0 <= j < w.n and 0 <= i_ < w.n) or w.land[j, i_] < .15 or not fine[j, i_]: break
                    n_ += 1
            out.append(n_)
        return min(out)
    def trim(run):  # end where there is room to turn round
        while run and room(run[-1]) < 24: run.pop()
        return run
    line = trim(follow(-1))[::-1]+[here]+trim(follow(1))
    return i, path, np.array(line)


def road_near(w, r, n):
    u, v = ((r['x']-w.x0)/4).astype(int), ((r['z']-w.z0)/4).astype(int); m = (u >= 0) & (u < n) & (v >= 0) & (v < n); out = np.zeros((n, n), bool); out[v[m], u[m]] = 1; return out


def half_road(r, i): return (r['lanesSouth'][i]*r['laneWidth'][i]/(2 if r['divided'][i] else 1))+r['shoulder'][i]


def edge(r, i, off): return r['x'][i]+np.cos(r['heading'][i])*off, r['z'][i]+np.sin(r['heading'][i])*off


def smooth(p):
    for _ in range(4): p = np.vstack((p[:1], (p[:-1]*.75+p[1:]*.25), (p[:-1]*.25+p[1:]*.75), p[-1:]))[np.argsort(np.concatenate(([-1], np.arange(len(p)-1)*2, np.arange(len(p)-1)*2+1, [1e9])))]
    d = np.concatenate(([0], np.cumsum(np.hypot(*np.diff(p, axis=0).T)))); t = np.arange(0, d[-1], 2.); return np.column_stack((np.interp(t, d, p[:, 0]), np.interp(t, d, p[:, 1])))


def carve(w, r, i, path):
    """Cuts and fills a track no steeper than CLIMB, with soft banks. Returns its middle line."""
    half = half_road(r, i); mouth = max(0, i-3); path = smooth(np.vstack((edge(r, mouth, half-1), edge(r, mouth, half+5), path[1:] if len(path) > 2 else path)))
    d = np.arange(len(path))*2.; u, v = (path[:, 0]-w.x0)/2, (path[:, 1]-w.z0)/2; h = nd.map_coordinates(w.land, [v, u], order=1); top = r['y'][mouth]-.08; gap = abs(d[:, None]-d[None])*CLIMB; h = ((h[None]+gap).min(1)+(h[None]-gap).max(1))/2; h = np.clip(h, top-d*CLIMB, top+d*CLIMB)
    x, z = np.meshgrid(w.x0+np.arange(w.n)*2., w.z0+np.arange(w.n)*2.); tree = cKDTree(path); far, k = tree.query(np.column_stack((x.ravel(), z.ravel())), distance_upper_bound=WIDE*2+EASE); far = far.reshape(x.shape); hit = np.isfinite(far); k = np.where(hit.ravel(), k, 0).reshape(x.shape)
    wide = WIDE*(1+.8*np.exp(-d[k]/9)); t = np.clip((far-wide)/EASE, 0, 1); keep = np.where(hit, t*t*(3-2*t), 1); fade = np.clip((len(path)*2-d[k])/12, 0, 1); keep = 1-(1-keep)*fade
    dry = ~((w.K == 0) & (w.land < 0)); w.H = np.where(dry & hit, h[k]*(1-keep)+w.land*keep, w.H); w.on = hit & (far < wide+.8) & dry; return path


def tracks(names):
    r = road_columns(); rails = [(g['start'], g['end']) for g in json.loads((ROOT/'features.json').read_text())['guardRails']]; out = []
    for name, a, b, about in BEACHES:
        m = (a+b)//8; w = Window(r['x'][m], r['z'][m], (b-a)/2+900, names); found = way_down(w, r, a, b, rails)
        if found is None: print('no way down to', name); continue
        i, path, line = found; before = w.land.copy(); path = carve(w, r, i, path)
        for tile, ix, iz in w.tiles:
            s, t = w.cut(ix, iz)
            if not (w.on[s].any() or (abs(w.H[s]-before[s]) > .01).any()): continue
            for e in '.h', '.c', '.p':
                if not (KEEP/(tile+e)).exists(): (KEEP/(tile+e)).write_bytes((ROOT/'n'/(tile+e)).read_bytes())
            f = ROOT/'n'/tile; h = np.fromfile(str(f)+'.h', '<u2').reshape(513, 513).copy(); h[t] = np.clip(np.round((np.nan_to_num(w.H[s], nan=60)-BASE)/STEP), 0, 65535); put(Path(str(f)+'.h'), h.tobytes())
            on = np.zeros((513, 513), bool); on[t] = w.on[s]; c = np.fromfile(str(f)+'.c', np.uint8).reshape(256, 256, 4).copy(); q = on[:512, :512].reshape(256, 2, 256, 2).mean((1, 3)) > .4; c[..., 3][q & (c[..., 3] != 0)] = 1; put(Path(str(f)+'.c'), c.tobytes())
            p = np.fromfile(str(f)+'.p', PLANT); wide = nd.binary_dilation(on, iterations=2); put(Path(str(f)+'.p'), p[~wide[np.minimum(p['z']//128, 512), np.minimum(p['x']//128, 512)]].tobytes())
        u, v = (path[:, 0]-w.x0)/2, (path[:, 1]-w.z0)/2; h = nd.map_coordinates(np.nan_to_num(w.H, nan=60), [v, u], order=1); reach = np.hypot(*np.diff(line, axis=0).T).sum()
        out.append(dict(name=name, s=int(i*4), about=about, track=np.round(path[::2], 1).tolist(), line=np.round(line, 1).tolist())); print(f'{name:26s} s {i*4:6d}  road {r["y"][i]:4.1f} m up, track {len(path)*2:4d} m, steepest {abs(np.diff(h)).max()/2:.2f}, sand {reach:.0f} m')
    # On the map and in the list of places: a start a little before the turn.
    kept = KEEP/'features.json'
    if not kept.exists(): kept.write_bytes((ROOT/'features.json').read_bytes())
    f = json.loads(kept.read_bytes()); names_ = {b['name'] for b in out}; f['places'] = [p for p in f['places'] if p['name'] not in names_]
    for b in out:
        x, z = b['line'][len(b['line'])//2]; f['places'].append(dict(name=b['name'], s=max(b['s']-150, 0), description=b['about'], x=x, z=z)); f['sideRoads'].append(dict(name=b['name'], widthClass=0, points=b['track'][::6]+b['track'][-1:], layer=0, osm=0))
    f['places'].sort(key=lambda p: p['s']); put(ROOT/'features.json', json.dumps(f, separators=(',', ':'), ensure_ascii=False).encode())
    put(ROOT/'beaches.json', json.dumps(out, separators=(',', ':'), ensure_ascii=False).encode())


def unharmed(names, slack, tracks=False):
    """Stops the build if a hill moved or two squares of ground no longer meet. The first version cut every
    hill behind a sandy beach down to 40 m, and nobody noticed: the road was still in place."""
    h = {k: np.fromfile(ROOT/'n'/(k+'.h'), '<u2').reshape(513, 513).astype(int) for k in names}; wrong = []
    for k, g in h.items():
        ix, iz = map(int, k.split('_'))
        for other, a, b in ((f'{ix+1}_{iz}', g[:, -1], np.s_[:, 0]), (f'{ix}_{iz+1}', g[-1], np.s_[0])):
            if other in h and (gap := abs(a-h[other][b]).max()*STEP) > slack+1e-6: wrong.append(f'{k} and {other} are {gap:.1f} m apart')
        if (KEEP/(k+'.h')).exists():
            was = np.fromfile(KEEP/(k+'.h'), '<u2').reshape(513, 513)*STEP+BASE; high = was > (45 if tracks else 20.5)
            if high.any() and (moved := abs(g*STEP+BASE-was)[high].max()) > .06: wrong.append(f'{k}: high ground moved {moved:.1f} m')
    if wrong: raise SystemExit('\n'.join(wrong[:20])+f'\n{len(wrong)} places')


def put(p, b): p.unlink(missing_ok=True); p.write_bytes(b)


if __name__ == '__main__':
    KEEP.mkdir(parents=True, exist_ok=True); index = json.loads((ROOT/'index.json').read_text()); near = index['near']; names = set(near)
    tidal = {k for k, v in near.items() if v.get('tidal')}; coast = {k for k, v in near.items() if v['sea']}
    # Dry squares beside the coast too: a beach does not end at the edge of a square.
    around_ = {f'{x+a}_{z+b}' for x, z in (map(int, k.split('_')) for k in coast) for a in (-1, 0, 1) for b in (-1, 0, 1)} & names
    jobs = [(k, names, tidal) for k in sorted(coast | around_)]
    for k, _, _ in jobs:  # neighbours are read while tiles are written: keep every original first
        for e in '.h', '.c', '.p', '.s.png':
            if not (KEEP/(k+e)).exists() and (ROOT/'n'/(k+e)).exists(): (KEEP/(k+e)).write_bytes((ROOT/'n'/(k+e)).read_bytes())
    for f in KEEP.iterdir():
        if f.suffix != '.json': put(ROOT/'n'/f.name, f.read_bytes())
    with Pool(int(os.getenv('HEAVY_JOBS', '2'))) as pool: done = pool.map(work, jobs, chunksize=4)
    unharmed(names, .3); join('n', 513, STEP, near)
    tracks(names)
    unharmed(names, 0, tracks=True)
    for k in {f.stem for f in KEEP.glob('*.h')}:
        h = np.fromfile(ROOT/'n'/(k+'.h'), '<u2')*STEP+BASE; near[k].update(low=round(float(h.min()), 1), high=round(float(h.max()), 1), plants=(ROOT/'n'/(k+'.p')).stat().st_size//12)
    p = ROOT/'index.json'; text = json.dumps(index, separators=(',', ':')); p.unlink(); p.write_text(text)
    print(f'{len(jobs)} sea tiles, {sum(d[1] for d in done):.0f} hectares reshaped, {sum(d[2] for d in done)} plants taken off the sand')
