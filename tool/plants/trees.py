"""Reduce CC0 meshes. Blender 5.3 -b --factory-startup -P tool/plants/trees.py
-- VEG_DIR PALM.glb OUTPUT_DIR. Add Pillow to Blender's Python path.
VEG_DIR contains Poly Haven 1k glTF folders (fetch.py).
PALM.glb is https://grab3d.com/dl/palm-tree/palm-tree.glb.

The game uses +Y up, as in glTF. Read only the primitives required at each
step. Importing every individual needle as a Blender object is prohibitive.
"""
import io
import json
import os
import struct
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np

sys.path.extend(os.environ.get("PYTHONPATH", "").split(os.pathsep))
from PIL import Image, ImageDraw, ImageFilter

root, palm, output = map(Path, sys.argv[sys.argv.index("--") + 1:])
FIR, PINE = "fir_tree_01", "pine_tree_01"
JAC, A, B = "jacaranda_tree", "island_tree_01", "island_tree_02"
SHRUB = "searsia_lucida"
# Source mesh indices, crown width/height, breast diameter/height, vertical
# remap of scan heights (0, 25, 50, 75, 100%), prevailing lean and bark tint.
looks = [
    ("redwood", FIR, (2, 1), .265, .030, (.34, .57, .79), 0, (115, 66, 48)),
    ("cypress", B, (0, 0), 1.19, .037, (.34, .71, .92), .18, (88, 78, 64)),
    ("pine", PINE, (1, 2), .57, .033, (.33, .58, .82), .022, (101, 75, 58)),
    ("gum", JAC, (0, 0), .52, .027, (.45, .66, .84), -.02, (183, 175, 155)),
    ("oak", A, (0, 0), 1.36, .058, (.27, .48, .76), 0, (85, 75, 60)),
    ("palm", "palm", (0, 0), .32, .024, (.31, .62, .88), 0, (138, 111, 78)),
    ("ornamental", A, (0, 0), .82, .033, (.43, .62, .82), 0, (104, 86, 69)),
    ("plane", JAC, (0, 0), .91, .034, (.33, .59, .81), 0, (151, 141, 113)),
    ("shrub", SHRUB, (0, 1), 1.49, .043, (.18, .44, .75), 0, (101, 76, 57)),
]
CELL = 192
leaves = Image.new("RGBA", (CELL * 9, CELL * 8))
bark = Image.new("RGB", (1536, 1536))


class Source:
    def __init__(self, name):
        self.path = root / name
        if name == "palm":
            with palm.open("rb") as f:
                size = struct.unpack("<I", f.read(16)[12:])[0]
                f.read(4)
                self.doc = json.loads(f.read(size))
                f.read(8)
                self.buf = f.read()
        else:
            self.doc = json.loads((self.path / (name + ".gltf")).read_text())
            self.buf = np.memmap(self.path / self.doc["buffers"][0]["uri"],
                                 mode="r", dtype="uint8")

    def array(self, index):
        a = self.doc["accessors"][index]
        view = self.doc["bufferViews"][a["bufferView"]]
        n = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[a["type"]]
        dtype = np.dtype({5125: "<u4", 5123: "<u2", 5126: "<f4"}[a["componentType"]])
        return np.ndarray((a["count"], n), dtype, buffer=self.buf,
                          offset=view.get("byteOffset", 0) + a.get("byteOffset", 0),
                          strides=(view.get("byteStride", n * dtype.itemsize), dtype.itemsize))

    def image(self, material):
        tex = material["pbrMetallicRoughness"]["baseColorTexture"]["index"]
        im = self.doc["images"][self.doc["textures"][tex]["source"]]
        if "uri" in im:
            return Image.open(self.path / im["uri"]).convert("RGB")
        view = self.doc["bufferViews"][im["bufferView"]]
        start = view.get("byteOffset", 0)
        return Image.open(io.BytesIO(self.buf[start:start + view["byteLength"]])).convert("RGB")

    def parts(self, name, number):
        parts = {}
        for p in self.doc["meshes"][number]["primitives"]:
            mat = self.doc["materials"][p["material"]]
            label = mat["name"]
            attr = p["attributes"]
            v = self.array(attr["POSITION"])
            # Some trunks have no UVs. Only the sprays and the combined
            # palm mesh need source UVs. Wood is unwrapped after reduction.
            uv = self.array(attr["TEXCOORD_0"]) if "TEXCOORD_0" in attr else None
            f = self.array(p["indices"]).reshape(-1, 3)
            im = self.image(mat)
            if name == "palm":
                # One material, separate islands for the fronds and trunk.
                x, y = ((uv[f].mean(1) % 1) * im.size).astype(int).T
                rgb = np.asarray(im)[y, x]
                green = rgb[:, 1] > rgb[:, 0]
                parts["leaf"] = v, f[green], uv, im
                parts["stem"] = v, f[~green], uv, im
            elif "leaves" in label or label.endswith("_twig"):
                parts["leaf"] = v, f, uv, im
            elif "trunk" in label or label == name:
                parts["stem"] = v, f, uv, im
            elif label.endswith(("_branches", "_bark")):
                parts["limb"] = v, f, uv, im
        return parts


