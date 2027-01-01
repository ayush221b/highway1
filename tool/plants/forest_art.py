"""Draws the bark and the needle sprays of the redwoods at High from nothing.
usage: forest_art.py OUT_DIR [bark] [spray] [floor] [distant]     (numpy, scipy, Pillow)

bark.jpg   a piece of trunk that repeats both ways: red how far a ridge stands
           out, green how light its fibres are, blue where moss would hold.
spray.webp two whole branches side by side, root at the bottom, tip at the top,
           and beside them a frond of sword fern.
floor.webp two sheets that repeat, each in a frame of its own other side: what
           lies under the trees (dead sprigs, twigs, cones, stones; 3 m), and a
           carpet of redwood sorrel (3.4 m).
distant.webp the four kinds of tree as seen from far away, from the meshes that
           tool/plants/redwoods.dart writes to MESHES (default /tmp/redwoods.bin).
"""
import os
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import gaussian_filter, map_coordinates

out = Path(sys.argv[1])
wanted = sys.argv[2:] or ["bark", "spray", "floor"]


def noise(rng, h, w, sy, sx, octaves=4):
    """Soft noise that repeats, sx and sy pixels to a lump."""
    total, size = np.zeros((h, w)), 1.0
    for _ in range(octaves):
        n = gaussian_filter(rng.standard_normal((h, w)), (sy, sx), mode="wrap")
        total += size * n / n.std()
        size *= .55
        sy, sx = max(.6, sy / 2), max(.6, sx / 2)
    return total / total.std()


def bark():
    rng = np.random.default_rng(11)
    n = 1024
    y, x = np.mgrid[0:n, 0:n] / n
    warp = .006 * noise(rng, n, n, 120, 30) + .0030 * noise(rng, n, n, 40, 10)
    u = (x + warp) % 1
    height = np.zeros((n, n))
    tone = np.zeros((n, n))
    ridges = 15
    for k in range(ridges):
        a, b, c = rng.uniform(0, 2 * np.pi, 3)
        middle = (k + .5 + rng.uniform(-.12, .12)) / ridges + .015 * np.sin(2 * np.pi * y + a) \
            + .007 * np.sin(4 * np.pi * y + b) + .003 * np.sin(10 * np.pi * y + c)
        width = .0385 + .0065 * np.sin(2 * np.pi * y + c) + .005 * np.sin(6 * np.pi * y + a)
        across = np.abs((u - middle + .5) % 1 - .5) / width
        top = np.clip(1 - across ** 2.0, 0, 1) ** .75 * rng.uniform(.74, 1)
        tone = np.where(top > height, rng.uniform(-.5, .5), tone)
        height = np.maximum(height, top)
    # Long fibres, and the plates that a ridge breaks into.
    fibre = noise(rng, n, n, 60, 1.5, 3)
    fine = noise(rng, n, n, 14, .8, 2)
    broken = noise(rng, n, n, 26, 12, 3)
    height = height * (.86 + .10 * np.clip(broken, -1.5, 1.5)) + .055 * fibre + .03 * fine
    crack = np.clip(1.25 - np.abs(noise(rng, n, n, 12, 26, 2)) * 9, 0, 1) * np.clip(noise(rng, n, n, 70, 40, 2) - .4, 0, 1)
    height -= .16 * crack
    height = np.clip((height - np.percentile(height, .5)) / np.ptp(np.percentile(height, [.5, 99.7])), 0, 1)
    light = np.clip(.5 + .13 * fibre + .10 * fine + .20 * tone + .08 * broken, 0, 1)
    moss = np.clip(.5 + .24 * noise(rng, n, n, 34, 26, 5), 0, 1)
    im = Image.fromarray((np.dstack((height, light, moss)) * 255).astype("uint8"))
    im.save(out / "bark.jpg", quality=80, subsampling=0, optimize=True)


