"""Paints the number plate and a door by the sea. usage: python3 tool/cars/plate.py <folder with the two fonts>

Needs Pillow and NumPy, and from github.com/google/fonts: Yellowtail-Regular.ttf (Apache 2.0)
and LibreCaslonText[wght].ttf (OFL 1.1). Only the pictures are shipped, not the fonts."""
import glob, math, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

root = Path(__file__).resolve().parents[2]
fonts = Path(sys.argv[1])
script = str(next(fonts.glob('Yellowtail*')))
caslon = str(next(fonts.glob('LibreCaslon*')))
plain = str(root / 'assets/fonts/Overpass.ttf')


def sans(size, weight=800):
    f = ImageFont.truetype(plain, size)
    f.set_variation_by_axes([weight])
    return f


def serif(size):
    f = ImageFont.truetype(caslon, size)
    f.set_variation_by_axes([700])
    return f


def text(size, words, font, wide=1.0, gap=0):
    """A mask of [words], letters [gap] apart, squeezed to [wide]."""
    boxes = [font.getbbox(c) for c in words]
    span = sum(font.getlength(c) for c in words) + gap * (len(words) - 1)
    top, low = min(b[1] for b in boxes), max(b[3] for b in boxes)
    m = Image.new('L', (int(span) + 40, low - top + 40), 0)
    d, x = ImageDraw.Draw(m), 20
    for c in words:
        d.text((x, 20 - top), c, 255, font)
        x += font.getlength(c) + gap
    m = m.crop(m.getbbox())
    high = size
    return m.resize((max(1, int(m.width * high / m.height * wide)), high), Image.LANCZOS)


def normals(height, strength):
    """Tangent-space normals, y up, from heights 0..1."""
    h = np.asarray(height, np.float32) / 255 * strength
    x = np.roll(h, 1, 1) - np.roll(h, -1, 1)
    y = np.roll(h, -1, 0) - np.roll(h, 1, 0)
    l = np.sqrt(x * x + y * y + 1)
    n = np.stack([x / l, y / l, 1 / l], -1)
    return Image.fromarray(((n * .5 + .5) * 255).round().astype(np.uint8))


def plate():
    w, h, ss = 1024, 512, 2
    W, H = w * ss, h * ss
    p = Image.new('RGB', (W, H), (236, 238, 236))
    high = Image.new('L', (W, H), 90)
    d, e = ImageDraw.Draw(p), ImageDraw.Draw(high)
    # Pressed rim, and four bolt slots.
    e.rounded_rectangle((14, 14, W - 14, H - 14), 70, outline=170, width=16)
    for x in (.17, .83):
        for y in (.075, .925):
            box = (W * x - 46, H * y - 15, W * x + 46, H * y + 15)
            d.rounded_rectangle(box, 15, fill=(52, 54, 56))
            c = (W * x - 24, H * y - 24, W * x + 24, H * y + 24)
            d.ellipse(c, fill=(126, 129, 131))
            e.ellipse(c, fill=200)
            d.line((W * x - 15, H * y, W * x + 15, H * y), (70, 72, 74), 6)

    def put(mask, x, y, colour, lift=0):
        at = (int(x - mask.width / 2), int(y - mask.height / 2))
        p.paste(colour, at, mask)
        if lift:
            high.paste(lift, at, mask)

    put(text(230, 'California', ImageFont.truetype(script, 400)), W / 2, H * .185, (187, 32, 43))
    number = text(500, 'SUR221B', sans(700, 620), gap=70)
    put(number.resize((int(W * .875), 500), Image.LANCZOS), W / 2, H * .61, (24, 40, 104), 235)
    for x, colour, words in ((.075, (236, 214, 64), 'JAN'), (.925, (222, 92, 40), '54')):
        box = (W * x - 92, H * .17 - 62, W * x + 92, H * .17 + 62)
        d.rounded_rectangle(box, 12, fill=colour)
        put(text(58, words, sans(120, 800), wide=.8, gap=6), W * x, H * .17, (28, 28, 30))
    # A little road dust along the bottom.
    dust = np.linspace(0, 1, H)[:, None] ** 3 * .10 + np.random.default_rng(1).random((H, W)) * .02
    a = np.asarray(p, np.float32)
    a = a * (1 - dust[..., None]) + np.array([142, 124, 100]) * dust[..., None]
    p = Image.fromarray(a.clip(0, 255).astype(np.uint8)).resize((w, h), Image.LANCZOS)
    p.save(root / 'assets/world/cars/plate.png', optimize=True)
    high = high.filter(ImageFilter.GaussianBlur(5)).resize((w, h), Image.LANCZOS)
    normals(high, 9).save(root / 'assets/world/cars/plate_nor.png', optimize=True)


