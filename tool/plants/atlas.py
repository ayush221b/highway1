"""Packs baked plants into assets/world/plants.png (4x4 cells) and prints each cell's width/height. usage: atlas.py <baked dir>..."""
import sys, json, numpy as np
from pathlib import Path
from PIL import Image
from scipy import ndimage as nd
C = 512; pics = {p.stem: p for d in sys.argv[1:] for p in Path(d).glob('*.png')}
cells = [('searsia_burchellii_Cube014_0', 0), ('searsia_burchellii_Cube015_0', 0), ('searsia_burchellii_Cube016_0', 0), ('searsia_lucida_0', 2),
         ('fir_tree_01_0', 0), ('fir_tree_01_0', 1), ('pine_tree_01__a_0', 0), ('pine_tree_01__a_120', 0),
         ('island_tree_01_0', 0), ('island_tree_02_0', 0), ('jacaranda_tree_0', 0), ('jacaranda_tree_90', 0),
         ('grass_medium_02__e_0', 0), ('grass_medium_02__b_0', 0), ('fir_sapling_medium_0', 0), ('fir_sapling_medium_0', 1)]
A = np.zeros((C*4, C*4, 4), np.float32); wide = []
for i, (name, part) in enumerate(cells):
    im = Image.open(pics[name]).convert('RGBA'); a = np.asarray(im)[..., 3] > 60; cols = nd.binary_dilation(a.any(0), iterations=3); lab, n = nd.label(cols)
    runs = [r[0] for r in nd.find_objects(lab)]; runs = [r for r in runs if r.stop-r.start > a.shape[1]*.05]; r = runs[part] if len(runs) > part else runs[-1]
    rows = np.flatnonzero(a[:, r].any(1)); box = (r.start, rows[0], r.stop, rows[-1]+1); w, h = box[2]-box[0], box[3]-box[1]; wide.append(round(w/h, 3))
    q = np.asarray(im.crop(box).resize((C-20, C-12), Image.LANCZOS)).astype(np.float32)/255; m = q[..., 3] > .5; lin = q[..., :3]**2.2
    lum = lin[m].mean(); hue = lin[m].mean(0); lin = lin/(hue*.6+lum*.4)*.30; lin = np.clip(lin, 0, 1)
    ix = nd.distance_transform_edt(~m, return_distances=False, return_indices=True); rgb = lin[ix[0], ix[1]]**(1/2.2)
    y, x = (i//4)*C, (i % 4)*C; A[y+12:y+C, x+10:x+C-10, :3] = rgb; A[y+12:y+C, x+10:x+C-10, 3] = q[..., 3]
Image.fromarray((np.clip(A, 0, 1)*255).astype(np.uint8)).save('assets/world/plants.png'); print(json.dumps(wide))