def unit(v):
    return v / np.maximum(1e-7, np.linalg.norm(v, axis=-1, keepdims=True))


def simplify(vertices, faces, target):
    # Weld split UV seams before collapsing, otherwise each narrow island
    # survives as a separate shard and consumes the budget of the main limbs.
    used, indices = np.unique(faces.reshape(-1), return_inverse=True)
    mesh = bpy.data.meshes.new("wood")
    mesh.from_pydata(vertices[used].tolist(), [], indices.reshape(-1, 3).tolist())
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=.00009)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("wood", mesh)
    bpy.context.collection.objects.link(obj)
    dec = obj.modifiers.new("collapse", "DECIMATE")
    dec.use_collapse_triangulate = True
    dec.ratio = min(1, target / len(mesh.polygons))
    result = obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
    result.calc_loop_triangles()
    p = np.empty(len(result.vertices) * 3, "f")
    n = np.empty_like(p)
    f = np.empty(len(result.loop_triangles) * 3, "i")
    result.vertices.foreach_get("co", p)
    result.vertices.foreach_get("normal", n)
    result.loop_triangles.foreach_get("vertices", f)
    bpy.data.objects.remove(obj, do_unlink=True)
    bpy.data.meshes.remove(mesh)
    p, n, f = p.reshape(-1, 3), n.reshape(-1, 3), f.reshape(-1, 3)
    if len(f) > target * 1.1:
        # A decimator cannot collapse the last face of a loose twig.
        a, b, c = p[f].transpose(1, 0, 2)
        area = np.linalg.norm(np.cross(b - a, c - a), axis=1)
        f = f[np.argsort(area)[-target:]]
    used, f = np.unique(f.flatten(), return_inverse=True)
    return p[used], n[used], f.reshape(-1, 3)


def groups(centres, depth):
    """Median splits of real twig positions. Coarser cards cover four siblings."""
    indices = [np.arange(len(centres))]
    for _ in range(depth):
        new = []
        for idx in indices:
            points = centres[idx]
            axis = np.ptp(points, axis=0).argmax()
            half = len(idx) // 2
            order = np.argpartition(points[:, axis], half)
            new.extend((idx[order[:half]], idx[order[half:]]))
        indices = new
    return indices


def project(tri, uv, image, rng):
    """Orthographic swatch of one real spray, with cut-out holes.

    Splat area-weighted barycentric samples of textured source triangles.
    Supersample the mask, then bleed the colour into transparent texels.
    """
    p = tri.reshape(-1, 3)
    axes = np.linalg.eigh(np.cov(p.T))[1][:, [2, 1]]
    xy = p @ axes
    xy = ((xy - xy.min(0)) / np.maximum(1e-7, np.ptp(xy, axis=0))).reshape(-1, 3, 2)
    a, b, c = xy.transpose(1, 0, 2)
    d, e = b - a, c - a
    area = abs(d[:, 0] * e[:, 1] - d[:, 1] * e[:, 0])
    samples = rng.choice(len(a), 180000, p=area / area.sum())
    w = rng.dirichlet([1, 1, 1], len(samples))
    u, v = ((np.einsum('ij,ijk->ik', w, uv[samples]) % 1) * image.size).astype(int).T
    rgb = np.asarray(image)[v, u].astype(float)
    good = (rgb.max(1) > 24) & (rgb[:, 1] >= rgb[:, 0] * .78)
    if not good.any():
        raise ValueError("Source projection has no leaves")
    rgb = rgb[good]
    coords = np.einsum('ij,ijk->ik', w, xy[samples])[good]
    x, y = (coords * (CELL * 2 - 17) + 8).astype(int).T
    swatch = np.zeros((CELL * 2, CELL * 2, 4), np.uint8)
    swatch[:, :, :3] = 168
    swatch[y, x, :3] = np.clip(rgb / np.maximum(1, rgb.mean(0)) * 163, 35, 255)
    swatch[y, x, 3] = 255
    # Resize channels independently so mips cannot acquire black outlines.
    im = Image.fromarray(swatch)
    bands = [ch.resize((CELL, CELL), Image.Resampling.BOX) for ch in im.split()]
    bands[3] = bands[3].point(lambda x: min(255, x * 2.0))
    if np.asarray(bands[3]).mean() < 40:
        bands[3] = bands[3].filter(ImageFilter.MaxFilter(3))
    return Image.merge("RGBA", bands)


