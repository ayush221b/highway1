"""The trailer's sound: the music, and real cars, sea and weather laid under the cut.
The recordings are from the Sonniss GDC game audio bundles (free to use in films, no credit needed); they are not kept in this repository.
usage: mix.py <edit.json> <recordings> <music.wav|none> <out.wav> [beats=<file>] [gain=<music dB>]"""
import json, subprocess as sp, sys
from pathlib import Path
import numpy as np
from scipy.signal import butter, sosfilt, sosfiltfilt, fftconvolve, resample_poly
SR = 48000; opts = dict(a.split('=', 1) for a in sys.argv[1:] if '=' in a); args = [a for a in sys.argv[1:] if '=' not in a]
edit = json.loads(Path(args[0]).read_text()); bank = Path(args[1]); beats = json.loads(Path(opts['beats']).read_text()) if 'beats' in opts else None
def at(b):
    if beats is None: return b*60/edit['bpm']
    i = min(int(b), len(beats)-2); return beats[i]+(beats[i+1]-beats[i])*(b-i)
N = round(at(edit['beats'])*SR); db = lambda v: 10**(v/20); cache = {}
def load(f):
    if f not in cache: cache[f] = np.frombuffer(sp.run(['ffmpeg', '-v', 'error', '-i', str(f), '-ac', '2', '-ar', str(SR), '-f', 'f32le', '-'], capture_output=True, check=True).stdout, np.float32).reshape(-1, 2).copy()
    return cache[f]
def band(x, lo=None, hi=None, order=2):
    if lo: x = sosfilt(butter(order, lo, 'high', fs=SR, output='sos'), x, axis=0)
    if hi: x = sosfilt(butter(order, hi, 'low', fs=SR, output='sos'), x, axis=0)
    return x
rng = np.random.default_rng(1)
def room(seconds, dark=6000): n = int(seconds*SR); r = rng.standard_normal((n, 2))*np.exp(-6.9*np.arange(n)/n)[:, None]; r = band(r, 120, dark); return r/np.sqrt((r**2).sum(0))
def put(bus, name, t, src=0., dur=None, gain=0., rise=.01, fall=.05, pitch=1., pan=0., lo=None, hi=None, wet=0., tail=1.6, anchor=None, swell=None):
    """Lays [dur] seconds of a recording from [src] at time t. With [anchor], that second of the recording lands on t."""
    x = load(bank/f'{name}.flac'); dur = dur or len(x)/SR/pitch-src
    if anchor is not None: lead = min((anchor-src)/pitch, t); src = anchor-lead*pitch; t = t-lead
    n = int(dur*SR); at_ = src*SR+np.arange(n)*pitch; at_ = at_[(at_ >= 0) & (at_ < len(x)-1)]; i = at_.astype(int); f = (at_-i)[:, None]; y = x[i]*(1-f)+x[i+1]*f; n = len(y)
    if not n: raise SystemExit(f'nothing of {name} at {src}')
    y = band(y, lo, hi); e = np.ones(n); a, b = min(n, int(rise*SR)), min(n, int(fall*SR)); e[:a] *= np.linspace(0, 1, a)**1.5
    if b: e[-b:] *= np.linspace(1, 0, b)**1.5
    if swell: e *= db(np.interp(np.arange(n)/SR, *zip(*swell)))
    y = y*e[:, None]*db(gain)*np.array([min(1, 1-pan), min(1, 1+pan)])
    if wet: r = room(tail); y = np.pad(y, ((0, len(r)), (0, 0))); y = y*(1-wet*.5)+wet*np.stack([fftconvolve(y[:, c], r[:, c])[:len(y)] for c in (0, 1)], 1)
    s = int(t*SR); y = y[max(0, -s):]; s = max(0, s); y = y[:max(0, N-s)]; bus[s:s+len(y)] += y
def norm(name, target=-14):
    x = load(bank/f'{name}.flac'); w = SR//10; e = np.array([np.sqrt(np.mean(x[i:i+w]**2)) for i in range(0, len(x)-w, w)]); cache[bank/f'{name}.flac'] = x*db(target)/e.max()
