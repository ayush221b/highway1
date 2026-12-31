"""The largest jump in brightness between frames in a row, from the pictures of tool/wires.mjs.
usage: python3 tool/jumps.py <folder>/<name> ...   (reads <name>-00.png, <name>-01.png, ...)
Prints, in 255ths, for the average of the whole picture: how far it moves at most from one frame to the next, and how much
it breaks out of the pace it was changing at. Passing under lamps changes it evenly; a lamp that pops does not. Then the
same break for the worst of 32 x 18 fields, and for 99 fields in 100: mostly edges that move through them."""
import glob, sys
import numpy as np
from PIL import Image

for name in sys.argv[1:]:
    fields = []
    for f in sorted(glob.glob(name + '-[0-9][0-9].png')):
        with Image.open(f) as im:
            a = np.asarray(im.convert('RGB').resize((1024, 576), Image.BOX), dtype=np.float32) @ [.2126, .7152, .0722]
        fields.append(a.reshape(18, 32, 32, 32).mean((1, 3)))
    a = np.stack(fields)
    whole = a.mean((1, 2))
    kick = np.abs(np.diff(a, 2, axis=0))
    print(f'{name.split("/")[-1]:14} {len(a)} frames   whole: step {np.abs(np.diff(whole)).max():5.2f}  break {np.abs(np.diff(whole, 2)).max():5.2f}'
          f'   fields: break {kick.max():6.1f}  99% {np.percentile(kick, 99):5.1f}')