def spray(rng, w, h, s):
    """One branch of w by h pixels, drawn s times as large."""
    im = Image.new("RGBA", (w * s, h * s), (58, 66, 30, 0))
    pen = ImageDraw.Draw(im)
    line = lambda a, b, tint, wide: pen.line(
        [tuple(a * s), tuple(b * s)], fill=(*np.clip(tint, 0, 255).astype(int), 255), width=max(1, round(wide * s)))
    old, young = np.array([54., 74., 34.]), np.array([112., 134., 58.])
    wood = np.array([92., 66., 44.])

    def twig(start, way, length, wide, age, bend):
        """A shoot with needles in two flat rows."""
        p, step, travelled = start.copy(), 1.7, 0.
        reach = rng.uniform(.85, 1.15)
        while travelled < length:
            f = travelled / length
            way = way + bend * step
            way /= np.linalg.norm(way)
            q = p + way * step
            side = np.array([-way[1], way[0]])
            long = wide * reach * min(1, .45 + 3 * f) * (1 - .72 * f ** 2.2) * rng.uniform(.7, 1.15)
            tint = old + (young - old) * np.clip(age * .55 + .55 * f ** 1.6 + rng.normal(0, .13), 0, 1.1)
            for e in (-1, 1):
                if rng.random() < .07:
                    continue
                tip = p + side * e * long * .84 + way * long * .60
                line(p, tip, tint * (1.07 if e > 0 else .90), 1.05)
            if f < .75:
                line(p, q, wood * .8, .9)
            p, travelled = q, travelled + step
        return p

    # The stem wanders a little and thins to the tip.
    n = 200
    f = np.linspace(0, 1, n)
    sway = w * (.035 * np.sin(2.2 * np.pi * f + rng.uniform(0, 6)) * f + rng.uniform(-.03, .03) * f)
    stem = np.column_stack((w / 2 + sway, h * (.995 - .955 * f)))
    count = 16
    for i in range(count * 2):
        at = .055 + .90 * ((i + rng.uniform(-.35, .35)) / (count * 2))
        k = int(np.clip(at, 0, .985) * (n - 1))
        e = 1 if i % 2 else -1
        full = np.clip(at / .20, .42, 1) * (1 - np.clip((at - .42) / .60, 0, 1) ** 1.35)
        length = (w * .47) * full * rng.uniform(.62, 1.10) + 10
        if rng.random() < .08:
            length *= .45
        angle = np.deg2rad(rng.uniform(48, 66)) * (1 - .28 * at)
        way = np.array([e * np.sin(angle), -np.cos(angle)])
        bend = np.array([-e * rng.uniform(-.0010, .0034), rng.uniform(-.0040, .0020)])
        origin = stem[k]
        # Side shoots first, so the main one lies over them. They sit on the
        # same curve the main one takes.
        path, turned, steps = [origin.copy()], way.copy(), int(length / 1.7)
        ways = [way.copy()]
        for _ in range(steps):
            turned = turned + bend * 1.7
            turned /= np.linalg.norm(turned)
            path.append(path[-1] + turned * 1.7)
            ways.append(turned.copy())
        shoots = int(length / 20)
        for j in range(shoots):
            t = (j + .9 + rng.uniform(-.3, .3)) / (shoots + 1)
            at_step = int(t * steps * .93)
            fork = np.deg2rad(rng.uniform(32, 54)) * (1 if j % 2 else -1)
            turn = np.array([[np.cos(fork), -np.sin(fork)], [np.sin(fork), np.cos(fork)]])
            out_way = turn @ ways[at_step]
            twig(path[at_step], out_way, length * rng.uniform(.14, .30) * (1.15 - t) + 7, 8.6,
                 .20 + .4 * at + rng.uniform(-.1, .25), bend + (ways[at_step] - out_way) * .010)
        twig(origin, way, length * .97, 10.5, .15 + .5 * at, bend)
    for k in range(n - 1):
        line(stem[k], stem[k + 1], wood * (1 - .25 * f[k]), 4.2 * (1 - f[k]) ** .8 + .8)
    twig(stem[-8], np.array([0, -1.]), h * .035, 6, .8, np.zeros(2))
    return shrink(im, w, h, s)


