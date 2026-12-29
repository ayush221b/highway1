"""Road heights the ground survey cannot give, taken from the laser survey instead.

At Devil's Slide the road leaves the hillside on a bridge and goes straight into the tunnel. The ground
survey has no bridge decks in it, so the first version drew a straight line from the last ground north of
the bridge to the first ground south of the tunnel. That put our deck 9 m too low at the tunnel mouth, and
the northbound one was tilted by a single height read off the hillside. The 2016 laser survey (USGS, West
Coast El Nino, first returns) has the southbound deck: 103.9 m, falling 2% to 102.7 m at the tunnel. The
2002 design drawing of the north portal agrees (102 m). So: a crest over the bridge, then one straight
grade through the tunnel. road.py calls slide(); run this file once to correct published road data.
usage: python3 tool/route/levels.py [route folder]"""
import json, os, sys
from pathlib import Path
import numpy as np

PORTAL = -122.50993, 37.58252   # north mouth of the southbound bore
SOUTH = -122.51577, 37.57178    # its south mouth
DECK = 102.75                   # metres above the sea at the north mouth, both bores
STEP = 4


def slide(road, world):
    """Sets y and grade over the bridge and through the tunnel of one carriageway, stored southwards."""
    near = lambda p: int(np.hypot(road['x']-p[0], road['z']-p[1]).argmin())
    a, b = near(world(*PORTAL)), near(world(*SOUTH))
    b += int(np.argmax(road['kind'][b-8:b+40] != 2))-8  # the first station out of the tunnel
    if abs(road['y'][a]-DECK) < .3: return None  # done before
    y = road['y'].astype(float); fall = (y[b+1]-DECK)/((b+1-a)*STEP)
    line = DECK+(np.arange(len(y))-a)*STEP*fall
    # The crest leaves the climb where a parabola ends exactly on the tunnel's grade at the tunnel.
    best = None
    for i in range(max(2, a-120), a-60):
        rise = (y[i+1]-y[i-1])/(2*STEP); long = 2*(line[i]-y[i])/(rise-fall)
        if rise > .03 and long > 0 and (best is None or abs(i+long/STEP-(a-3)) < abs(best[0]+best[2]/STEP-(a-3))): best = i, rise, long
    i, rise, long = best; d = (np.arange(len(y))-i)*STEP
    y = np.where(d <= 0, y, np.where(d < long, y[i]+rise*d-(rise-fall)*d*d/(2*long), line)); y[b+1:] = road['y'][b+1:]
    road['y'] = y; road['grade'][max(0, i-1):b+4] = np.gradient(y, STEP)[max(0, i-1):b+4]
    return i, a, b


def ground(x, z):
    """Published ground height at each point."""
    from common import ROOT
    i, j = (x//1024).astype(int), (z//1024).astype(int); tile = {k: np.fromfile(ROOT/'n'/f'{k[0]}_{k[1]}.h', '<u2').reshape(513, 513)*.025-60 for k in set(zip(i.tolist(), j.tolist()))}
    return np.array([tile[a, b][round((v-b*1024)/2), round((u-a*1024)/2)] for a, b, u, v in zip(i.tolist(), j.tolist(), x, z)])


def main():
    from common import ROAD, ROOT, put, read, world
    meta = read(ROOT/'road.json'); south, north = (np.fromfile(ROOT/f, ROAD) for f in ('road.bin', 'north.bin')); part = next(p for p in meta['northSections'] if p['start'] < 31200 < p['end'])
    run = north[part['first']:part['first']+part['count']].copy()
    for name, r in ('south', south), ('north', run):
        was = r['y'].copy(); done = slide(r, world)
        if not done: return print('these heights are in already')
        i, a, b = done; moved = r['y']-was
        print(f"{name}: crest from {was[i]:.1f} m, deck at most {r['y'][i:a].max():.1f} m, {r['y'][a]:.1f} m at the tunnel, grade {r['grade'][a+20]*100:.2f}%, raised by up to {moved.max():.1f} m, lowered by up to {-moved.min():.1f} m, steepest {abs(r['grade'][max(0, i-20):b+20]).max()*100:.1f}%, tightest crest {1/abs(np.diff(r['grade'][i:b])/STEP).max():.0f} m")
    north[part['first']:part['first']+part['count']] = run
    for path in (ROOT/'features.json', ROOT/'raw/steep/features.json'):  # beaches.py starts from the second
        if not path.exists(): continue
        features = read(path)
        for b in features['bridges']:
            if 31000 < b['start'] < 31400: r = south[b['start']//4:b['end']//4]; b['height'] = round(float(np.max(r['y']-ground(r['x'], r['z']))), 2); print('bridge height', b['height'])
        put(path, json.dumps(features, separators=(',', ':'), ensure_ascii=False).encode())
    put(ROOT/'road.bin', south.tobytes()); put(ROOT/'north.bin', north.tobytes())
    # The ground at the ends of the bridge follows. beaches.py starts from its own copies: correct those too.
    from scipy.spatial import cKDTree
    from extend import fit
    at = [r[(np.hypot(r['x']-x, r['z']-z) < 420) & (r['kind'] == 0)] for r in (south, run) for x, z in (world(*PORTAL),)]; at = np.concatenate(at)
    off = abs(ground(at['x'], at['z'])-at['y']) > .8; print(int(off.sum()), 'of', len(at), 'stations need the ground fitted')
    if off.any():
        cells = {(int((x+dx)//1024), int((z+dz)//1024)) for x, z in zip(at['x'][off], at['z'][off]) for dx in (-15, 15) for dz in (-15, 15)}
        for folder in ('n', 'raw/steep'): fit(cells, np.concatenate((south, north)), cKDTree(np.column_stack((at['x'][off], at['z'][off]))), folder)


if __name__ == '__main__':
    if len(sys.argv) > 1: os.environ['ROUTE_ROOT'] = sys.argv[1]
    main()
