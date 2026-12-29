"""Make shared edges and four-way corners identical, then update the index."""

from collections import defaultdict

import numpy as np
from common import ROOT, dump, put, read


def join(folder, n, scale, entries):
    # Join each lattice vertex exactly once. Averaging whole edges in turn
    # can change an already joined corner when three or four tiles meet.
    grids = {}
    corners = defaultdict(list)
    dirty = set()
    worst = fixed = 0
    for path in sorted((ROOT / folder).glob("*.h")):
        i, j = map(int, path.stem.split("_"))
        h = np.fromfile(path, "<u2").reshape(n, n)
        grids[i, j] = h
        for dx, dz in ((0, 0), (1, 0), (0, 1), (1, 1)):
            corners[i + dx, j + dz].append(((i, j), (-dz, -dx)))
    for (i, j), h in grids.items():
        for other, a, b in (
            ((i + 1, j), np.s_[1:-1, -1], np.s_[1:-1, 0]),
            ((i, j + 1), np.s_[-1, 1:-1], np.s_[0, 1:-1]),
        ):
            if other not in grids:
                continue
            u, v = h[a].astype(np.int32), grids[other][b]
            gap = int(abs(u - v).max())
            if gap:
                h[a] = v[:] = (u + v) // 2
                dirty.update(((i, j), other))
                worst = max(worst, gap)
                fixed += 1
    for group in corners.values():
        values = [int(grids[t][k]) for t, k in group]
        if min(values) != max(values):
            for t, k in group:
                grids[t][k] = sum(values) // len(values)
                dirty.add(t)
    for t, h in grids.items():
        name = "%d_%d" % t
        if t in dirty:
            put(ROOT / folder / (name + ".h"), h.tobytes())
        entries[name].update(low=round(int(h.min()) * scale - 60, 1),
                             high=round(int(h.max()) * scale - 60, 1))
    print(folder, "edges joined", fixed, "largest gap was %.2f m" % (worst * scale))


if __name__ == "__main__":
    index = read(ROOT / "index.json")
    join("n", 513, .025, index["near"])
    join("f", 129, .03, index["far"])
    dump(ROOT / "index.json", index)
