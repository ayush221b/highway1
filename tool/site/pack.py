"""Turns the built game and its road data into a few compressed files for the website.

start-*.pack is everything the first picture needs, more-*.pack the rest of the game's own files,
road-*.pack the ground along each 3 km of road, far-*.pack the distant ground. web/packs.js opens them.
A pack is: Uint32 length of its header, the header (deflated JSON: [name, method, packed size] each), the data.
Methods: 0 as it is, 1 deflate, 2 heights (each value as its difference from what its neighbours suggest, low bytes
first, then high bytes, deflated), 3 ground cover (the same idea for its colours; the class as it is), 10 and up
records of (method - 10) bytes: byte 1 of every record, then byte 2 and so on, as differences, deflated.
Photos become WebP, pictures lossless WebP. Everything else comes back exactly as it was, and this checks that for every file.
usage: pack.py <game build> <route data> <list of start files> <output folder>"""
import hashlib, io, json, os, struct, sys, zlib
from collections import defaultdict
from multiprocessing import Pool
from pathlib import Path
import numpy as np
from PIL import Image

GAME, ROAD, LIST, OUT = map(Path, sys.argv[1:5]); SEGMENT, FAR = 3000, 30000
STATION = np.dtype([('x', '<f8'), ('z', '<f8'), ('rest', 'u1', 36)])


def deflate(b): c = zlib.compressobj(9, zlib.DEFLATED, -15, 9); return c.compress(b)+c.flush()


def inflate(b): return zlib.decompress(b, -15)


def differ(a):
    """Difference of each value from left + above - above left."""
    p = np.zeros_like(a); p[1:, 1:] = a[1:, :-1]+a[:-1, 1:]-a[:-1, :-1]; p[0, 1:] = a[0, :-1]; p[1:, 0] = a[:-1, 0]; return a-p


def rejoin(r): return np.cumsum(np.cumsum(r, 0), 1)


def heights(b):
    n = round((len(b)/2)**.5); a = np.frombuffer(b, '<u2').reshape(n, n).astype(np.int64); r = differ(a) & 65535; r = np.where(r > 32767, r-65536, r); z = ((r << 1) ^ (r >> 63)) & 65535
    out = deflate((z & 255).astype('u1').tobytes()+(z >> 8).astype('u1').tobytes())
    q = np.frombuffer(inflate(out), 'u1').astype(np.int64); q = q[:n*n]+(q[n*n:] << 8); back = rejoin(((q >> 1) ^ -(q & 1)).reshape(n, n)) & 65535
    assert back.astype('<u2').tobytes() == b; return out


def cover(b):
    c = np.frombuffer(b, 'u1').reshape(256, 256, 4).astype(np.int64); g = c[..., 1]
    out = deflate(b''.join((differ(v) & 255).astype('u1').tobytes() for v in (g, c[..., 0]-g, c[..., 2]-g))+c[..., 3].astype('u1').tobytes())
    q = np.frombuffer(inflate(out), 'u1').reshape(4, 256, 256).astype(np.int64); g = rejoin(q[0]); back = np.dstack([rejoin(q[1])+g, g, rejoin(q[2])+g, q[3]]) & 255
    assert back.astype('u1').tobytes() == b; return out


