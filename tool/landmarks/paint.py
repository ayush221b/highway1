"""Bake opaque colour and nocturnal emission sheets with gutters for mipmaps."""
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFont

palette = """
c74427 923022 e06039 792f27 8b4734 a74734 c6302e ff2916
b5b0a6 a69a86 706d69 494c50 383b3c 1e2529 eae9e2 ffa349
e0cfb7 e4d6b9 d8c4a3 dfbe89 b99557 9e7741 976846 584432
354a55 688297 8ca9b6 89aea7 2b4258 5d6670 5b6c70 fff6cb
786557 9a7654 8b894b e8f8f8 776659 a99e92 384b34 607449
9e9c94 738ea0 bbb9b1 c09e86 e0d4c2 d4c7b1 b33921 c64928
e2b443 307c77 c95b46 893831 4f999c bcc1ba e9e5d5 564c48
614130 932f21 392f25 b3dadd f5d894 935238 dddbd2 929b9a
e6cfac 1b171a 498e85 8d3519 fffef5 a38669 092439 96b7bc
d5a363 b37055 709892 dcccb0 83514a 788589 9a8c77 434541
777348 494536 333f29 74913e 894537 bf616b f4cf65 827f72
c6c2ac 977a56 64513f 615853 43413c e8c78d 97bdc2 c4e1e7
""".split()
assert len(palette)==96
S = 128
out = Path('assets/world/landmarks')
out.mkdir(exist_ok=True, parents=True)
albedo = Image.new('RGB', (8*S,12*S))
lights = Image.new('RGB', albedo.size)
rng = np.random.default_rng(1637)
for i, rgb in enumerate(palette):
    color = np.array(list(bytes.fromhex(rgb)))
    grain = rng.normal(0, 3, (S,S))
    salt = rng.normal(0, 6, (1,S))
    runoff = np.linspace(0, 1, S)[:,None]
    noise = (grain+salt*runoff-12*runoff**4)
    tile = Image.fromarray(np.clip(color+noise[:,:,None],0,255).astype('u1'))
    e = Image.new('RGB',tile.size,{7:'#ff2714',15:'#ffab4d',30:'#ffa85e',
                                 31:'#fff5c2',52:'#ffdb98',60:'#e6c99d'}.get(i,'black'))
    a, l = ImageDraw.Draw(tile), ImageDraw.Draw(e)
    if 40<=i<=44:
        for x in range(10,119,10):
            for y in range(10,119,6 if i<44 else 24):
                bounds = (x,y,x+(8 if i<44 else 4),y+(3 if i<44 else 10))
                a.rectangle(bounds, ['#475861','#5c707b','#658293'][int(rng.integers(3))])
                if rng.random()<.21:
                    l.rectangle(bounds,'#ffbe76')
    if i in (0,1,2,45,46,47):
        for x in range(10,119,6 if i==47 else 18):
            a.line((x,7,x,120),fill=tuple((color*.77).astype(int)),width=2 if i==47 else 1)
            if i==46:
                for y in range(11,120,8):
                    a.ellipse((x,y,x+3,y+3),'#e17b58')
    if i==57:
        a.ellipse((11,11,117,117),'#fff3d8',outline='#351f18',width=5)
        a.line((33,45,64,64,81,21),'#433530',5)
    if i in (56,58):
        font = lambda n: ImageFont.truetype('assets/fonts/Overpass.ttf',n)
        a.rectangle((11,11,117,117),outline='#dfc28a',width=3)
        labels = ['HEARST','RANCH'] if i==56 else ['BIXBY','CREEK','1932']
        for j,word in enumerate(labels):
            a.text((64,64+(j-(len(labels)-1)/2)*27),word,font=font(21),
                   fill='#f4dba8',anchor='mm')
    if 64 <= i < 72:
        # Deep reveals, bronze fins, dark mullions and silver sunshades.
        # Keep long continuous floor lines even one or two mip levels down.
        sx,sy = (7 if i in [65,67,69] else 10),5
        for y in range(10,117,sy):
            for x in range(9,118,sx):
                panes = ['#192933','#273942','#344b54','#567987']
                if i in (65,67,69,70):
                    panes = ['#121019','#191922','#202027','#392c26']
                if i in (66,71):
                    panes = ['#4e8695','#88b1be','#386878','#6a9aab']
                height = 1 if i==68 else 3 if i in (65,66,69,70) else 2
                window = (x,y,min(118,x+sx-3),min(118,y+height))
                a.rectangle(window,panes[int(rng.integers(4))])
                if rng.random()<.18:
                    l.rectangle(window,rng.choice(['#ffe2b6','#ffb260','#d1e4ef']))
        if i in (66,70,71):
            for y in range(10,120,5):
                a.line((7,y,121,y),'#b6c5c4')
    if 72 <= i <= 75:
        # Several narrow lots per row. Offset the sill lines on the hill
        # and vary bay spacing, wall tone, roll-up garages and parapets.
        lots = np.random.default_rng(1906+i)
        left = 7
        while left < 118:
            width = int(lots.integers(13,26))
            right = min(121,left+width)
            tint = lots.uniform(.61,1.24)
            face = np.minimum(255,color*tint).astype(int)
            top = int(lots.integers(7,19))
            a.rectangle((left,6,right,122),tuple(face))
            a.rectangle((left,top,right,top+2),'#635548')
            a.line((left,top-1,right,top-1),'#eee3cb')
            a.line((left,top,left,119),tuple((face*.71).astype(int)))
            pitch = int(lots.integers(17,24))
            for y in range(top+6,90,pitch):
                for x in range(left+3,right-3,6):
                    w = (x,y,x+3,y+8)
                    a.rectangle(w,lots.choice(['#192836','#4c5d63','#61584e','#718587']))
                    a.line((x-1,y+9,x+4,y+9),'#e5dcc6')
                    if lots.random()<.14:
                        l.rectangle(w,lots.choice(['#ffbc75','#b88c60','#998b65']))
            if right-left>11:
                a.rectangle((left+3,98,right-3,119),tuple((face*.59).astype(int)))
            left += width
    if i in (80,81,82,83,84,87,88,89,90,91,92):
        for _ in range(260):
            x,y = rng.integers(0,128,2)
            tint = np.clip(color*rng.uniform(.65,1.31),0,255)
            a.ellipse((x,y,x+rng.integers(2,16),y+rng.integers(1,6)),tuple(tint.astype(int)))
        # Fractured stone, runoff, and irregular colour in the ground cover.
        pat = np.zeros((S,S))
        for k in (4,8,16,32,64):
            aspect = 2 if 87<=i<=92 else 1
            sample = rng.normal(0,1,(k,k//aspect)).astype('f4')
            pat += np.asarray(Image.fromarray(sample).resize((S,S),Image.Resampling.BICUBIC))
        rough = 10
        if 87<=i<=92:
            yy,xx = np.indices((S,S))
            pat += 1.1*np.sin(yy*.48+xx*.06+pat*.57)
        tile = Image.fromarray(np.clip(np.array(tile)+rough*pat[:,:,None],0,255).astype('u1'))
    if i==93:
        # Sand has no directional rain streaks or dark edge at tile repeats.
        tile = Image.fromarray(np.clip(color+grain[:,:,None]*1.5,0,255).astype('u1'))
    xy = (S*(i%8),S*(i//8))
    albedo.paste(tile,xy)
    lights.paste(e,xy)
albedo.save(out/'paint.jpg',quality=90,subsampling=0)
lights.save(out/'night.png')