cars, air, hits = (np.zeros((N, 2)) for _ in range(3)); exec((Path(args[0]).parent/'sound/score.txt').read_text())
def level(x, fast=.006, slow=.12):
    # follows the loudness: up at once, down slowly
    e = np.sqrt((x**2).mean(1)); n = SR//400; m = len(e)//n; e = np.sqrt((e[:m*n].reshape(m, n)**2).mean(1)); a, r = np.exp(-1/(fast*400)), np.exp(-1/(slow*400)); y = np.zeros(m); v = 0.
    for i in range(m): k = a if e[i] > v else r; v = k*v+(1-k)*e[i]; y[i] = v
    return np.interp(np.arange(len(x)), np.arange(m)*n+n/2, y)
between = lambda x, lo, hi: sosfiltfilt(butter(2, (lo, hi), 'band', fs=SR, output='sos'), x, axis=0)
def tame(x, lo, hi, top, ratio):
    # turns one band down only while it is over [top] dB
    q = between(x, lo, hi); over = np.maximum(20*np.log10(level(q)+1e-6)-top, 0); return x-q*(1-db(-over*(1-1/ratio)))[:, None]
# the cars sit in the picture: screech and rasp held back at their peaks, one compressor over all of them, a little of the same air
cars = tame(cars, 2200, 7000, -27, 3); cars = tame(cars, 900, 2200, -23, 2); over = np.maximum(20*np.log10(level(cars, .01, .2)+1e-6)+17, 0); cars *= db(-over*.4)[:, None]
r = room(.7, 4500); cars = cars+.16*np.stack([fftconvolve(cars[:, c], r[:, c])[:N] for c in (0, 1)], 1)
fx = cars+air+hits; peak = lambda x: np.abs(x).max()
def limit(x, top=db(-1.6)):
    look = int(.004*SR); up = np.abs(resample_poly(x, 4, 1, axis=0)).reshape(-1, 4, 2).max((1, 2))[:len(x)]; need = np.minimum(1, top/np.maximum(up, 1e-9)); from scipy.ndimage import minimum_filter1d, uniform_filter1d
    return x*uniform_filter1d(minimum_filter1d(need, look*2+1), look)[:, None]
def loud(x):
    sp_ = sp.run(['ffmpeg', '-hide_banner', '-nostats', '-f', 'f32le', '-ar', str(SR), '-ac', '2', '-i', '-', '-af', 'ebur128', '-f', 'null', '-'], input=x.astype(np.float32).tobytes(), capture_output=True).stderr.decode(); return float([l for l in sp_.split('\n') if ' I: ' in l][-1].split()[1])
music = np.zeros((N, 2))
if args[2] != 'none': m = load(Path(args[2])); q = round(float(opts.get('skip', 0))*SR); m = np.pad(m, ((max(0, -q), 0), (0, 0)))[max(0, q):][:N]*db(float(opts.get('gain', 0))-loud(m)-14); music[:len(m)] = m
# the music makes room for the cars when a car leads, never the other way round
def env(x, up=.01, down=.18):
    e = np.sqrt(sosfilt(butter(1, 12, 'low', fs=SR, output='sos'), (x**2).mean(1)).clip(0)); return e
lead = np.clip(level(cars, .01, .25)/.13, 0, 1); q = between(music, 900, 4200); mix = (music-q*(1-db(-5*lead))[:, None])*db(-1.2*lead)[:, None]+fx
np.save(Path(args[3]).with_suffix('.npy'), np.stack([np.sqrt((v**2).mean(1)[:N//4800*4800].reshape(-1, 4800).mean(1)) for v in (cars, air, hits, music)]))
for _ in range(3): mix = limit(mix*db(-14-loud(mix)))
sp.run(['ffmpeg', '-y', '-v', 'error', '-f', 'f32le', '-ar', str(SR), '-ac', '2', '-i', '-', '-c:a', 'pcm_s24le', args[3]], input=mix.astype(np.float32).tobytes(), check=True); print(args[3], round(N/SR, 2), 's', round(loud(mix), 1), 'LUFS')