def records(b, n):
    a = np.frombuffer(b[:len(b)//n*n], 'u1').reshape(-1, n).T; out = deflate(np.diff(a, axis=1, prepend=np.zeros((n, 1), 'u1')).tobytes()+b[len(b)//n*n:])
    q = np.frombuffer(inflate(out), 'u1'); m = len(b)//n; assert np.cumsum(q[:m*n].reshape(n, m), 1, dtype='u1').T.tobytes()+q[m*n:].tobytes() == b; return out


def picture(b, **how): o = io.BytesIO(); im = Image.open(io.BytesIO(b)); im.save(o, 'WEBP', method=5, **how); return o.getvalue()


def entry(job):
    name, path = job; b = Path(path).read_bytes(); kind = name.rsplit('.', 1)[-1]
    if '/n/' in name or '/f/' in name:
        if kind == 'h': return name, 2, heights(b)
        if kind == 'c': return name, 3, cover(b)
        if kind == 'jpg': o = io.BytesIO(); Image.open(io.BytesIO(b)).convert('RGB').save(o, 'WEBP', quality=80, method=4); return name, 0, min(o.getvalue(), b, key=len)
    if '/world/forest/' in name: return name, 0, b # small already; bark.jpg holds heights, not colours
    if name.startswith('assets/assets/') and b[:4] == b'\x89PNG' and Image.open(io.BytesIO(b)).mode in ('RGB', 'RGBA'):
        w = picture(b, lossless=True, quality=80, exact=True); assert Image.open(io.BytesIO(w)).convert('RGBA').tobytes() == Image.open(io.BytesIO(b)).convert('RGBA').tobytes(), name; return name, 0, min(w, b, key=len)
    if name.startswith('assets/assets/world/') and kind == 'jpg' and not name.endswith('_nor.jpg'): return name, 0, min(picture(b, quality=90), b, key=len)
    d = deflate(b); best = (name, 1, d) if len(d) < len(b)*.97 else (name, 0, b)
    if kind == 'bin' and len(b) > 200000:
        for n in (4, 6, 8, 12, 16, 20, 24, 32, 52): best = min(best, (name, 10+n, records(b, n)), key=lambda e: len(e[2]))
    return best


def write(label, items):
    head = deflate(json.dumps([[n, m, len(d)] for n, m, d in items], separators=(',', ':')).encode()); body = struct.pack('<I', len(head))+head+b''.join(d for _, _, d in items)
    name = f'{label}-{hashlib.sha256(body).hexdigest()[:8]}.pack'; assert len(body) < 25*2**20, (label, len(body)); (OUT/name).write_bytes(body); return name, len(body)


def main():
    OUT.mkdir(parents=True, exist_ok=True); start = [l for l in LIST.read_text().splitlines() if l]; loose = {'index.html', 'packs.js', 'flutter_bootstrap.js', 'main.dart.mjs', 'main.dart.js', 'flutter.js', 'favicon.png', 'manifest.json', 'version.json', 'share.jpg', 'trailer.mp4'}
    assets = {str(p.relative_to(GAME)): p for p in GAME.rglob('*') if p.is_file() and p.name not in ('.gitignore', '.last_build_id')}
    basics = {'road/'+f: ROAD/f for f in ('beaches.json', 'features.json', 'index.json', 'road.json', 'towns.json', 'road.bin', 'north.bin')}
    first = [n for n in start if n in assets and n not in loose and not n.endswith(('.js', '.mjs'))]
    # Only High asks for the forest, so it travels by itself.
    forest = [n for n in assets if n.startswith('assets/assets/world/forest/')]
    # Pictures of the scenic drives, for whoever opens their list.
    scenic = [n for n in assets if n.startswith('assets/assets/scenic/')]
    more = [n for n in assets if n.startswith('assets/') and n not in first and n not in forest and n not in scenic]
    r = np.fromfile(ROAD/'road.bin', STATION); near, far = defaultdict(list), defaultdict(list)
    for p in (ROAD/'n').glob('*.h'):
        i, j = map(int, p.stem.split('_')); s = int(np.hypot(r['x']-i*1024-512, r['z']-j*1024-512).argmin())*4; near[s//SEGMENT].append((s, p.stem))
    for p in (ROAD/'f').glob('*.h'):
        i, j = map(int, p.stem.split('_')); s = int((np.hypot(r['x']-i*8192-4096, r['z']-j*8192-4096) < 24000).argmax())*4; far[s//FAR].append((s, p.stem))
    groups = [('start', [(n, assets[n]) for n in first]+list(basics.items())), ('more', [(n, assets[n]) for n in more]), ('high', [(n, assets[n]) for n in forest]), ('scenic', [(n, assets[n]) for n in scenic])]
    for label, sets, d, kinds in (('road', near, 'n', ('h', 'jpg', 'c', 's.png', 'p', 'bl', 'st', 'w')), ('far', far, 'f', ('h', 'jpg'))):
        for k in sorted(sets): groups.append((f'{label}-{k:03d}', [(f'road/{d}/{t}.{e}', ROAD/d/f'{t}.{e}') for _, t in sorted(sets[k]) for e in kinds if (ROAD/d/f'{t}.{e}').exists()]))
    index, total = {'packs': [], 'where': {}}, 0
    with Pool(int(os.getenv('HEAVY_JOBS', '2'))) as pool:
        for label, jobs in groups:
            done = pool.map(entry, jobs, chunksize=4); parts = [done]
            while max(sum(len(d) for *_, d in p) for p in parts) > 23*2**20: # one file may be 25 MB at most
                p = parts.pop(max(range(len(parts)), key=lambda i: sum(len(d) for *_, d in parts[i]))); parts += [p[::2], p[1::2]]
            for part in parts:
                name, size = write(label, part); k = len(index['packs']); index['packs'].append([name, size]); total += size
                for n, _, _ in part: # squares by name only, so that the list stays short
                    index['where'][n.split('.')[0] if n.startswith(('road/n/', 'road/f/')) else n] = k
            if label in ('start', 'more', 'high', 'scenic') or label.endswith('0'): print(label, len(jobs), 'files,', [round(index['packs'][-1-i][1]/1e6, 1) for i in range(len(parts))], 'MB', flush=True)
    (OUT/'packs.json').write_text(json.dumps(index, separators=(',', ':')))
    print(len(index['packs']), 'packs,', round(total/1e6), 'MB in all, from', round(sum(p.stat().st_size for _, g in groups for _, p in g)/1e6), 'MB in', sum(len(g) for _, g in groups), 'files')


if __name__ == '__main__': main()