def cards(points, clusters, slot, style, rng):
    patches = []
    centre = points.mean(0)
    for group in clusters:
        pts = points[group]
        axes = np.linalg.eigh(np.cov(pts.T))[1][:, ::-1]
        mid = pts.mean(0)
        local = (pts - mid) @ axes
        span = np.maximum(np.ptp(local, axis=0), .001)
        # A few distant tips can stretch a whole spray into a detached
        # ribbon, especially on the outside of the broad island crowns.
        if style in ("cypress", "oak", "ornamental"):
            lo, hi = np.percentile(local, [1, 99], axis=0)
            span = np.maximum(hi - lo, .001)
            anchor = mid + axes @ ((lo + hi) / 2)
        else:
            anchor = mid + axes @ (local.min(0) + span / 2)
        for j in [1, 2]:
            scale = {"plane": .655, "gum": .84, "pine": .84, "cypress": .84}.get(style, .93)
            u = axes[:, 0] * span[0] * .64 * scale
            v = axes[:, j] * max(span[j], span[1] * .64) * .68 * scale
            if style == "gum":
                # Tip the outer sprays down without moving the branch attachment.
                u[1] -= .32 * np.linalg.norm(u) * np.sign(np.dot(u, anchor - centre))
            p = anchor + np.array([-u-v, u-v, u+v, -u+v])
            n = unit(unit(p - centre) + .46 * unit(p - anchor) + [0, .22, 0])
            uv = (np.array([[0, 0], [1, 0], [1, 1], [0, 1]]) +
                  [slot, rng.integers(7 if style == "palm" else 8)]) / [9, 8]
            patches.append(np.column_stack((p, n, uv)))
    f = np.arange(len(patches))[:, None] * 4 + [0, 1, 2, 0, 2, 3]
    return np.vstack(patches), f.reshape(-1, 3)


def write_mesh(file, wood, crown):
    verts, faces = [], []
    for p, n, f in wood:
        faces.append(f + sum(map(len, verts)))
        # Keep UV islands local to a triangle across the back seam.
        uv = np.column_stack((np.arctan2(p[:, 2], p[:, 0]) / (2 * np.pi) + .5, 1 - p[:, 1]))
        seam = np.ptp(uv[f, 0], axis=1) > .5
        cross = f[seam]
        wrap = np.unique(cross[uv[cross, 0] < .5])
        extra = uv[wrap].copy()
        extra[:, 0] += 1
        lut = np.arange(len(p))
        lut[wrap] = len(p) + np.arange(len(wrap))
        faces[-1][seam] = lut[cross] + sum(map(len, verts))
        verts.append(np.vstack((np.column_stack((p, n, uv)), np.column_stack((p[wrap], n[wrap], extra)))))
    wood_count = sum(map(len, verts))
    faces.append(crown[1] + wood_count)
    verts.append(crown[0])
    data = np.vstack(verts)
    assert np.isfinite(data).all() and np.abs(data[:, :3]).max() < 1.99
    packed = np.zeros(len(data), [('pos', '<i2', 3), ('n', 'i1', 3), ('pad', 'u1'), ('uv', '<u2', 2)])
    packed['pos'] = np.rint(data[:, :3] * 16384)
    packed['n'] = np.rint(data[:, 3:6] * 127)
    packed['uv'] = np.rint(np.clip(data[:, 6:], 0, 1.9999) * 32768)
    triangles = np.vstack(faces)
    file.write(struct.pack("<HHHH", len(data), wood_count, len(triangles), len(crown[1])))
    file.write(packed.tobytes())
    file.write(triangles.astype("<u2").tobytes())
    return len(triangles)


def palm_picture(slot, trunk, wood, fronds, leaf):
    # The old distance sheet has no palm. Use the final palm swatch to
    # keep the outline of the adapted tree past the last mesh transition.
    size = CELL * 3
    im = Image.new("RGBA", (size, size), (155, 155, 155, 0))
    pen = ImageDraw.Draw(im)
    for vertices, indices, tint in [(trunk, wood, (173, 128, 100)),
                                     (fronds, leaf, (171, 178, 157))]:
        points = vertices[:, [0, 1]].copy()
        points[:, 0] = .5 + (points[:, 0] - fronds[:, 0].mean()) / .36
        points[:, 1] = 1 - points[:, 1]
        points = points * (size - 10) + 5
        for poly in points[indices]:
            pen.polygon(poly.flatten().tolist(), fill=tint)
    leaves.paste(im.resize((CELL, CELL), Image.Resampling.LANCZOS),
                 (slot * CELL, 7 * CELL))