def shrink(im, w, h, s):
    a = np.asarray(im).astype(float)
    a = a.reshape(h, s, w, s, 4)
    alpha = a[..., 3].mean((1, 3))
    rgb = (a[..., :3] * a[..., 3:]).sum((1, 3)) / np.maximum(1, a[..., 3:].sum((1, 3)))
    # Spread the colour into the gaps, or small pictures get dark outlines.
    solid = (alpha > 8)[..., None]
    for r in (1.2, 3, 8, 24):
        blur = gaussian_filter(rgb * solid, (r, r, 0)) / np.maximum(1e-3, gaussian_filter(solid * 1., (r, r, 0)))
        rgb = np.where(solid, rgb, blur)
        solid = solid | (gaussian_filter(solid * 1., (r, r, 0)) > .02)
    return np.dstack((rgb, alpha))


def frond(rng, w, h, s):
    """Sword fern: one stem, and leaflets like short swords down both sides."""
    im = Image.new("RGBA", (w * s, h * s), (44, 66, 24, 0))
    pen = ImageDraw.Draw(im)
    count = 30
    for i in range(count * 2):
        f = (i + rng.uniform(-.25, .25)) / (count * 2)
        at = np.array([w / 2, h * (.93 - .90 * f)])
        e = 1 if i % 2 else -1
        long = w * .47 * min(1, .62 + 2.4 * f) * (1 - np.clip((f - .35) / .67, 0, 1) ** 1.7) * rng.uniform(.88, 1.05) + 3
        if rng.random() < .03:
            continue
        lean = np.deg2rad(rng.uniform(4, 16) + 26 * f)
        d = np.array([e * np.cos(lean), -np.sin(lean)])
        n = np.array([-d[1], d[0]]) * (1 if e > 0 else -1)
        wide = h * .90 / count * .36 * (1 - .35 * f)
        shape = [(0, -.5), (.08, -1.0), (.5, -.86), (.86, -.42), (1, .1), (.8, .45), (.4, .8), (.1, .9), (0, .5)]
        tint = np.array([58., 92., 32.]) * rng.uniform(.80, 1.15) + np.array([26., 22., 6.]) * f
        pts = [tuple((at + d * long * x + n * wide * y) * s) for x, y in shape]
        pen.polygon(pts, fill=(*tint.clip(0, 255).astype(int), 255))
        half = [tuple((at + d * long * x + n * wide * y) * s) for x, y in [(0, 0), *shape[4:]]]
        pen.polygon(half, fill=(*(tint * .78).clip(0, 255).astype(int), 255))
        pen.line([tuple(at * s), tuple((at + d * long * .9) * s)], fill=(*(tint * 1.28).clip(0, 255).astype(int), 255), width=s // 2)
    pen.line([(w * s / 2, h * s), (w * s / 2, h * s * .05)], fill=(98, 92, 48, 255), width=int(4.4 * s))
    return shrink(im, w, h, s)


def sprays():
    rng = np.random.default_rng(5)
    a = [spray(rng, 512, 1024, 3) for _ in range(2)]
    a = np.concatenate([*a, frond(rng, 256, 1024, 3)], 1)
    im = Image.fromarray(np.clip(a, 0, 255).astype("uint8"))
    im.save(out / "spray.webp", quality=72, alpha_quality=80, method=6, exact=True)


class Wrapped:
    """Draws on a sheet whose edges meet, every thing with a shadow under it."""

    def __init__(self, n, s, ground):
        self.n, self.s = n, s
        self.im = Image.fromarray(ground.clip(0, 255).astype("uint8")).resize((n * s, n * s))
        self.pen = ImageDraw.Draw(self.im, "RGBA")

    def _places(self, pts):
        a = np.asarray(pts, float)
        for dx in (-self.n, 0, self.n):
            for dy in (-self.n, 0, self.n):
                b = a + (dx, dy)
                if (b.max(0) > -4).all() and (b.min(0) < self.n + 4).all():
                    yield b * self.s

    def line(self, pts, tint, wide, shade=70):
        for b in self._places(pts):
            if shade:
                self.pen.line([tuple(q) for q in b + 1.1 * self.s], fill=(12, 8, 6, shade), width=max(1, round((wide + 1) * self.s)))
            self.pen.line([tuple(q) for q in b], fill=(*np.clip(tint, 0, 255).astype(int), 255), width=max(1, round(wide * self.s)))

    def shape(self, pts, tint, shade=110, drop=1.6):
        for b in self._places(pts):
            if shade:
                self.pen.polygon([tuple(q) for q in b + drop * self.s], fill=(10, 8, 5, shade))
            self.pen.polygon([tuple(q) for q in b], fill=(*np.clip(tint, 0, 255).astype(int), 255))

    def sheet(self, repeat=1):
        """960 pixels of picture and 32 of its other side all round."""
        a = np.asarray(self.im.resize((960 // repeat,) * 2, Image.Resampling.LANCZOS))
        return np.pad(np.tile(a, (repeat, repeat, 1)), ((32, 32), (32, 32), (0, 0)), mode="wrap")


def litter():
    rng = np.random.default_rng(23)
    n = 1024
    soil = np.array([50., 34., 24.]) * (1 + .22 * noise(rng, n, n, 40, 40)[..., None] + .10 * noise(rng, n, n, 3, 3)[..., None])
    sheet = Wrapped(n, 2, soil)
    browns = np.array([[122, 72, 42], [150, 98, 58], [98, 58, 36], [172, 128, 84], [88, 64, 48], [134, 82, 44]], float)
    where = lambda: rng.uniform(0, n, 2)
    way = lambda: (lambda a: np.array([np.cos(a), np.sin(a)]))(rng.uniform(0, 2 * np.pi))

    def needles(count):
        for _ in range(count):
            p, d = where(), way()
            sheet.line([p, p + d * rng.uniform(4, 8)], browns[rng.integers(6)] * rng.uniform(.55, 1.1), .9, 0)

    def sprig():
        p, d = where(), way()
        tint = browns[rng.integers(6)] * rng.uniform(.6, 1.12)
        long, bend = rng.uniform(16, 44), rng.uniform(-.03, .03)
        path = [p]
        for k in range(int(long / 2.4)):
            d = np.array([d[0] - bend * d[1], d[1] + bend * d[0]])
            path.append(path[-1] + d * 2.4)
        sheet.line(path, tint * .7, 1.3)
        for k, q in enumerate(path):
            f = k / len(path)
            e = np.array([-d[1], d[0]])
            wide = 6.2 * (1 - .55 * f)
            for side in (-1, 1):
                if rng.random() > .12:
                    sheet.line([q, q + (side * e * .82 + d * .5) * wide * rng.uniform(.75, 1.1)], tint * rng.uniform(.82, 1.16), 1.05, 0)

    needles(7000)
    for _ in range(90):
        p, r = where(), rng.uniform(3, 9)
        a = np.sort(rng.uniform(0, 2 * np.pi, 8))
        ring = np.column_stack((np.cos(a) * r * rng.uniform(.8, 1.3), np.sin(a) * r)) + p
        grey = np.array([112., 106., 98.]) * rng.uniform(.6, 1.05)
        sheet.shape(ring, grey)
        sheet.shape((ring - p) * .62 + p - r * .16, grey * 1.18, 0)
    for _ in range(2300):
        sprig()
    needles(5000)
    for _ in range(170):
        p, d = where(), way()
        pts = [p]
        for _ in range(rng.integers(3, 9)):
            d = d + rng.normal(0, .16, 2)
            d /= np.linalg.norm(d)
            pts.append(pts[-1] + d * rng.uniform(7, 14))
        wide = rng.uniform(1.2, 3.4)
        tint = np.array([104., 86., 70.]) * rng.uniform(.6, 1.15)
        sheet.line(pts, tint, wide, 120)
        sheet.line(np.array(pts) - wide * .22, tint * 1.3, wide * .35, 0)
    for _ in range(34):
        p, a = where(), rng.uniform(0, np.pi)
        t = np.linspace(0, 2 * np.pi, 12)
        turn = np.array([[np.cos(a), -np.sin(a)], [np.sin(a), np.cos(a)]])
        ring = np.column_stack((np.cos(t) * 5.4, np.sin(t) * 3.9)) @ turn.T
        sheet.shape(ring + p, np.array([92., 60., 38.]), 150)
        for k in range(9):
            q = (rng.uniform(-3.6, 3.6), rng.uniform(-2.4, 2.4)) @ turn.T
            sheet.shape(np.array([(-1, 0), (0, -.8), (1, 0), (0, .8)]) @ turn.T + p + q, np.array([138., 98., 62.]) * rng.uniform(.8, 1.1), 0)
    for _ in range(500):
        sprig()
    return sheet.sheet()


def sorrel():
    rng = np.random.default_rng(29)
    n = 512
    sheet = Wrapped(n, 3, np.full((n, n, 3), (24., 28., 14.)))
    for layer in range(5):
        for _ in range(230):
            p, a = rng.uniform(0, n, 2), rng.uniform(0, 2 * np.pi)
            r = rng.uniform(8, 13.5) * (.8 + .06 * layer)
            green = np.array([50., 82., 26.]) * (.42 + .165 * layer) * rng.uniform(.82, 1.18) + (rng.uniform(-3, 16), 0, 0)
            for k in range(3):
                b = a + k * 2 * np.pi / 3
                d, e = np.array([np.cos(b), np.sin(b)]), np.array([-np.sin(b), np.cos(b)])
                heart = [(0, 0), (.45, .52), (.86, .60), (1.0, .34), (.86, 0), (1.0, -.34), (.86, -.60), (.45, -.52)]
                pts = np.array([p + r * (x * d + y * e) for x, y in heart])
                sheet.shape(pts, green * (1 + .10 * np.cos(b - .8)), 130, 1.8)
                sheet.line([p, p + d * r * .82], green * .72, .7, 0)
                sheet.shape(np.array([p + r * (x * d + y * e) for x, y in heart[:5]]), green * 1.10 * (1 + .10 * np.cos(b - .8)), 0)
    return sheet.sheet(2)


def distant():
    data = open(os.environ.get("MESHES", "/tmp/redwoods.bin"), "rb").read()
    leaf = np.asarray(Image.open(out / "spray.webp").convert("RGBA")).astype(float) / 255
    leaf[..., :3] **= 2.2
    grain = np.asarray(Image.open(out / "bark.jpg")).astype(float) / 255
    at, sheets = 0, []
    W, H, S = 256, 1024, 2
    w, h = W * S, H * S
    for kind in range(4):
        n, k = np.frombuffer(data, "<u4", 2, at)
        at += 8
        parts = []
        for size in (3, 3, 2, 2):
            parts.append(np.frombuffer(data, "<f4", n * size, at).reshape(n, size).astype(float))
            at += n * size * 4
        faces = np.frombuffer(data, "<u4", k, at).reshape(-1, 3)
        at += k * 4
        p, nor, uv, meta = parts
        p = p.copy()
        trunk = meta[:, 0] < .5
        p[trunk, 0] /= .265
        p[trunk, 2] /= .265
        sx = (p[:, 0] / .56 + 1) / 2 * w
        sy = (1 - (p[:, 1] + .01) / 1.02) * h
        colour, near = np.zeros((h, w, 4)), np.full((h, w), -9.)
        for a, b, c in faces:
            x0, x1 = int(max(0, min(sx[a], sx[b], sx[c]))), int(min(w - 1, max(sx[a], sx[b], sx[c]) + 1))
            y0, y1 = int(max(0, min(sy[a], sy[b], sy[c]))), int(min(h - 1, max(sy[a], sy[b], sy[c]) + 1))
            area = (sx[b] - sx[a]) * (sy[c] - sy[a]) - (sx[c] - sx[a]) * (sy[b] - sy[a])
            if x1 <= x0 or y1 <= y0 or abs(area) < 1e-6:
                continue
            yy, xx = np.mgrid[y0:y1 + 1, x0:x1 + 1] + .5
            u = ((sx[b] - xx) * (sy[c] - yy) - (sx[c] - xx) * (sy[b] - yy)) / area
            v = ((sx[c] - xx) * (sy[a] - yy) - (sx[a] - xx) * (sy[c] - yy)) / area
            t = 1 - u - v
            inside = (u >= 0) & (v >= 0) & (t >= 0)
            if not inside.any():
                continue
            mix = lambda f: u[inside, None] * f[a] + v[inside, None] * f[b] + t[inside, None] * f[c]
            z = mix(p[:, 2:3])[:, 0]
            tex, open_ = mix(uv), mix(meta[:, 1:2])[:, 0]
            light = np.abs(nor[[a, b, c], 1]).mean() * .35 + .75
            if meta[a, 0] == 1:
                s = leaf[(tex[:, 1] * 1023).astype(int).clip(0, 1023), (tex[:, 0] * 1279).astype(int).clip(0, 1279)]
                rgb = s[:, :3] * (np.array([.62, .70, .80]) + np.outer(open_ ** 2, [.60, .42, .06])) * ((.25 + .75 * open_) * light)[:, None]
                solid = s[:, 3] > .38
            else:
                g = grain[(tex[:, 1] * 9000).astype(int) % 1024, (tex[:, 0] * 4096).astype(int) % 1024]
                rgb = np.array([.150, .098, .072]) * (.35 + .9 * g[:, :1])
                solid = np.ones(len(z), bool)
            yi, xi = yy[inside].astype(int), xx[inside].astype(int)
            win = solid & (z > near[yi, xi])
            near[yi[win], xi[win]] = z[win]
            colour[yi[win], xi[win], :3] = rgb[win]
            colour[yi[win], xi[win], 3] = 1
        c = colour.reshape(H, S, W, S, 4)
        alpha = c[..., 3].mean((1, 3))
        rgb = c[..., :3].sum((1, 3)) / np.maximum(1, c[..., 3].sum((1, 3)))[..., None]
        solid = (alpha > .1)[..., None]
        for r in (1.2, 4, 14):
            blur = gaussian_filter(rgb * solid, (r, r, 0)) / np.maximum(1e-3, gaussian_filter(solid * 1., (r, r, 0)))
            rgb = np.where(solid, rgb, blur)
            solid = solid | (gaussian_filter(solid * 1., (r, r, 0)) > .02)
        sheets.append(np.dstack((rgb.clip(0, 1) ** (1 / 2.2), alpha)))
    im = Image.fromarray((np.concatenate(sheets, 1) * 255).clip(0, 255).astype("uint8"))
    im.save(out / "distant.webp", quality=74, alpha_quality=85, method=6, exact=True)


if "bark" in wanted:
    bark()
if "spray" in wanted:
    sprays()
if "floor" in wanted:
    Image.fromarray(np.concatenate((litter(), sorrel()), 1)).save(out / "floor.webp", quality=62, method=6)
if "distant" in wanted:
    distant()
for f in sorted(out.iterdir()):
    print(f.name, f.stat().st_size)
