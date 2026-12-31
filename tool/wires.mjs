// Pictures of thin things: one of each place, or many frames in a row from a car that moves exactly the same way in
// every build, so that builds can be laid over each other.
// usage: SIZE=1440x790@2 node tool/wires.mjs <build> <out dir> name=query ...
//        SIZE=1440x790@2 node tool/wires.mjs <build> <out dir> frames=24 mph=45 name=query ...   (go= in the query is the start)
// WAIT=20000 waits that many milliseconds for each place, for instance until rain has wetted the road.
import { browserLock, closeBrowser } from './browser_lock.mjs';
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import puppeteer from 'puppeteer-core';
const args = process.argv.slice(2), set = Object.fromEntries(args.filter(a => /^(frames|mph)=/.test(a)).map(a => a.split('='))), [root, out, ...cases] = args.filter(a => !/^(frames|mph)=/.test(a)), [W, H, D] = (process.env.SIZE ?? '1440x790@2').split(/[x@]/).map(Number), frames = +(set.frames ?? 0), speed = +(set.mph ?? 45) / 2.23694;
const here = path.dirname(new URL(import.meta.url).pathname), mime = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png' }, head = { 'cross-origin-opener-policy': 'same-origin', 'cross-origin-embedder-policy': 'credentialless' };
fs.mkdirSync(out, { recursive: true });
const srv = http.createServer((q, r) => {
  const u = decodeURIComponent(new URL(q.url, 'http://x').pathname);
  if (u === '/shots.js') { r.writeHead(200, { 'content-type': 'text/javascript', ...head }); return r.end('export const shots = { get wires() { return globalThis.wiresShot; } };'); }
  const f = u === '/crew.js' ? path.join(here, 'trailer/crew.js') : u.startsWith('/route/') ? path.join(process.env.ROUTE ?? path.join(here, '../route_data'), u.slice(7)) : path.join(root, u.endsWith('/') ? u + 'index.html' : u);
  if (!fs.existsSync(f)) { r.writeHead(404, head); return r.end(); } r.writeHead(200, { 'content-type': mime[path.extname(f)] ?? 'application/octet-stream', ...head }); fs.createReadStream(f).pipe(r);
}); await new Promise(r => srv.listen(0, '127.0.0.1', r)); await browserLock();
const b = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, protocolTimeout: 600000, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', `--window-size=${W},${H}`], defaultViewport: { width: W, height: H, deviceScaleFactor: D ?? 1 } });
try {
  for (const c of cases) {
    const i = c.indexOf('='), name = c.slice(0, i), query = c.slice(i + 1), p = await b.newPage(), odd = new Set();
    p.on('pageerror', e => odd.add('PAGE ' + e.message.slice(0, 300))); p.on('console', m => { if (/error|failed|exception|shader/i.test(m.text()) && !/404/.test(m.text())) odd.add(m.text().slice(0, 600)); });
    if (frames) await p.evaluateOnNewDocument(clock);
    await p.goto(`http://127.0.0.1:${srv.address().port}/?bare=1&${query}`);
    const about = () => p.evaluate(() => (globalThis.spikeInfo ?? '').replace(/.*? (s=\S+).*?(draws=\S+).*?(level=\S+).*?(aa=\S+) (scale=\S+).*/, '$1 $2 $3 $4 $5'));
    if (frames) {
      const s = +new URLSearchParams(query).get('go'), hour = +(new URLSearchParams(query).get('hour') ?? 12);
      // The car keeps its lane at one speed. The camera is where the game's own sits, but goes by the number of the picture
      // and nothing else, so that two builds film the same metres; `film: 0` leaves out the trailer's grain.
      await p.evaluate(async (s, hour, speed, W, H) => {
        globalThis.wiresShot = { s, hour, speed, pre: .5, drive: (c, k) => k.hold(c, { speed, throttle: .3 }), look: (c, k) => k.chase(c, { shake: 0 }) }; globalThis.wiresAt = 0;
        const { ready } = await import('/crew.js'), made = ready('wires', W, H), wait = setInterval(() => { if (!globalThis.stage) return; clearInterval(wait); const crew = stage.look; stage.look = a => { const was = crew(a), k = kit, r = k.road(s + 60 + wiresAt), at = (x, y, z) => k.add(k.add(k.add(r.p, r.r, r.lane + x), r.f, z), [0, 1, 0], y), e = at(0, 2.1, -6), t = at(0, 1.4, 6); return { ...was, ex: e[0], ey: e[1], ez: e[2], tx: t[0], ty: t[1], tz: t[2], ux: 0, uy: 1, uz: 0, fov: 57, film: 0, traffic: 0 }; }; }, 1); await made;
      }, s, hour, speed, W * D, H * D);
      const eye = await p.evaluate(async (n, speed) => {
        const film = filmClock, c = new OffscreenCanvas(1, 1), g = c.getContext('2d'); globalThis.shotsTaken = [];
        // crew.js holds the car at the start until its film runs: one picture of nothing sets it going.
        await crew.film({ seconds: 0, fps: 60, sub: 1, shutter: 1 });
        for (let i = 0; i < n; i++) { let kept; wiresAt = speed * i / 60; film.onpicture = b => { c.width = b.width; c.height = b.height; g.drawImage(b, 0, 0); kept = 1; }; await film.step(1000 / 60); if (!kept) throw new Error('no picture'); shotsTaken.push(await c.convertToBlob({ type: 'image/png' })); }
        return shotsTaken.length;
      }, frames, speed);
      for (let n = 0; n < eye; n++) fs.writeFileSync(path.join(out, `${name}-${String(n).padStart(2, '0')}.png`), Buffer.from(await p.evaluate(async n => { const a = new Uint8Array(await shotsTaken[n].arrayBuffer()); let s = ''; for (let i = 0; i < a.length; i += 32768) s += String.fromCharCode(...a.subarray(i, i + 32768)); return btoa(s); }, n), 'base64'));
      console.log(name, eye, 'frames', await about());
    } else {
      await p.waitForFunction('globalThis.spikeFrames > 30 && / pending=0 /.test(globalThis.spikeInfo ?? "")', { timeout: 90000, polling: 200 }).catch(() => console.log(name, 'NOT COMPLETE')); await new Promise(r => setTimeout(r, +(process.env.WAIT ?? 2500)));
      await p.screenshot({ path: path.join(out, name + '.png') }); console.log(name, await about());
    }
    if (odd.size) console.log('  ', [...odd].slice(0, 6).join('\n   ')); await p.evaluate(() => localStorage.clear()); await p.close();
  }
} catch (e) { console.log('FAILED', e.message); process.exitCode = 1; } finally { await closeBrowser(b); srv.close(); }

