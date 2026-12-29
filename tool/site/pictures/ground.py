"""The terrain picture for the blog: a flat grid, a real square of heights, and the grid lifted by it. usage: ground.py <route folder> <square> <Overpass.ttf> <out.webp>"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFont
R, name, face, out = Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]; K = 2; W, H = 1600, 620
h = np.fromfile(R/'n'/f'{name}.h', '<u2').reshape(513, 513)*.025-60; photo = np.asarray(Image.open(R/'n'/f'{name}.jpg').convert('RGB').resize((512, 512), Image.LANCZOS)).astype(float)
im = Image.new('RGB', (W*K, H*K), (24, 34, 38)); d = ImageDraw.Draw(im); n = 48; g = np.linspace(0, 512, n+1).round().astype(int); z = h[np.ix_(g, g)]; z = np.maximum(z, 0)
def font(s, w=600): f = ImageFont.truetype(face, s*K); f.set_variation_by_axes([w]); return f
def corner(i, j, up, cx, cy, s=235): # seen from the sea, a little above
    u, v = i/n-.5, j/n-.5; a = np.radians(38); x, y = u*np.cos(a)-v*np.sin(a), u*np.sin(a)+v*np.cos(a); return ((cx+x*s*1.25)*K, (cy+y*s*.62-up)*K)
def sheet(cx, cy, lift, paint):
    top = z.max(); N = np.stack(np.gradient(z, 512/n*2), -1)
    for j in range(n):
        for i in range(n):
            q = [corner(i, j, z[j, i]*lift, cx, cy), corner(i+1, j, z[j, i+1]*lift, cx, cy), corner(i+1, j+1, z[j+1, i+1]*lift, cx, cy), corner(i, j+1, z[j+1, i]*lift, cx, cy)]
            if paint:
                c = photo[g[j]:g[j+1], g[i]:g[i+1]].mean((0, 1)); s = np.clip(1.15-.55*N[j, i, 1]-.35*N[j, i, 0], .45, 1.6); c = np.array([38, 92, 112.]) if z[j:j+2, i:i+2].max() <= .01 else (c.mean()+(c-c.mean())*1.35)*s*.84; c = tuple(int(v) for v in np.clip(c, 0, 255)); d.polygon(q, fill=c, outline=tuple(int(v*.82) for v in c))
            else: d.polygon(q, fill=(38, 52, 57), outline=(132, 162, 168))
sheet(270, 270, 0, False); sheet(1330, 300, .34, True)
tex = Image.fromarray(np.uint8(255*np.clip(np.maximum(h, 0)/h.max(), 0, 1)**.8)).resize((330*K, 330*K), Image.LANCZOS); im.paste(tex.convert('RGB'), (635*K, 110*K))
for x, a, b in ((270, 'One flat grid', 'the same for every square'), (800, 'A picture of heights', 'white is high, black is the sea'), (1330, 'The coast', 'lifted by the vertex shader')): d.text((x*K, 520*K), a, font=font(34, 700), fill=(250, 251, 246), anchor='ms'); d.text((x*K, 560*K), b, font=font(24, 500), fill=(178, 196, 200), anchor='ms')
for x, s in ((545, '+'), (1052, '=')): d.text((x*K, 290*K), s, font=font(64, 700), fill=(250, 251, 246), anchor='mm')
im.resize((W, H), Image.LANCZOS).save(out, quality=90, method=6); print(h.min().round(), h.max().round())
