"""Tileable sea surface from a wind-wave spectrum. rg = slope, b = foam breakup pattern."""
import sys, numpy as np
from PIL import Image
from scipy import ndimage as nd
N, L = 1024, 160.0; rng = np.random.default_rng(4); k1 = 2*np.pi*np.fft.fftfreq(N, L/N); kx, ky = np.meshgrid(k1, k1); k = np.hypot(kx, ky); k[0, 0] = 1
V, g = 9.0, 9.81; Lw = V*V/g; c = (kx*.94+ky*.34)/k
P = np.exp(-1/(k*Lw)**2)/k**4*(.25+.75*c*c)*np.exp(-(k*.12)**2); P[0, 0] = 0
h = np.fft.ifft2(np.sqrt(P)*(rng.normal(size=(N, N))+1j*rng.normal(size=(N, N)))).real
H = np.fft.fft2(h); sx, sy = (np.fft.ifft2(1j*q*H).real for q in (kx, ky)); s = .16/np.hypot(sx, sy).std(); sx, sy = sx*s, sy*s
def noise(cells, seed):
    r = np.random.default_rng(seed).normal(size=(N, N)); r = nd.gaussian_filter(r, N/cells, mode='wrap'); return (r-r.mean())/r.std()
f = -np.abs(noise(90, 1))*.9-np.abs(noise(190, 2))*.6-np.abs(noise(380, 3))*.35; f = (f-np.percentile(f, 1))/(np.percentile(f, 99)-np.percentile(f, 1))
o = np.stack([sx*1.0+.5, sy*1.0+.5, np.clip(f, 0, 1)], -1); Image.fromarray((np.clip(o, 0, 1)*255).astype(np.uint8)).save(sys.argv[1]); print('slope rms %.3f clipped %.2f%%' % (np.hypot(sx, sy).std(), ((np.abs(sx) > .5)).mean()*100))
