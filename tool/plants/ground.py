"""Rebuild the coastal ground maps. Run from the repo root with the same
Python dependencies as atlas.py. Poly Haven CC0 inputs are cached in .work.
"""
from pathlib import Path
from subprocess import run

import numpy as np
from PIL import Image
from scipy import ndimage as nd

OUT = Path("assets/world/ground")
CACHE = Path(".work/ground")
CACHE.mkdir(parents=True, exist_ok=True)


def scan(name, layer):
    file = f"{name}_{layer}_1k.jpg"
    path = CACHE / file
    if not path.exists():
        url = f"https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/{name}/{file}"
        run(["curl", "-fsSL", "--max-time", "25", "--retry", "1", url, "-o", path],
            check=True)
    return np.asarray(Image.open(path).convert("RGB").resize((672, 672)),
                      dtype=np.float32) / 255


def centred(a):
    return (a - a.mean()) / max(a.std(), .001)


def save(file, data):
    pixels = np.clip(data * 255 + .5, 0, 255).astype("uint8")
    Image.fromarray(pixels).save(OUT / file, quality=87, subsampling=0)


def surfaces():
    # RG holds signed surface slopes, B combines the scan's displacement and
    # reflectance. Suppress the broad stains that give away a repeating tile.
    atlas = np.empty((1536, 1536, 3), np.float32)
    for i, name in enumerate(("grass_ground", "withered_grass",
                              "gravel_ground_01", "coast_sand_01")):
        colour = scan(name, "diff").mean(axis=2)
        height = scan(name, "disp")[..., 0]
        normal = scan(name, "nor_gl")[..., :2]
        # Some scans encode normal maps with a transfer curve.
        if normal.mean() > .65:
            normal = normal ** 2.2
        normal -= normal.mean(axis=(0, 1))
        relief = .65 * centred(colour) + .35 * centred(height)
        relief -= .86 * nd.gaussian_filter(relief, 32, mode="wrap")
        # Flip OpenGL's green channel for the image-space V direction.
        xy = normal * [.14, -.14] / max(.05, normal.std())
        packed = np.dstack((.5 + xy, .5 + .145 * centred(relief)))
        row, col = (i // 2) * 768, (i % 2) * 768
        atlas[row:row+768, col:col+768] = np.pad(
            packed, ((48, 48), (48, 48), (0, 0)), mode="wrap")
    save("verge.jpg", atlas)


def canopy():
    # Two overlapping scales of low rounded crowns with irregular edges and
    # contact darkening. Independent channels also break up the soil boundaries.
    rng = np.random.default_rng(496)
    size = 1024

    def noise(n):
        grid = rng.standard_normal((n, n), dtype=np.float32)
        return nd.zoom(grid, size / n, mode="grid-wrap", grid_mode=True, order=3)

    field = .48 * noise(8) + .34 * noise(19) + .21 * noise(47) + .1 * noise(93)
    fine = .40 * noise(109) + .28 * noise(232) + .20 * noise(460)
    crowns = np.zeros_like(field)
    for radius, count in [(17, 940), (9, 2200), (5, 3700)]:
        seeds = rng.random(field.shape) < count / size**2
        d = nd.distance_transform_edt(~np.pad(seeds, 48, mode="wrap"))[48:-48, 48:-48]
        mound = 1 - (d / radius)**2 + .42 * field + .26 * fine
        crowns = np.maximum(crowns, mound)
    edge = nd.gaussian_filter(crowns, 5, mode="wrap") - crowns
    thicket = .50 - .37 * crowns - .40 * edge + .14 * fine
    save("scrub.jpg", np.dstack((thicket, .5 + .28 * field, .5 + .31 * fine)))


if __name__ == "__main__":
    surfaces()
    canopy()
