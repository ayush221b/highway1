"""Finish the baked atlas with coastal plants.

Run after atlas.py, or pass its original 4x4 output as argv[1].
The last row is grass and ice plant. The two single blades in row four
become a windswept cypress and a low mat of coastal scrub.
"""
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as nd

output = Path("assets/world/plants.png")
source = Image.open(sys.argv[1] if len(sys.argv) > 1 else output).convert("RGBA")
if source.size != (2048, 2048):
    raise ValueError("Expected the square 4x4 bake from atlas.py")
C = 384
rng = random.Random(3094)
rand = rng.uniform


def baked(i):
    x, y = (i % 4) * 512, (i // 4) * 512
    return source.crop((x, y, x + 512, y + 512))


def scrub():
    mat = Image.new("RGBA", (512, 512))
    for x, y, w in [(76, 274, 187), (276, 301, 210), (172, 203, 276),
                    (135, 356, 181), (354, 375, 231), (244, 379, 211)]:
        plant = baked(rng.randrange(3)).resize((w, int(y * .97)), Image.LANCZOS)
        mat.alpha_composite(plant, (x - w // 2, 512 - y))
    return mat.crop((0, 130, 512, 512))


def cypress():
    # Forked trunk carrying staggered flat sprays cut from the pine canopy.
    im = Image.new("RGBA", (512, 512))
    pen = ImageDraw.Draw(im)

    def branch(points, width):
        for a, b in zip(points, points[1:]):
            pen.line([a, b], (117, 100, 83), int(width))
            pen.line([a, b], (157, 139, 115), int(width * .43))
            width *= .75

    branch([(249, 512), (250, 421), (228, 364), (224, 284),
            (261, 192), (277, 109)], 28)
    for x, y in [(86, 229), (183, 132), (316, 78), (388, 153),
                 (425, 214), (208, 182), (153, 268), (328, 271)]:
        branch([(239, 372), (int(174 + .25*x), y+132),
                (x-24, y+85), (x+10, y+22)], rand(9, 18))
        for _ in range(13):
            top = rng.randint(20, 80)
            sprig = baked(rng.choice((6, 7))).crop((47, top, 472, top+138))
            w = rng.randint(94, 184)
            sprig = sprig.resize((w, rng.randint(57, 100)), Image.LANCZOS)
            im.alpha_composite(sprig, (int(x - w/2 + rand(-34, 34)),
                                       int(y + rand(-45, 16))))
    return im


def clump(kind):
    # Draw at twice the resolution. Back rows are taller and self-shaded.
    im = Image.new("RGBA", (768, 768))
    pen = ImageDraw.Draw(im)
    ice = kind == 3
    # Several fans with their own crowns, gaps and narrow points of contact.
    # On a steep bank a continuous row of stems reads as a straight line.
    fans = ((223, 380, 576), (150, 309, 479, 598), (277, 467), (163, 388, 560))
    for row in range(5):
        for centre in fans[kind]:
            for _ in range(2):
                root = centre + rand(-37, 37)
                base = 692 + row * 14 + rand(-46, 41)
                spread = 1 - ((root - 384) / 463)**2
                height = rand(334, 544) * spread * (1 - row * .094)
                lean = rand(-45, 58) + (root - 384) * .17
                for i in range(14 if ice else 17):
                    x = root + rand(-15, 15)
                    bend = rand(-150, 150)
                    length = height * rand(.54, 1.14) - abs(bend) * .67
                    value = rand(107, 197) + row * 5
                    shade = (int(value), int(value * 1.02), int(value * .83))
                    if ice:
                        end = (x + bend, base - length)
                        pen.line([(x, base), end], shade, 14)
                        pen.line([(x+5, base), end], (95, 106, 81), 5)
                        if i % 4 == 0:
                            pen.line([(end[0]-bend*.18, end[1]+length*.18), end],
                                     (202, 99, 65), 9)
                        continue
                    width = rand(2, 6.5)
                    points = [(x + (lean+bend)*t, base - length*t*(1.49-.49*t))
                              for t in (0, .25, .5, .75, 1)]
                    pen.polygon(points + [(a + width * i/4, b)
                                          for i, (a, b) in enumerate(points[::-1])], shade)
                    if i == 0 and kind != 1:
                        tip = (x + lean*1.5, max(19, base - length*1.29))
                        pen.line([(x, base), tip], (193, 175, 134), 3)
                        for j in range(9):
                            a, b = tip[0] - lean * .01*j, tip[1] + j*6
                            pen.line([(a, b), (a + (-1)**j * (j+2), b-13)],
                                     (225, 209, 168), 4 if kind == 0 else 7)
    return im.crop(im.getbbox())


def cell(im):
    im = im.resize((C-16, C-9), Image.LANCZOS)
    pixels = np.asarray(im)
    # Expand edge colour into transparent pixels so mipmaps retain fine twigs.
    indices = nd.distance_transform_edt(pixels[..., 3] <= 85, return_distances=False,
                                        return_indices=True)
    rgba = np.array(pixels[tuple(indices)])
    rgba[..., 3] = pixels[..., 3]
    return Image.fromarray(rgba)


atlas = Image.new("RGBA", (4*C, 5*C))
for index in range(20):
    if index < 16:
        plant = {12: cypress, 13: scrub}.get(index, lambda: baked(index))()
    else:
        plant = clump(index-16)
    atlas.paste(cell(plant), ((index % 4)*C + 8, (index // 4)*C + 9))
atlas.save(output)
