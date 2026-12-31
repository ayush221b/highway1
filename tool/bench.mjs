// usage: node bench.mjs <webroot> <outdir> <seconds> name=query ...
import { browserLock, closeBrowser } from './browser_lock.mjs';
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import puppeteer from 'puppeteer-core';
const VS = process.env.VSYNC === '1'; const [root, out, secs, ...cases] = process.argv.slice(2); fs.mkdirSync(out, { recursive: true });
const mime = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png' };
const srv = http.createServer((q, r) => {
  const u = decodeURIComponent(new URL(q.url, 'http://x').pathname); const inRoute = u.startsWith('/route/'); const base = inRoute ? path.resolve(process.env.ROUTE ?? 'route_data') : root; let f = path.join(base, inRoute ? u.slice(6) : u); if (f.endsWith('/')) f += 'index.html';
  if (!path.resolve(f).startsWith(path.resolve(base)) || !fs.existsSync(f)) { r.writeHead(404); return r.end(); }
  r.writeHead(200, { 'content-type': mime[path.extname(f)] ?? 'application/octet-stream', 'cross-origin-opener-policy': 'same-origin', 'cross-origin-embedder-policy': 'credentialless' }); fs.createReadStream(f).pipe(r);
}).listen(0, '127.0.0.1'); await new Promise(r => srv.once('listening', r));
const [W, H, D] = (process.env.SIZE ?? '1920x1080@1').split(/[x@]/); // e.g. SIZE=1728x1000@2 for a Retina window
await browserLock();
const b = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: !process.env.SCREEN,
  args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', ...(VS ? [] : ['--disable-gpu-vsync', '--disable-frame-rate-limit']), `--window-size=${W},${H}`], defaultViewport: process.env.SCREEN ? null : { width: +W, height: +H, deviceScaleFactor: +(D ?? 1) } });
try {
  for (const c of cases) {
    const i = c.indexOf('='), name = c.slice(0, i), query = c.slice(i + 1), pg = await b.newPage(), logs = [];
    pg.on('console', m => logs.push(m.text())); pg.on('pageerror', e => logs.push('PAGEERROR ' + e.message));
    await pg.evaluateOnNewDocument(() => { globalThis.__cpu = []; const raf = window.requestAnimationFrame.bind(window); window.requestAnimationFrame = f => f.__plain ? raf(f) : raf(t => { const a = performance.now(); f(t); globalThis.__cpu.push(performance.now() - a); }); const all = globalThis.__gls = new Set(); for (const C of [HTMLCanvasElement, OffscreenCanvas]) { const g = C.prototype.getContext; C.prototype.getContext = function (t, ...a) { const x = g.call(this, t, ...a); if (x && t === 'webgl2') all.add(x); return x; }; }
      globalThis.__sync = () => { const p = new Uint8Array(4); for (const x of all) { const f = x.getParameter(x.READ_FRAMEBUFFER_BINDING), b = x.getParameter(x.PIXEL_PACK_BUFFER_BINDING); x.bindBuffer(x.PIXEL_PACK_BUFFER, null); x.bindFramebuffer(x.READ_FRAMEBUFFER, null); x.readPixels(0, 0, 1, 1, x.RGBA, x.UNSIGNED_BYTE, p); x.bindFramebuffer(x.READ_FRAMEBUFFER, f); x.bindBuffer(x.PIXEL_PACK_BUFFER, b); } }; });
    if (process.env.CPU) await pg.emulateCPUThrottling(+process.env.CPU); const t0 = Date.now(); await pg.goto(`http://127.0.0.1:${srv.address().port}/?${query}`);
    const ok = await pg.waitForFunction('globalThis.spikeFrames > 30', { timeout: 40000, polling: 200 }).then(() => 1, () => 0);
    const load = Date.now() - t0;
    if (ok) {
      await new Promise(r => setTimeout(r, 1500));
      const s = await pg.evaluate((ms, vs) => new Promise(res => { const d = []; let l = vs ? document.timeline.currentTime : performance.now(), f0 = globalThis.spikeFrames, t0 = l, lf = f0;
        globalThis.__cpu.length = 0; const k = t => { if (!vs) globalThis.__sync(); const n = vs ? t : performance.now(); /* at 60 Hz only the frame's own timestamp shows dropped frames */ if (globalThis.spikeFrames !== lf) { d.push(n - l); l = n; lf = globalThis.spikeFrames; } n - t0 < ms ? requestAnimationFrame(k) : (d.sort((a, b) => a - b), res({ n: d.length, fps: (globalThis.spikeFrames - f0) / ((n - t0) / 1000), p50: d[d.length >> 1], p95: d[Math.floor(d.length * .95)], p99: d[Math.floor(d.length * .99)], max: d.at(-1), late: 100 * d.filter(x => x > 20).length / d.length, ctx: globalThis.__gls.size, cpu: (c => { c = globalThis.__cpu.filter(v => v > .3).sort((a, b) => a - b); return [c[c.length >> 1], c[Math.floor(c.length * .99)], c.at(-1)].map(v => (v ?? 0).toFixed(1)).join('/'); })(), info: globalThis.spikeInfo })); }; k.__plain = 1; requestAnimationFrame(k); }), +secs * 1000, VS);
      console.log(`${name.padEnd(12)} fps ${s.fps.toFixed(0).padStart(4)}  p50 ${s.p50.toFixed(1)}  p95 ${s.p95.toFixed(1)}  p99 ${s.p99.toFixed(1)}  max ${s.max.toFixed(1)} ms  late>20ms ${s.late.toFixed(1)}%  dart ${s.cpu} ms  load ${load} ms  ctx ${s.ctx}  ${s.info}`);
    } else console.log(name, 'NEVER RENDERED after', load, 'ms');
    await pg.screenshot({ path: path.join(out, name + '.png') });
    if (logs.length) console.log('  console:', [...new Set(logs)].slice(0, 8).join('\n    ').slice(0, 1500));
    await pg.close();
  }
  const g = await b.newPage(); console.log('GPU:', await g.evaluate(() => { const x = document.createElement('canvas').getContext('webgl2'); return x.getParameter(x.getExtension('WEBGL_debug_renderer_info').UNMASKED_RENDERER_WEBGL); }));
} finally { await closeBrowser(b); srv.close(); }
