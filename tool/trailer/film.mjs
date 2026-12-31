// Films shots of the real game, one perfect frame at a time. The page runs on a clock this script moves, each frame is
// the average (in linear light) of many drawings while the shutter is open, and goes straight into a video file.
// usage: node film.mjs <build> <out dir> [size=1920x1080] [fps=60] [sub=12] [shutter=.6] [still=<s>[,<s>]] <shot> [shot]...
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import { spawn } from 'node:child_process'; import { createRequire } from 'node:module'; import { fileURLToPath } from 'node:url';
const here = path.dirname(fileURLToPath(import.meta.url)), need = createRequire(process.env.MODULES ? process.env.MODULES + '/x.js' : here + '/../x.js'), pp = need('puppeteer-core'), puppeteer = pp.default ?? pp;
const { browserLock, closeBrowser = b => b.close() } = await import(process.env.LOCK ?? path.join(here, '../browser_lock.mjs'));
const args = process.argv.slice(2), set = Object.fromEntries(args.filter(a => /^\w+=/.test(a)).map(a => a.split('='))), [build, out, ...names] = args.filter(a => !/^\w+=/.test(a));
const [W, H] = (set.size ?? '1920x1080').split('x').map(Number), fps = +(set.fps ?? 60), sub = +(set.sub ?? 12), shutter = +(set.shutter ?? .6), route = process.env.ROUTE ?? path.join(here, '../../route_data'); fs.mkdirSync(out, { recursive: true });
const ffmpeg = fs.existsSync('/opt/homebrew/bin/ffmpeg') ? '/opt/homebrew/bin/ffmpeg' : 'ffmpeg', mime = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json' };
let sink = null; const head = { 'cross-origin-opener-policy': 'same-origin', 'cross-origin-embedder-policy': 'credentialless' };
const srv = http.createServer(async (q, r) => {
  if (q.method === 'POST') { const parts = []; for await (const c of q) parts.push(c); await sink(Buffer.concat(parts)); r.writeHead(204, head); return r.end(); }
  const u = decodeURIComponent(new URL(q.url, 'http://x').pathname), f = u === '/shots.js' || u === '/crew.js' ? path.join(here, u) : u === '/sign.png' ? path.join(here, 'sign/highway1.png') : u.startsWith('/route/') ? path.join(route, u.slice(7)) : path.join(build, u.endsWith('/') ? u + 'index.html' : u);
  if (!fs.existsSync(f)) { r.writeHead(404, head); return r.end(); } r.writeHead(200, { 'content-type': mime[path.extname(f)] ?? 'application/octet-stream', ...head }); fs.createReadStream(f).pipe(r);
}); await new Promise(r => srv.listen(0, '127.0.0.1', r)); const base = `http://127.0.0.1:${srv.address().port}/`;
await browserLock();
const b = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, protocolTimeout: 1800000, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', '--disable-gpu-vsync', '--disable-frame-rate-limit'], defaultViewport: { width: W, height: H, deviceScaleFactor: 1 } });
const { shots } = await import(path.join(here, 'shots.js'));
try {
  for (const name of names) {
    const shot = shots[name]; if (!shot) throw new Error('no shot ' + name); const began = Date.now(), p = await b.newPage(); p.on('pageerror', e => console.log('PAGE', e.message.slice(0, 300))); p.on('console', m => { if (/error|failed|exception/i.test(m.text()) && !/404/.test(m.text())) console.log('  ', m.text().slice(0, 1500)); });
    await p.evaluateOnNewDocument(clock); if (set.live) await p.evaluateOnNewDocument(() => { globalThis.live = 1; }); if (set.probe) await p.evaluateOnNewDocument(() => { globalThis.probe = 1; }); await p.evaluateOnNewDocument(() => { localStorage.setItem('highway1.quality', 'high'); localStorage.setItem('highway1.damage', 'full'); localStorage.setItem('highway1.firstDrive', 'false'); });
    await p.goto(`${base}?go=${shot.go ?? shot.s ?? 188450}&bare=1&hour=${shot.hour ?? 16}&weather=${shot.weather ?? 'clear'}`);
    await p.evaluate(async (name, W, H) => { const { ready } = await import('/crew.js'); await ready(name, W, H); }, name, W, H).catch(e => { throw new Error(name + ': ' + e.message.slice(0, 300)); });
    const seconds = shot.seconds, stills = set.still?.split(',').map(Number); let file, ff;
    if (stills) { let n = 0; sink = async data => { const at = path.join(out, `${name}-${stills[n++]}.jpg`), one = spawn(ffmpeg, ['-y', '-loglevel', 'error', '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', `${W}x${H}`, '-i', '-', '-q:v', '3', at]); one.stdin.end(data); await new Promise(r => one.on('close', r)); }; }
    else {
      file = path.join(out, name + '.mov'); ff = spawn(ffmpeg, ['-y', '-loglevel', 'error', '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', `${W}x${H}`, '-r', String(fps), '-i', '-', '-vf', 'scale=out_color_matrix=bt709:out_range=tv:flags=accurate_rnd+full_chroma_int,format=yuv422p10le', '-c:v', 'prores_ks', '-profile:v', '3', '-vendor', 'apl0', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', file]); ff.stderr.on('data', d => console.log('ffmpeg', String(d).slice(0, 300)));
      sink = data => new Promise(r => ff.stdin.write(data, r));
    }
    const told = await p.evaluate((o) => globalThis.crew.film(o), { seconds, fps, sub: sub === 14 ? shot.sub ?? sub : sub, shutter: shot.shutter ?? shutter, stills }); if (ff) { ff.stdin.end(); await new Promise(r => ff.on('close', r)); }
    console.log(name.padEnd(12), JSON.stringify(told), ((Date.now() - began) / 1000).toFixed(0) + ' s'); await p.close();
  }
} catch (e) { console.log('FAILED', e.message); process.exitCode = 1; } finally { await closeBrowser(b); process.exit(); }

/** Runs in the page before anything else: time belongs to the film, and every finished picture is handed over. */
function clock() {
  const perf = performance.now.bind(performance), raf = requestAnimationFrame.bind(window), day = Date.now.bind(Date), from = day() - perf(); let held = null, waiting = [], id = 0;
  performance.now = () => held ?? perf(); Date.now = () => from + performance.now();
  window.requestAnimationFrame = f => { if (held === null) return raf(f); waiting.push([++id + 1e6, f]); return id + 1e6; }; const drop = cancelAnimationFrame.bind(window); window.cancelAnimationFrame = n => { waiting = waiting.filter(([m]) => m !== n); drop(n); };
  const film = globalThis.filmClock = { stop() { held = perf(); }, get stopped() { return held !== null; }, onpicture: null, drawn: 0,
    /** Moves time on and lets the game draw once. */
    async step(ms) { const want = film.drawn + 1; held += ms; const now = waiting; waiting = []; for (const [, f] of now) f(held); for (let n = 0; film.drawn < want; n++) { await new Promise(r => { const c = new MessageChannel(); c.port1.onmessage = r; c.port2.postMessage(0); }); if (n > 40 && n % 40 === 0 && waiting.length && film.drawn < want) { const more = waiting; waiting = []; held += .001; for (const [, f] of more) f(held); } if (n > 200000) throw new Error('the game stopped drawing'); } } };
  const give = OffscreenCanvas.prototype.transferToImageBitmap; OffscreenCanvas.prototype.transferToImageBitmap = function () { if (this.width >= 640 && !this.getContext('2d')) { film.drawn++; const picture = give.call(this); film.onpicture?.(picture); return picture; } return give.call(this); };
}
