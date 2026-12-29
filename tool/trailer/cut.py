"""Cuts the trailer to the music's beats: the film look on every shot, the cards, black bars to 16:9, the sound.
usage: cut.py <edit.json> <Overpass.ttf> <sound.wav|none> <out.mp4> <folder of clips>... [size=2560] [beats=<file with the time of every beat>]"""
import json, os, subprocess as sp, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from look import cube; from finish import finish
opts = dict(a.split('=', 1) for a in sys.argv[1:] if '=' in a); args = [a for a in sys.argv[1:] if '=' not in a]
edit, face, sound, out, folders = json.loads(Path(args[0]).read_text()), args[1], args[2], Path(args[3]), [Path(p) for p in args[4:]]
grades = json.loads((Path(args[0]).parent/'grades.json').read_text()); W = int(opts.get('size', 2560)); H = W*1072//2560; FULL = W*9//16; FPS = 60; JOBS = int(os.environ.get('HEAVY_JOBS', 3))
beats = json.loads(Path(opts['beats']).read_text()) if 'beats' in opts else None
def at(b):
    if beats is None: return b*60/edit['bpm']
    i = min(int(b), len(beats)-2); return beats[i]+(beats[i+1]-beats[i])*(b-i)
def frame(b): return round(at(b)*FPS)
work = Path(tempfile.mkdtemp(dir=out.parent)); total = frame(edit['beats']); BT = ['-color_range', 'tv', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709']
KEEP = ['-c:v', 'libx264', '-preset', 'veryfast', '-crf', '8', '-pix_fmt', 'yuv444p10le', *BT, '-r', str(FPS)]
def run(*a, threads=2): sp.run(['ffmpeg', '-y', '-loglevel', 'error', '-filter_threads', str(threads), '-filter_complex_threads', str(threads), '-threads', str(threads), *map(str, a[:-1]), '-threads', str(threads), str(a[-1])], check=True)
def find(clip): return next(f/f'{clip}.mov' for f in folders if (f/f'{clip}.mov').exists())
def count(f): return int(sp.run(['ffprobe', '-v', 'error', '-count_packets', '-select_streams', 'v', '-show_entries', 'stream=nb_read_packets', '-of', 'csv=p=0', str(f)], capture_output=True, text=True).stdout.strip(',\n'))
S = edit['shots']
def shot(i):
    s = S[i]; n = (frame(S[i+1]['b']) if i+1 < len(S) else total)-frame(s['b']); to = work/f'{i:02}.mkv'
    if s['clip'] == 'black': run('-f', 'lavfi', '-i', f'color=black:s={W}x{H}:r={FPS}', '-frames:v', n, *KEEP, to); return to
    c = work/f'{i:02}.cube'; cube(c, **grades.get(s['clip'], {})); start = s['hitlens']-n/FPS if 'hitlens' in s else s.get('in', 0); assert start >= 0, s
    q = f"[0:v]setpts=PTS-STARTPTS,fps={FPS},"+(f'scale={W}:{H}:flags=lanczos,' if W != 2560 else '')+'format=gbrp10le,'+finish(c, W)
    if 'rise' in s: q += f",fade=t=in:st=0:d={s['rise']}"
    if 'fall' in s: q += f",fade=t=out:st={n/FPS-s['fall']:.4f}:d={s['fall']}"
    run('-ss', f'{start:.4f}', '-i', find(s['clip']), '-filter_complex', q+',scale=out_color_matrix=bt709:out_range=tv,setsar=1', '-frames:v', n, *KEEP, to); got = count(to); assert got == n, (s['clip'], 'has', got, 'of', n, 'frames from', start); return to
def begin(i): s = S[i]; n = (frame(S[i+1]['b']) if i+1 < len(S) else total)-frame(s['b']); return n, s['hitlens']-n/FPS if 'hitlens' in s else s.get('in', 0)
short = [(s['clip'], s['b'], round(begin(i)[1]*FPS)+begin(i)[0]-count(find(s['clip'])), round(begin(i)[1], 3)) for i, s in enumerate(S) if s['clip'] != 'black' and (begin(i)[1] < 0 or round(begin(i)[1]*FPS)+begin(i)[0] > count(find(s['clip'])))]
if short: sys.exit(f'frames missing (clip, beat, how many, from): {short}')
if 'check' in opts: sys.exit('every clip is long enough')
with ThreadPoolExecutor(JOBS) as pool: parts = list(pool.map(shot, range(len(S))))
(work/'list.txt').write_text(''.join(f"file '{p}'\n" for p in parts)); cards = [(w, (at(w['to'])-at(w['b']))) for w in edit['words']]
sp.run([sys.executable, str(Path(__file__).parent/'titles.py'), face, str(work), str(FPS), *[f"{w['card']}={d:.4f}" for w, d in cards]], check=True, stdout=sp.DEVNULL)
inputs, chain, last, k = [], [], '0:v', 1
for d in edit['dim']: # the picture steps back behind the title, then leaves
    inputs += ['-f', 'lavfi', '-i', f"color=black:s={W}x{H}:r={FPS}:d={at(edit['beats'])-at(d['b']):.4f}"]; chain += [f"[{k}:v]format=yuva444p10le,colorchannelmixer=aa={d['to']},fade=t=in:st=0:d={d['over']}:alpha=1,setpts=PTS+{at(d['b']):.4f}/TB[d{k}]", f"[{last}][d{k}]overlay=eof_action=pass:format=yuv444p10[x{k}]"]; last = f'x{k}'; k += 1
for w, d in cards:
    inputs += ['-i', work/f"{w['card']}.mkv", '-f', 'lavfi', '-i', f'color=0xF7F3EA:s={W}x{H}:r={FPS}:d={d:.4f}']
    chain += [f"[{k}:v]scale={W}:{H}:flags=area,format=gray[m{k}]", f"[{k+1}:v][m{k}]alphamerge,setpts=PTS+{at(w['b']):.4f}/TB[t{k}]", f"[{last}][t{k}]overlay=eof_action=pass:format=yuv444p10[x{k}]"]; last = f'x{k}'; k += 2
audio = [] if sound == 'none' else ['-i', sound]; tail = f'pad={W}:{FULL}:0:(oh-ih)/2:black,format=yuv420p[v]'
run('-f', 'concat', '-safe', 0, '-i', work/'list.txt', *inputs, *audio, '-filter_complex', ';'.join(chain)+f';[{last}]{tail}', '-map', '[v]', *(['-map', f'{k}:a', '-c:a', 'aac_at', '-b:a', '320k', '-ar', '48000'] if audio else []), '-frames:v', total, '-r', FPS, '-c:v', 'libx264', '-profile:v', 'high', '-preset', opts.get('preset', 'fast'), '-crf', opts.get('crf', '14'), *BT, '-movflags', '+faststart', out, threads=JOBS*2)
assert count(out) == total, (count(out), total)
for p in work.iterdir(): p.unlink()
work.rmdir(); print(out, total, 'frames', round(total/FPS, 2), 's', round(out.stat().st_size/1e6), 'MB')
