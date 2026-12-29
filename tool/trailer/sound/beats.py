"""Finds the beats of the music and where it drops, so the cuts can sit on them.
usage: beats.py <music> <bpm> <beats in the edit> <beat of the drop> <out.json>   Writes the time of every beat; prints how sure it is."""
import json, subprocess as sp, sys
import numpy as np
f, bpm, count, drop, out = sys.argv[1], float(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]; SR, HOP = 22050, 256
raw = ['-f', 's16le', '-ar', '48000', '-ac', '2'] if f.endswith('.pcm') else []
x = np.frombuffer(sp.run(['ffmpeg', '-v', 'error', *raw, '-i', f, '-ac', '1', '-ar', str(SR), '-f', 'f32le', '-'], capture_output=True, check=True).stdout, np.float32)
W = np.hanning(1024); n = (len(x)-1024)//HOP; M = np.abs(np.fft.rfft(np.stack([x[i*HOP:i*HOP+1024] for i in range(n)])*W, axis=1)); L = np.log1p(60*M); flux = np.maximum(L[1:]-L[:-1], 0); low = flux[:, 1:9].mean(1)*2.2+flux[:, 9:200].mean(1)
on = np.r_[0, low]; on = np.maximum(on-np.convolve(on, np.ones(87)/87, 'same'), 0); on /= on.std(); fps = SR/HOP
def ticks(per, phase): return phase+per*np.arange(int((n/fps-phase)/per))
def score(per, phase): i = np.round(ticks(per, phase)*fps).astype(int); i = i[i < n-2]; return np.mean(np.max([on[i-1], on[i], on[i+1]], 0))
best = max(((score(p, ph), p, ph) for p in 60/np.linspace(bpm*.97, bpm*1.03, 121) for ph in np.linspace(0, p, 40, endpoint=False)), key=lambda v: v[0]); s, per, ph = best
other = np.median([score(per, q) for q in np.linspace(0, per, 40, endpoint=False)])
# the drop: the beat where the loudness jumps most, near where it was asked for
e = np.array([np.sqrt(np.mean(x[i:i+SR//20]**2)) for i in range(0, len(x)-SR//20, SR//20)]); T = ticks(per, ph); lift = [e[int(t*20):int(t*20)+20].mean()/(e[max(0, int(t*20)-12):max(1, int(t*20)-1)].mean()+1e-3) for t in T]
near = [i for i, t in enumerate(T) if abs(t-drop*60/bpm) < 3]; k = max(near, key=lambda i: lift[i]); start = T[k]-drop*per; beats = [round(float(start+i*per), 4) for i in range(count+1)]
# each beat leans to the hit it belongs to, when there is a clear one
for i, b in enumerate(beats):
    a = int(max(0, (b-.045)*fps)); z = int((b+.045)*fps)+1
    if a < z < n and on[a:z].max() > 2.5: beats[i] = round(b*.4+.6*(a+int(on[a:z].argmax()))/fps, 4)
beats = [round(b+.020, 4) for b in beats]; start += .020  # a hit shows this much early in the first window that touches it
skip = max(0., start); beats = [round(b-start, 4) for b in beats]
json.dump(beats, open(out, 'w')); open(out+'.skip', 'w').write(f'{start:.4f}'); print(f'{60/per:.2f} bpm, beats {s/other:.1f} times clearer than between them; drop at {T[k]:.2f} s (asked {drop*60/bpm:.2f}), {lift[k]:.1f} times louder; music must start {start:+.3f} s into the file')
