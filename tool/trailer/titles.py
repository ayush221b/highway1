"""The words, set like a film's: wide capitals, few of them, drifting a hair closer while they are up. Each becomes a clip with a see-through ground.
usage: titles.py <Overpass.ttf> <out folder> <fps> <name=seconds>..."""
import subprocess as sp, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont
W, H, Q = 2560, 1072, 2  # drawn at twice the size, then moved smoothly
WHITE = (247, 243, 234, 255)
def font(px, weight): f = ImageFont.truetype(FACE, round(px*Q)); f.set_variation_by_axes([weight]); return f
def line(im, text, px, weight, y, track=0., x=None, fill=WHITE):
    """Letter-spaced capitals with real kerning; centred unless [x] is given. y is the baseline."""
    f = font(px, weight); d = ImageDraw.Draw(im); gap = track*px*Q; at = [0.]
    for i, c in enumerate(text): at.append(at[-1]+(f.getlength(text[i:i+2])-f.getlength(text[i+1:i+2]) if i+1 < len(text) else f.getlength(c))+gap)
    wide = at[-1]-gap; left = (W*Q-wide)/2 if x is None else x*Q
    for i, c in enumerate(text): d.text((left+at[i], y*Q), c, font=f, fill=fill, anchor='ls')
    return left/Q, wide/Q
def sheet(): return Image.new('RGBA', (W*Q, H*Q), (247, 243, 234, 0))
def gate(im): line(im, 'GOLDEN GATE BRIDGE', 30, 600, 968, .34, x=1946)
def bixby(im): line(im, 'BIXBY CREEK BRIDGE', 30, 600, 968, .34, x=112)
def miles(im): line(im, '213 MILES', 148, 800, 556, .10); line(im, 'OF CALIFORNIA COAST', 42, 500, 648, .42)
def title(im): line(im, 'HIGHWAY 1', 232, 850, 566, .115)
def play(im): line(im, 'PLAY FREE IN YOUR BROWSER', 38, 500, 676, .36)
def link(im): line(im, 'ayushshekhar.com/play/highway1', 40, 600, 792, .06); line(im, 'Made with Flutter by Ayush Shekhar', 25, 400, 846, .06, fill=(247, 243, 234, 190))
CARDS = dict(gate=(gate, .9, .6, .012, .92), bixby=(bixby, .7, .5, .012, .92), miles=(miles, .16, .22, .045, 1), title=(title, .05, .9, .05, 1), play=(play, .7, .9, .0, 1), link=(link, .7, .9, .0, 1))  # fade in, fade out, how much closer, how solid
def make(name, seconds, out, fps):
    draw, rise, fall, closer, solid = CARDS[name]; im = sheet(); draw(im); a = np.asarray(im)[..., 3]; ys, xs = np.nonzero(a); n = round(seconds*fps)
    side = name in ('gate', 'bixby'); cx, cy = ((2448 if name == 'gate' else 112)*Q, 968*Q) if side else (W*Q/2, 556*Q); glow = im.getchannel('A').resize((W//4, H//4), Image.BOX).filter(ImageFilter.GaussianBlur(9)).resize((W, H), Image.BICUBIC)
    p = sp.Popen(['ffmpeg', '-y', '-loglevel', 'error', '-f', 'rawvideo', '-pix_fmt', 'gray', '-s', f'{W}x{H}', '-r', str(fps), '-i', '-', '-c:v', 'ffv1', '-threads', '2', str(out/f'{name}.mkv')], stdin=sp.PIPE); g = np.asarray(glow, np.float32)*.20
    for i in range(n):
        t = i/fps; k = 1-closer*(t/seconds); m = im.getchannel('A').transform((W, H), Image.AFFINE, (Q*k, 0, cx-cx*k, 0, Q*k, cy-cy*k), Image.BICUBIC); v = min(1, t/rise if rise else 1)*min(1, max(0, (seconds-t)/fall) if fall else 1); v = v*v*(3-2*v)*solid
        p.stdin.write(np.clip((np.asarray(m, np.float32)+g*(1 if not side else .5))*v, 0, 255).astype(np.uint8).tobytes())
    p.stdin.close(); p.wait(); print(name, n, 'frames')
if __name__ == '__main__':
    FACE, out, fps = sys.argv[1], Path(sys.argv[2]), int(sys.argv[3]); out.mkdir(parents=True, exist_ok=True)
    for w in sys.argv[4:]: n, s = w.split('='); make(n, float(s), out, fps)