def door():
    # 2.2 m wide, 3.4 m tall, seen from the front: 480 pixels to a metre.
    k, wide, tall = 480, 2.2, 3.4
    W, H = int(wide * k), int(tall * k)
    p = Image.new('RGB', (W, H), (214, 209, 198))
    high = Image.new('L', (W, H), 128)
    d, e = ImageDraw.Draw(p), ImageDraw.Draw(high)
    X = lambda x: (x + wide / 2) * k
    Y = lambda y: H - y * k

    def box(x0, y0, x1, y1, colour, lift):
        r = (X(x0), Y(y1), X(x1), Y(y0))
        d.rectangle(r, fill=colour)
        e.rectangle(r, fill=lift)

    white, stone, black, brass = (222, 218, 208), (150, 146, 138), (17, 18, 20), (196, 150, 62)
    box(-1.1, 0, 1.1, .16, stone, 120)
    box(-.9, .16, .9, .32, (163, 159, 151), 130)
    for s in (-1, 1):
        box(s * .78 - .13, .32, s * .78 + .13, 2.98, white, 150)
        for i in range(5):
            x = s * .78 + (i - 2) * .043
            box(x - .010, .62, x + .010, 2.68, (190, 186, 176), 104)
        box(s * .78 - .16, .32, s * .78 + .16, .56, white, 178)
        box(s * .78 - .16, 2.76, s * .78 + .16, 2.98, white, 178)
    box(-1.1, 2.98, 1.1, 3.16, white, 160)
    box(-1.1, 3.16, 1.1, 3.26, white, 190)
    box(-1.1, 3.26, 1.1, 3.4, white, 215)
    # The leaf and its six panels.
    box(-.60, .32, .60, 2.34, (202, 198, 188), 118)
    box(-.52, .32, .52, 2.30, black, 100)
    for y0, y1 in ((.48, 1.02), (1.34, 1.80), (1.98, 2.20)):
        for s in (-1, 1):
            box(s * .25 - .18, y0, s * .25 + .18, y1, (11, 12, 13), 70)
            box(s * .25 - .15, y0 + .03, s * .25 + .15, y1 - .03, (24, 25, 28), 112)
    # Fanlight with a lamp on inside.
    c, r = (0, 2.36), .54
    d.pieslice((X(-r), Y(c[1] + r), X(r), Y(c[1] - r)), 180, 360, fill=(255, 214, 138))
    for a in range(0, 181, 30):
        x, y = math.cos(math.radians(a)) * r, math.sin(math.radians(a)) * r
        d.line((X(0), Y(c[1]), X(x), Y(c[1] + y)), white, 15)
    for q in (.19, r):
        d.arc((X(-q), Y(c[1] + q), X(q), Y(c[1] - q)), 180, 360, white, 17)
    box(-.60, 2.30, .60, 2.38, white, 170)

    def brassy(mask, x, y):
        at = (int(X(x) - mask.width / 2), int(Y(y) - mask.height / 2))
        p.paste(brass, at, mask)
        high.paste(210, at, mask)

    brassy(text(int(.115 * k), '221', serif(300), gap=16), -.045, 1.885)
    brassy(text(int(.115 * k), 'B', serif(300)), .155, 1.885)
    for q, colour, lift in ((.052, brass, 220), (.030, black, 100)):
        o = (X(-q), Y(1.60 + q), X(q), Y(1.60 - q))
        d.ellipse(o, fill=colour)
        e.ellipse(o, fill=lift)
    d.ellipse((X(-.024), Y(1.685), X(.024), Y(1.637)), fill=brass)
    box(-.13, 1.15, .13, 1.21, brass, 200)
    box(-.105, 1.172, .105, 1.188, (92, 68, 26), 150)
    d.ellipse((X(.41), Y(1.24), X(.47), Y(1.18)), fill=brass)
    e.ellipse((X(.41), Y(1.24), X(.47), Y(1.18)), fill=230)
    grain = np.random.default_rng(2).normal(0, 3.2, (H // 3 + 1, W // 3 + 1))
    grain = np.asarray(Image.fromarray(grain.astype(np.float32)).resize((W, H), Image.BILINEAR))
    a = np.asarray(p, np.float32) + grain[..., None]
    # Salt air has been at the paint near the ground.
    y = np.linspace(tall, 0, H)[:, None]
    a *= 1 - .22 * np.clip(1 - y / .7, 0, 1)[..., None] ** 2
    Image.fromarray(a.clip(0, 255).astype(np.uint8)).save(root / 'assets/world/secret/door.jpg', quality=88)
    normals(high.filter(ImageFilter.GaussianBlur(2.2)), 5).save(root / 'assets/world/secret/door_nor.png', optimize=True)
    glow = Image.new('L', (W, H), 0)
    g = ImageDraw.Draw(glow)
    g.pieslice((X(-r), Y(c[1] + r), X(r), Y(c[1] - r)), 180, 360, fill=255)
    lit = np.asarray(p, np.float32) * (np.asarray(glow, np.float32)[..., None] / 255)
    lit[lit.sum(-1) > 640] = 0
    Image.fromarray(lit.clip(0, 255).astype(np.uint8)).resize((W // 2, H // 2)).save(root / 'assets/world/secret/door_lit.png', optimize=True)


plate()
door()