/** Runs in the page before anything else, as in tool/trailer/film.mjs: time moves only when asked to. */
function clock() {
  const perf = performance.now.bind(performance), raf = requestAnimationFrame.bind(window), day = Date.now.bind(Date), from = day() - perf(); let held = null, waiting = [], id = 0;
  performance.now = () => held ?? perf(); Date.now = () => from + performance.now();
  window.requestAnimationFrame = f => { if (held === null) return raf(f); waiting.push([++id + 1e6, f]); return id + 1e6; }; const drop = cancelAnimationFrame.bind(window); window.cancelAnimationFrame = n => { waiting = waiting.filter(([m]) => m !== n); drop(n); };
  const film = globalThis.filmClock = { stop() { held = perf(); }, get stopped() { return held !== null; }, onpicture: null, drawn: 0,
    async step(ms) { const want = film.drawn + 1; held += ms; const now = waiting; waiting = []; for (const [, f] of now) f(held); for (let n = 0; film.drawn < want; n++) { await new Promise(r => { const c = new MessageChannel(); c.port1.onmessage = r; c.port2.postMessage(0); }); if (n > 40 && n % 40 === 0 && waiting.length && film.drawn < want) { const more = waiting; waiting = []; held += .001; for (const [, f] of more) f(held); } if (n > 200000) throw new Error('the game stopped drawing'); } } };
  const give = OffscreenCanvas.prototype.transferToImageBitmap; OffscreenCanvas.prototype.transferToImageBitmap = function () { if (this.width >= 640 && !this.getContext('2d')) { film.drawn++; const picture = give.call(this); film.onpicture?.(picture); return picture; } return give.call(this); };
}