def bake(file, slot, look, variant):
    style, name, numbers, width, dbh, remap, lean, tone = look
    rng = np.random.default_rng(1741 + slot * 17 + variant)
    source = Source(name)
    parts = source.parts(name, numbers[variant])
    stem, sf, _, skin = parts["stem"]
    leaf, lf, uv, image = parts["leaf"]
    top = max(stem[:, 1].max(), leaf[:, 1].max())
    # Scale around the observed root rather than the centre of the crown.
    root_points = stem[np.unique(sf)]
    foot = root_points[root_points[:, 1] < top * .035][:, [0, 2]].mean(0)
    aspect = width / max(np.ptp(leaf[:, 0]), np.ptp(leaf[:, 2]))
    if not variant:
        if name in (FIR, PINE, JAC, SHRUB):
            skin = parts.get("limb", parts["stem"])[3]
        if name == "palm" or name == SHRUB:
            skin = Source(FIR).parts(FIR, 0)["limb"][3]
        grain = np.asarray(skin.resize((512, 512)).convert("L")).astype(float)
        grain = np.clip(1 + 1.3 * (grain / max(1, grain.mean()) - 1), .42, 1.8)
        tile = np.clip(grain[..., None] * tone, 0, 255).astype("uint8")
        bark.paste(Image.fromarray(tile), (slot % 3 * 512, slot // 3 * 512))

    def shape(p):
        out = p.copy()
        h = p[:, 1] / top
        out[:, 1] = np.interp(h, [0, .25, .50, .75, 1], [0, *remap, 1])
        out[:, 1] += np.minimum(h, 0)
        xz = p[:, [0, 2]] - foot
        if style == "cypress":
            # Island Tree 02 has a second shoot curling back to the bole.
            # Bring it in along the measured stem, releasing it at the
            # first fork so the two uprights no longer enclose a loop.
            low = (h > .018) & (h < .31)
            ix = np.flatnonzero(low)
            a, b = xz[ix].T / top
            y = h[ix]
            shoot = ix[(b < np.minimum(.022, y * .29 - .044)) &
                       (a - b > .028)]
            keys = [.018, .065, .11, .16, .21, .25, .31]
            xz[shoot, 0] -= top * np.interp(h[shoot], keys,
                                             [0, .042, .056, .061, .056, .014, 0])
            xz[shoot, 1] += top * np.interp(h[shoot], keys,
                                             [0, .050, .075, .096, .119, .114, 0])
        xz *= aspect
        # Preserve the fork of the wide island tree when fitting a tall
        # trunk to it. Scale limbs and sprays in the same frame as the
        # stem, up to the spread of the first scaffold branches. Otherwise
        # the measured base flares abruptly back to the stout original.
        if style == "cypress":
            xz *= np.interp(h, [0, .21, .28, .41, .52, .69],
                            [.21, .21, .26, .44, .79, 1])[:, None]
        elif style == "plane":
            xz *= np.interp(h, [0, .16, .23, .38, .54],
                            [.34, .34, .52, .82, 1])[:, None]
        if variant:
            xz[:, 0] *= -1
            xz[:, 1] *= .84
            xz[:, 0] += .085 * xz[:, 1]
        out[:, [0, 2]] = xz
        out[:, 0] += lean * h * h
        return out

    def fit_stem(v, f):
        if name == SHRUB:
            return
        # Calibrate the scanned stem in horizontal sections. Preserve the
        # surface and flutes, easing back to original geometry at the forks.
        end = .68 if name in (FIR, PINE, "palm") else (.36 if style == "ornamental" else .225)
        heights = np.linspace(.005, end, 75)
        scales, centres = [], []
        triangles = v[f]
        low = triangles[:, :, 1].min(1)
        high = triangles[:, :, 1].max(1)
        for h in heights:
            ring = triangles[(low < h) & (high >= h)]
            edge = ring[:, [[0, 1], [1, 2], [2, 0]]].reshape(-1, 2, 3)
            edge = edge[(edge[:, 0, 1] < h) != (edge[:, 1, 1] < h)]
            if len(edge) < 3:
                scales.append(scales[-1] if scales else 1)
                centres.append(centres[-1] if centres else [0, 0])
                continue
            a, b = edge[:, 0], edge[:, 1]
            t = (h - a[:, 1]) / (b[:, 1] - a[:, 1])
            band = (a + t[:, None] * (b - a))[:, [0, 2]]
            lo, hi = np.percentile(band, [1, 99], axis=0)
            centres.append((lo + hi) / 2)
            taper = max(.62, 1 - .63 * max(0, h - .12))
            flare_end = .014 if style == "redwood" else .021
            if style == "cypress":
                flare_end = .048
            flare = 1 + max(0, flare_end - h) * 22
            scales.append(dbh * taper * flare / max(.001, (hi - lo).mean()))
        y = v[:, 1]
        blend = np.clip((end - y) / (end * .34), 0, 1)
        blend *= blend * (3 - 2 * blend)
        factor = np.interp(y, heights, scales)
        for col, ctr in zip((0, 2), np.array(centres).T):
            axis = np.interp(y, heights, ctr)
            v[:, col] += blend * ((v[:, col] - axis) * (factor - 1) - axis * .86)
        v[y < .003, 1] -= .018

    trunk = shape(stem)
    fit_stem(trunk, sf)
    if variant:
        sf = sf[:, ::-1]
    main = [(trunk, sf)]
    if "limb" in parts:
        v, f, _, _ = parts["limb"]
        main.append((shape(v), f[:, ::-1] if variant else f))

    # Sample triangle centres for clustering, then recover complete sprays.
    ids = np.arange(0, len(lf), max(1, len(lf) // 155000))
    points = shape(leaf[lf[ids]].mean(1))
    # Restore unsampled triangles around the exemplar before projecting it.
    # A regular stride through a conifer otherwise leaves just a few needles.
    centres = np.empty((len(lf), 3), dtype="f")
    for start in range(0, len(lf), 100000):
        chunk = slice(start, start + 100000)
        centres[chunk] = leaf[lf[chunk]].mean(1)
    for level in range(2):
        clusters = groups(points, 9 if level == 0 else 7)
        if not level:
            choices = rng.choice(len(clusters), 4, replace=False)
            for row, k in enumerate(choices):
                selected = ids[clusters[k]]
                sample = centres[selected]
                # Reuse the actual neighbourhood, including the unsampled faces.
                radius = np.maximum(.001, np.ptp(sample, axis=0) * .56)
                nearby = np.all(np.abs(centres - sample.mean(0)) <= radius, axis=1)
                faces = lf[nearby]
                if name == JAC:
                    # Preserve compound leaf shapes by taking complete sprays
                    # from the front half of the cluster.
                    local = (centres[nearby] - sample.mean(0)) / radius
                    front = (local[:, 2] > 0) & ((local * local).sum(1) < .81)
                    faces = faces[front]
                    # Retain the light gaps between individual leaflets.
                    if len(faces) > 950:
                        faces = faces[::len(faces) // 950 + 1]
                if len(faces) < 50:
                    faces = lf[selected]
                im = project(leaf[faces], uv[faces], image, rng)
                leaves.paste(im, (slot * CELL, (variant * 4 + row) * CELL))
            if style == "palm" and variant:
                palm_picture(slot, trunk, sf, shape(leaf), lf)
        crown = cards(points, clusters, slot, style, rng)
        targets = (1120, 1320) if not level else (245, 320)
        wood = [simplify(p, f, targets[i]) for i, (p, f) in enumerate(main)]
        # Normalise each model using the actual exported extent, including
        # its cards. The game can then use measured crown widths directly.
        canopy = crown[0][:, :3]
        sx = width / max(np.ptp(canopy[:, 0]), np.ptp(canopy[:, 2]))
        sy = 1 / canopy[:, 1].max()
        for pos in [canopy, *(part[0] for part in wood)]:
            amount = np.clip((pos[:, 1] - .22) * 4, 0, 1)
            pos[:, [0, 2]] *= (1 + amount * (sx - 1))[:, None]
            pos[:, 1] *= sy
        count = write_mesh(file, wood, crown)
        print(style, variant, level, count, flush=True)
        assert (600 <= count <= 1200) if level else (2500 <= count <= 6000)


# Publish only after all variants have been checked.
with io.BytesIO() as file:
    file.write(b"TRE1")
    for slot, look in enumerate(looks):
        for variant in range(2):
            bake(file, slot, look, variant)
    packed = file.getvalue()
leaves.quantize(colors=224, method=Image.Quantize.FASTOCTREE).save(output / "sprays.png")
bark.save(output / "trunks.jpg", quality=86)
(output / "trees.bin").write_bytes(packed)
