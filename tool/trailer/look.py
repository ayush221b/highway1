"""The film look, one for every shot: a print-like curve, teal in the shadows, warmth in the light, calmer greens, a deeper red.
usage: look.py <out.cube>   (also imported by cut.py: `grade(expose, warm)` gives a cube for one shot)"""
import sys, numpy as np
M1 = np.array([[.4122214708, .5363325363, .0514459929], [.2119034982, .6806995451, .1073969566], [.0883024619, .2817188376, .6299787005]])
M2 = np.array([[.2104542553, .7936177850, -.0040720468], [1.9779984951, -2.4285922050, .4505937099], [.0259040371, .7827717662, -.8086757660]])
lin = lambda c: np.where(c <= .04045, c/12.92, ((c+.055)/1.055)**2.4)
gam = lambda c: np.where(c <= .0031308, c*12.92, 1.055*np.maximum(c, 1e-9)**(1/2.4)-.055)
to_lab = lambda c: np.cbrt(np.maximum(c @ M1.T, 0)) @ M2.T
to_rgb = lambda l: ((l @ np.linalg.inv(M2).T)**3) @ np.linalg.inv(M1).T
def near(h, at, wide): d = (h-at+180) % 360-180; return np.exp(-.5*(d/wide)**2)
def curve(L, contrast):
    # S-curve about a mid grey that stays put; a soft toe keeps detail in the dark, the shoulder rolls the sun off
    p = .56; x = np.clip(L, 0, 1.15); y = np.where(x < p, p*(x/p)**contrast, 1-(1-p)*np.maximum((1.12-x)/(1.12-p), 0)**(contrast*.92)); return .010+y*(.99+.045*np.clip((x-.7)/.3, 0, 1))
def look(c, expose=0., warm=0., contrast=1.22, sat=1.06):
    l = lin(c)*2**expose*np.array([1+.10*warm, 1+.012*warm, 1-.12*warm]); lab = to_lab(l); L, a, b = lab[..., 0], lab[..., 1], lab[..., 2]; C = np.hypot(a, b); h = np.degrees(np.arctan2(b, a)) % 360
    g, bl, r, o = near(h, 135, 26), near(h, 255, 34), near(h, 26, 16), near(h, 65, 20)
    h2 = h - 20*g - 16*bl + 5*r; C2 = C*sat*(1-.42*g)*(1-.10*bl)*(1+.02*r)*(1+.05*o); C2 = np.where(C2 > .17, .17+(1-np.exp(-(C2-.17)/.06))*.06, C2); L2 = curve(L, contrast)*(1-.05*r*np.clip(C/.2, 0, 1))
    C2 *= 1-.35*np.clip((L-.86)/.14, 0, 1)  # the brightest light goes towards white
    dark, light = np.clip(1-L2/.5, 0, 1)**1.3, np.clip((L2-.5)/.5, 0, 1); a2 = C2*np.cos(np.radians(h2))-.012*dark+.004*light; b2 = C2*np.sin(np.radians(h2))-.017*dark+.013*light
    return np.clip(gam(np.maximum(to_rgb(np.stack([L2, a2, b2], -1)), 0)), 0, 1)
def cube(path, n=41, **k):
    v = np.linspace(0, 1, n); b, g, r = np.meshgrid(v, v, v, indexing='ij'); out = look(np.stack([r, g, b], -1).reshape(-1, 3), **k)
    with open(path, 'w') as f: f.write(f'LUT_3D_SIZE {n}\n'+'\n'.join('%.6f %.6f %.6f' % tuple(x) for x in out)+'\n')
if __name__ == '__main__': cube(sys.argv[1])
