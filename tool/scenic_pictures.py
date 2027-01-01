"""The pictures in the list of scenic drives, taken in the game from above and behind the car.
usage: python3 tool/scenic_pictures.py cameras            prints name=query for tool/wires.mjs, one a line
       python3 tool/scenic_pictures.py save <pictures>    makes assets/scenic/*.webp of them
All of it: SIZE=1280x720@1 node tool/wires.mjs <build> <pictures> "${(@f)$(python3 tool/scenic_pictures.py cameras)}" (zsh)"""
import json, math, sys
from pathlib import Path
import numpy as np

# hour, metres down the road; the eye: metres behind the car, up and right; where it looks: ahead, up, right; field of view
SHOTS = {
    'golden-gate-bridge': (16.5, 1250, 22, 9, 6, 60, 6, 0, 48),
    'devils-slide': (17.5, 33060, 26, 11, 8, 120, -4, 14, 46),
    'pescadero': (10, 70540, 26, 11, 8, 110, -2, 14, 48),
    'point-lobos': (15, 213600, 26, 12, 9, 110, -3, 16, 46),
    'bixby-creek-bridge': (19, 221540, 20, 20, 40, 140, -6, 40, 50),
    'big-sur-redwoods': (10, 236060, 22, 6, 3, 80, 6, 0, 52),
    'mcway-falls': (16, 257060, 26, 14, 10, 100, -6, 20, 48),
    'lucia': (15, 283060, 26, 12, 9, 110, -5, 20, 48),
    'ragged-point': (18.6, 318060, 26, 14, 10, 120, -7, 18, 48),
}


def cameras():
    about = json.loads(Path('route_data/road.json').read_text()); at = {f['name']: f['offset'] for f in about['fields']}
    kind = {'names': ['x', 'z', 'y', 'heading'], 'formats': ['<f8', '<f8', '<f4', '<f4']}
    road = np.fromfile('route_data/road.bin', np.dtype({**kind, 'offsets': [at[n] for n in kind['names']], 'itemsize': about['stride']}))
    for name, (hour, s, back, up, right, ahead, high, aside, fov) in SHOTS.items():
        p = road[round(s/about['step'])]; sin, cos = math.sin(p['heading']), math.cos(p['heading'])
        spot = lambda on, out, y: (p['x']+sin*on+cos*out, p['y']+y, p['z']-cos*on+sin*out)
        cam = ','.join(f'{v:.1f}' for v in (*spot(-back, right, up), *spot(ahead, aside, high), fov))
        print(f'{name}=go={s}&hour={hour}&weather=clear&level=full&cam={cam}')


def save(folder):
    from PIL import Image
    for name in SHOTS:
        picture = Image.open(Path(folder)/f'{name}.png').convert('RGB').resize((480, 270), Image.LANCZOS); out = Path(f'assets/scenic/{name}.webp')
        for quality in range(86, 40, -4):
            picture.save(out, quality=quality, method=6)
            if out.stat().st_size <= 40000: break
        print(name, quality, out.stat().st_size)


save(sys.argv[2]) if sys.argv[1:2] == ['save'] else cameras()
