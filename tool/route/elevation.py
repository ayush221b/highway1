"""Pixel centres on one integer lattice, including across retry subdivisions."""

from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache

import numpy as np
from common import RAW, fetch
from PIL import Image
from scipy import ndimage as nd

SERVER = "https://elevation.nationalmap.gov/arcgis/rest/services/3DEPElevation/ImageServer/exportImage"
N = 2048


def source(x, z, step, n):
    return RAW / "dem" / f"{step}_{x}_{z}_{n}.tif"


def obtain(x, z, step=2, n=N):
    target = source(x, z, step, n)
    if target.exists():
        return
    flag = target.with_suffix(".split")
    if not flag.exists():
        left, top = 500000 + x - step // 2, 4000000 - z + step // 2
        try:
            fetch(
                target,
                SERVER,
                dict(
                    bbox=f"{left},{top - n * step},{left + n * step},{top}",
                    bboxSR=26910,
                    imageSR=26910,
                    size=f"{n},{n}",
                    format="tiff",
                    pixelType="F32",
                    interpolation="RSP_BilinearInterpolation",
                    f="image",
                ),
                attempts=2 if n > 512 else 5,
                size=(n, n),
                timeout=45,
            )
            return
        except (OSError, ValueError):
            if n <= 512:
                raise
            flag.touch()
    for dz in (0, n // 2 * step):
        for dx in (0, n // 2 * step):
            obtain(x + dx, z + dz, step, n // 2)


def blocks(x, z, step):
    return sorted(set(zip(np.asarray(x) // (step * N), np.asarray(z) // (step * N))))


def download(points, step=2, pad=32):
    regions = set()
    for dx in (-pad, pad):
        for dz in (-pad, pad):
            regions.update(blocks(points[:, 0] + dx, points[:, 1] + dz, step))
    tasks = [(int(i) * N * step, int(j) * N * step, step) for i, j in regions]
    tasks.sort(key=lambda t: abs(t[1] + 33000))
    print(len(tasks), "DEM blocks", flush=True)
    with ThreadPoolExecutor(5) as pool:
        for i, _ in enumerate(pool.map(lambda t: obtain(*t), tasks), 1):
            if i % 5 == 0 or i == len(tasks):
                print("DEM", i, "/", len(tasks), flush=True)


def load(x, z, step, n):
    path = source(x, z, step, n)
    if path.with_suffix(".split").exists():
        half = n // 2 * step
        return np.block([[load(x + dx, z + dz, step, n // 2) for dx in (0, half)] for dz in (0, half)])
    with Image.open(path) as im:
        tags = im.tag_v2
        if 0 in tags.get(324, ()):
            # Pillow treats missing blocks as offsets into the TIFF header.
            if tags[259] != 1 or path.open("rb").read(2) != b"II":
                raise ValueError(f"unsupported sparse format {path}")
            w, h = tags[322], tags[323]
            data = np.full((n, n), np.nan, dtype=np.float32)
            with path.open("rb") as f:
                for k, offset in enumerate(tags[324]):
                    if offset:
                        r, c = divmod(k, n // w)
                        f.seek(offset)
                        data[r * h : (r + 1) * h, c * w : (c + 1) * w] = np.frombuffer(
                            f.read(w * h * 4), "<f4"
                        ).reshape(h, w)
        else:
            data = np.array(im, dtype=np.float32)
    data[~np.isfinite(data) | (abs(data) > 5000)] = np.nan
    return data


@lru_cache(10)
def block(i, j, step):
    return load(int(i) * step * N, int(j) * step * N, step, N)


def lattice(x, z, step):
    """Read a rectangular window using world coordinates of grid vertices."""
    result = np.empty((len(z), len(x)), dtype=np.float32)
    for j in np.unique(z // (N * step)):
        rows = np.flatnonzero(z // (N * step) == j)
        for i in np.unique(x // (N * step)):
            cols = np.flatnonzero(x // (N * step) == i)
            result[np.ix_(rows, cols)] = block(i, j, step)[np.ix_(z[rows] // step % N, x[cols] // step % N)]
    return result


def reject_invalid(values, coastal=None):
    """Discard the three-pixel interpolation apron before any filling."""
    invalid = (~np.isfinite(values)) | (abs(values) > 5000)
    invalid = nd.maximum_filter(invalid, size=7)
    clean = np.where(invalid, np.nan, values)
    # A high value can only exceed the median by 60 if it exceeds the
    # minimum by at least that much. Evaluate the median only there.
    low = nd.minimum_filter(np.where(invalid, np.inf, clean), size=9)
    candidates = clean > low + 60
    if coastal is not None:
        candidates &= coastal
    if candidates.any():
        windows = np.lib.stride_tricks.sliding_window_view(np.pad(clean, 4, mode="edge"), (9, 9))
        median = np.nanmedian(windows[candidates], axis=(1, 2))
        clean[candidates] = np.where(clean[candidates] > median + 60, np.nan, clean[candidates])
    return clean


def sample(points):
    x, z = points.reshape(-1, 2).T / 2
    ix, iz = np.floor(x).astype(int), np.floor(z).astype(int)
    total = np.zeros(len(x))
    weight = np.zeros(len(x))
    # Group by the exact set of source blocks needed by each probe.
    # A diagonal line's bounding box can include unrelated neighbours.
    key = (
        ((ix - 7) // N * 10000 + (iz - 7) // N) * 4
        + 2 * ((ix - 7) // N != (ix + 8) // N)
        + ((iz - 7) // N != (iz + 8) // N)
    )
    order = np.argsort(key)
    for ids in np.split(order, np.where(np.diff(key[order]))[0] + 1):
        # Only read the part of the block containing probes. Use the same
        # halo as the terrain filter, even where the route crosses a join.
        left, top = ix[ids].min() - 7, iz[ids].min() - 7
        a = lattice(np.arange(left, ix[ids].max() + 9) * 2, np.arange(top, iz[ids].max() + 9) * 2, 2)
        a = reject_invalid(a)
        for dx, dz in ((0, 0), (1, 0), (0, 1), (1, 1)):
            u, v = ix[ids] + dx, iz[ids] + dz
            w = (1 - abs(x[ids] - u)) * (1 - abs(z[ids] - v))
            data = a[v - top, u - left]
            total[ids] += np.nan_to_num(data) * w
            weight[ids] += np.isfinite(data) * w
    return np.divide(total, weight, out=np.full_like(total, np.nan), where=weight > 0).reshape(
        points.shape[:-1]
    )


if __name__ == "__main__":
    from pathway import lines

    _, s, n = lines()
    download(np.vstack((s.xy, n.xy)), pad=48)
