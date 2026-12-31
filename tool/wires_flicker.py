"""How unsteady cables and rails are while the car moves. Takes frames made by tool/wires.mjs:

  python3 tool/wires_flicker.py <folder of true frames> <folder> [folder ...]

The true frames are the same drive with `&trial=level:low;off:traffic;scale:1.8;aa:msaa`: 16 pixels, 64 samples, for each
one of Low. A picture may be wrong and steady. What is wrong in one frame and not in the next is flicker: the mean of
|(frame - true) now - (frame - true) one frame ago|, in 255ths, and the share of pixels where that is more than 16.
The regions are for go=1650 at 1440x790@2.
"""
import glob
import sys

import numpy as np
from PIL import Image

REGIONS = {
    'far cables, left': (440, 60, 612, 330), 'near cables, left': (60, 0, 440, 300),
    'cables, right': (655, 60, 860, 320), 'railing, left': (60, 330, 600, 372),
    'railing, right': (700, 340, 1240, 480), 'road, to compare': (300, 430, 640, 600),
}


def linear(a):
    return np.where(a <= .04045, a / 12.92, ((a + .055) / 1.055) ** 2.4)


def shown(a):
    return np.where(a <= .0031308, a * 12.92, 1.055 * np.maximum(a, 1e-9) ** (1 / 2.4) - .055)


def load(folder, size=None):
    frames = []
    for name in sorted(glob.glob(folder + '/*.png')):
        a = np.asarray(Image.open(name).convert('RGB'), np.float32) / 255
        if size and a.shape[1::-1] != size:  # averaged as light, not as numbers
            a = shown(np.stack([np.asarray(Image.fromarray(linear(a[..., c]).astype(np.float32)).resize(size, Image.BOX)) for c in range(3)], -1))
        frames.append(a * 255)
    return np.stack(frames)


true, *others = sys.argv[1:]
films = [load(f) for f in others]
truth = load(true, films[0].shape[2:0:-1])
print(' ' * 20 + ''.join(f.rstrip('/').split('/')[-1].rjust(30) for f in others))
print(' ' * 20 + '    flicker   over 16  wrong by' * len(others))
for name, (x, y, x1, y1) in REGIONS.items():
    row = name.ljust(20)
    for film in films:
        wrong = (film - truth)[:, y:y1, x:x1]
        jump = np.abs(np.diff(wrong, axis=0)).mean(3)
        row += f'{jump.mean():11.2f}{100 * (jump > 16).mean():9.1f}%{np.abs(wrong).mean():10.2f}'
    print(row)
