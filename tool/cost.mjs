// What a frame costs, apart: main thread, the browser's graphics process, and the GPU itself.
// usage: SIZE=1440x790@2 node cost.mjs <webroot> <outdir> <seconds> name=query ...
// Runs without vsync. Per frame, milliseconds:
//   main   the page's own frame callback (average / 95%), the number to keep under 16.7
//   gpu    timer queries round everything the page draws, one frame at a time (average / 95%)
//   sync   wait for the GPU after the callback, a check on the timer
//   gpuproc, raster, other   time the browser's own threads were busy (from a trace)
//   new picture every   with nothing waited for: what the slowest of them allows
import { browserLock, closeBrowser } from './browser_lock.mjs';
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import puppeteer from 'puppeteer-core'; import { execSync } from 'node:child_process';
const [root, out, secs, ...cases] = process.argv.slice(2); fs.mkdirSync(out, { recursive: true });
const mime = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png' };
const srv = http.createServer((q, r) => {
  const u = decodeURIComponent(new URL(q.url, 'http://x').pathname), road = u.startsWith('/route/'), base = road ? path.resolve(process.env.ROUTE ?? 'route_data') : root; let f = path.join(base, road ? u.slice(6) : u); if (f.endsWith('/')) f += 'index.html';
  if (!path.resolve(f).startsWith(path.resolve(base)) || !fs.existsSync(f)) { r.writeHead(404); return r.end(); }
  r.writeHead(200, { 'content-type': mime[path.extname(f)] ?? 'application/octet-stream', 'cross-origin-opener-policy': 'same-origin', 'cross-origin-embedder-policy': 'credentialless' }); fs.createReadStream(f).pipe(r);
}).listen(0, '127.0.0.1'); await new Promise(r => srv.once('listening', r));
const [W, H, D] = (process.env.SIZE ?? '1440x790@2').split(/[x@]/);
await browserLock();
const b = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, protocolTimeout: 300000,
  args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', ...(process.env.VSYNC ? [] : ['--disable-gpu-vsync', '--disable-frame-rate-limit']), `--window-size=${W},${H}`], defaultViewport: { width: +W, height: +H, deviceScaleFactor: +(D ?? 1) } });
const f1 = v => (v ?? 0).toFixed(1).padStart(5), rows = [];
const stat = a => { a = a.slice().sort((x, y) => x - y); return [a.reduce((x, y) => x + y, 0) / (a.length || 1), a[Math.floor(a.length * .95)] ?? 0, a.at(-1) ?? 0]; };
try {
  console.log(`${'case'.padEnd(26)} frames   main avg/p95      gpu avg/p95     sync avg/p95   gpuproc raster other   new picture every   what`);
  let page, twin, logs = [];
  // VSYNC=1: at the screen's own 60 a second, as people see it: how many pictures were new, how many frames came
  // late, and how busy macOS says the graphics chip was. It clocks down when it can, so compare, do not add up.
  const busy = () => { const m = execSync('ioreg -r -d 1 -w 0 -c IOAccelerator').toString().match(/"Device Utilization %"=(\d+)/); return m ? +m[1] : 0; };
  const real = async (name, ok) => {
    const pg = page, run = pg.evaluate(ms => { Object.assign(__s, { mode: 'real', gaps: [], main: [], fresh: 0 }); return new Promise(r => setTimeout(() => { __s.mode = ''; r(__s); }, ms)); }, secs * 1000), use = [];
    for (let i = 0; i < secs * 4 - 1; i++) { await new Promise(r => setTimeout(r, 230)); use.push(busy()); }
    const s = await run, M = stat(s.main), G = stat(s.gaps), info = await pg.evaluate('spikeInfo'), late = s.gaps.filter(g => g > 20).length;
    console.log(`${name.padEnd(26)} new ${(1000 * s.fresh / s.gaps.reduce((a, b) => a + b, 0)).toFixed(1).padStart(5)} a second   late ${(100 * late / s.gaps.length).toFixed(1).padStart(5)}%  longest ${f1(G[2])}   gpu busy ${stat(use)[0].toFixed(0).padStart(3)}%   main ${f1(M[0])} ${f1(M[1])}   ${ok ? '' : 'NOT COMPLETE '}scale=${info.match(/scale=(\S+)/)?.[1]} aa=${info.match(/aa=(\S+)/)?.[1]} s=${info.match(/ s=(\S+)/)?.[1]} cap=${info.match(/cap=(\S+)/)?.[1]} level=${info.match(/level=(\S+)/)?.[1]} shaders=${info.match(/shaders=(\S+)/)?.[1]}`);
    const slow = await pg.evaluate('globalThis.slowFrames ?? ""'); if (slow) fs.writeFileSync(path.join(out, name + '-slow.txt'), slow);
    if (!process.env.NOSHOT) await pg.screenshot({ path: path.join(out, name + '.png') });
  };
  const quick = async (name, ok) => {
    if (process.env.VSYNC) return real(name, ok);
    const pg = page, s = await pg.evaluate((ms) => { Object.assign(__s, { mode: 'free', free: [], main: [], gpu: [] }); return new Promise(r => setTimeout(() => { __s.mode = ''; r(__s); }, ms)); }, secs * 1000), Y = stat(s.free), M = stat(s.main), G = stat(s.gpu), info = await pg.evaluate('spikeInfo');
    console.log(`${name.padEnd(26)} ${String(s.free.length).padStart(5)} frames   a new one every ${f1(Y[0])}  p50 ${f1(s.free.slice().sort((a, b) => a - b)[s.free.length >> 1])}  p95 ${f1(Y[1])}   main ${f1(M[0])}   ${ok ? '' : 'NOT COMPLETE '}scale=${info.match(/scale=(\S+)/)?.[1]} aa=${info.match(/aa=(\S+)/)?.[1]} s=${info.match(/ s=(\S+)/)?.[1]} ${info.match(/encode=.*/)?.[0]}`);
    if (!process.env.NOSHOT) await pg.screenshot({ path: path.join(out, name + '.png') });
    const odd = [...new Set(logs)].filter(l => !/404/.test(l)); if (odd.length) console.log('  console:', odd.join('\n    ').slice(0, 800));
  };
  for (const c of cases) {
    const i = c.indexOf('='), name = c.slice(0, i), query = c.slice(i + 1);
    // name=~level:low;off:shadows  changes the last page (opened with &trial=) instead of loading it again.
    if (query.startsWith('~')) {
      const change = () => page.evaluate(v => { globalThis.trial = v; }, query.slice(1));
      // At 60 a second the change comes after half a second, so "longest" shows a stall it causes, such as at dusk.
      if (process.env.VSYNC) { setTimeout(change, 500); await real(name, true); continue; }
      await change(); await new Promise(r => setTimeout(r, 1200)); await quick(name, true); continue;
    }
    if (page) await page.close(); if (twin) await twin.close(); twin = null; logs = [];
    // TWIN=1 with VSYNC=1: the same drive in a second page at the same time, so the graphics chip has twice the work.
    // With CPU=1.75 that stands for an M1 on an M4: all of the frame, not only its pixels, costs what it would there.
    if (process.env.TWIN) { twin = await b.newPage(); if (process.env.CPU) await twin.emulateCPUThrottling(+process.env.CPU); await twin.goto(`http://127.0.0.1:${srv.address().port}/?${query}`); }
    const pg = page = await b.newPage();
    pg.on('pageerror', e => logs.push('PAGEERROR ' + e.message)); pg.on('console', m => { if (m.type() === 'error') logs.push(m.text()); });
    await pg.evaluateOnNewDocument(() => {
      const gls = globalThis.__gls = new Set(), S = globalThis.__s = { main: [], gpu: [], sync: [], free: [], mode: '' };
      for (const C of [HTMLCanvasElement, OffscreenCanvas]) { const g = C.prototype.getContext; C.prototype.getContext = function (t, ...a) { const x = g.call(this, t, ...a); if (x && t === 'webgl2') gls.add(x); return x; }; }
      const drain = () => { const p = new Uint8Array(4); for (const x of gls) { const f = x.getParameter(x.READ_FRAMEBUFFER_BINDING), b = x.getParameter(x.PIXEL_PACK_BUFFER_BINDING); x.bindBuffer(x.PIXEL_PACK_BUFFER, null); x.bindFramebuffer(x.READ_FRAMEBUFFER, null); x.readPixels(0, 0, 1, 1, x.RGBA, x.UNSIGNED_BYTE, p); x.bindFramebuffer(x.READ_FRAMEBUFFER, f); x.bindBuffer(x.PIXEL_PACK_BUFFER, b); } };
      const raf = window.requestAnimationFrame.bind(window), open = []; let last = 0;
      const poll = () => { for (let k = 0; k < open.length; k++) { const [x, e, q] = open[k]; if (!x.getQueryParameter(q, x.QUERY_RESULT_AVAILABLE)) break; const bad = x.getParameter(e.GPU_DISJOINT_EXT), t = x.getQueryParameter(q, x.QUERY_RESULT) / 1e6; x.deleteQuery(q); open.splice(k--, 1); if (!bad && S.mode === 'sync' && t > 0) S.gpu.push(t); } };
      // In 'free' the page is driven from here, not by the browser's own clock, which holds quick frames back to
      // 60 a second now and then. Two frames are always on their way, so the GPU never rests or clocks down.
      const queue = [], fences = [], pipe = new MessageChannel(); let pumping = false;
      const pump = () => {
        if (S.mode !== 'free' && !fences.length) { pumping = false; for (const f of queue.splice(0)) raf(f); return; }
        const gl = [...gls][0], done = f => { const s = gl.clientWaitSync(f, 0, 0); return s === gl.ALREADY_SIGNALED || s === gl.CONDITION_SATISFIED; };
        while (fences.length && done(fences[0])) { gl.deleteSync(fences.shift()); }
        if (S.mode === 'free' && fences.length < 2 && queue.length) { for (const f of queue.splice(0)) f(performance.now()); fences.push(gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0)); gl.flush(); }
        pipe.port2.postMessage(0);
      };
      pipe.port1.onmessage = pump;
      const next = f => { if (S.mode !== 'free' && !pumping) return raf(f); queue.push(f); if (!pumping) { pumping = true; pipe.port2.postMessage(0); } return 0; };
      window.requestAnimationFrame = f => next(t => {
        const f0 = globalThis.spikeFrames, qs = [];
        if (S.mode === 'sync') { poll(); for (const x of gls) { const e = x.__e ??= x.getExtension('EXT_disjoint_timer_query_webgl2'); if (e) { const q = x.createQuery(); x.beginQuery(e.TIME_ELAPSED_EXT, q); qs.push([x, e, q]); } } }
        const a = performance.now(); f(t); const z = performance.now();
        for (const [x, e, q] of qs) { x.endQuery(e.TIME_ELAPSED_EXT); open.push([x, e, q]); }
        if (!S.mode) last = 0; if (globalThis.spikeFrames === f0 || !S.mode) return;
        // A frame that only shows the last picture again is not a frame.
        const held = globalThis.heldFrames, fresh = held === S.held; S.held = held;
        if (S.mode === 'real') { if (last) { S.gaps.push(t - last); S.fresh += fresh; } last = t; if (fresh) S.main.push(z - a); return; }
        if (S.mode === 'free') { if (fresh && last) S.free.push(a - last); if (fresh || !last) last = a; } else last = 0;
        if (S.mode !== 'sync') { if (fresh) S.main.push(z - a); } else { drain(); S.sync.push(performance.now() - z); }
      });
    });
    if (process.env.CPU) await pg.emulateCPUThrottling(+process.env.CPU); // 1.75 stands for an M1 on an M4
    const t0 = Date.now();
    await pg.goto(`http://127.0.0.1:${srv.address().port}/?${query}`);
    const ok = await pg.waitForFunction('globalThis.spikeFrames > 30 && / pending=0 /.test(globalThis.spikeInfo ?? "")', { timeout: 60000, polling: 200 }).then(() => 1, () => 0);
    console.log(`  ${name}: complete after ${((Date.now() - t0) / 1000).toFixed(1)} s`);
    await new Promise(r => setTimeout(r, 1500));
    const run = (mode, ms) => pg.evaluate((mode, ms) => { __s.mode = mode; return new Promise(r => setTimeout(() => { __s.mode = ''; r(__s); }, ms)); }, mode, ms);
    // QUICK=1: only how often a new picture comes with nothing waited for. The GPU is kept busy, so it runs
    // at full speed, and everything it does counts, including Flutter's and the browser's own drawing.
    if (process.env.QUICK) { await quick(name, ok); continue; }
    await run('sync', secs * 1000);
    // Tracing slows the page a little, so it only gives the shares of the browser's own threads.
    await pg.tracing.start({ categories: ['toplevel', '__metadata'] });
    const n0 = await pg.evaluate('spikeFrames'); await run('sync', 1000); const n1 = await pg.evaluate('spikeFrames');
    const ev = JSON.parse(Buffer.from(await pg.tracing.stop()).toString()).traceEvents, names = {}, busy = {};
    for (const e of ev) if (e.name === 'thread_name') names[e.pid + ':' + e.tid] = e.args.name;
    for (const e of ev) if (e.ph === 'X' && /RunTask|ThreadPool_RunTask/.test(e.name)) { const k = names[e.pid + ':' + e.tid] ?? '?'; busy[k] = (busy[k] ?? 0) + (e.tdur ?? e.dur) / 1000; }
    await pg.evaluate(() => { __s.main = []; }); const s = await run('free', secs * 1000);
    const n = n1 - n0, per = k => (busy[k] ?? 0) / n, rest = Object.entries(busy).filter(([k]) => !/CrGpuMain|DedicatedWorker|CrRendererMain/.test(k)).sort((a, b) => b[1] - a[1]);
    const M = stat(s.main), G = stat(s.gpu), Y = stat(s.sync), F = stat(s.free), info = await pg.evaluate('spikeInfo');
    const raster = Object.entries(busy).filter(([k]) => /DedicatedWorker/.test(k)).reduce((a, [, v]) => a + v, 0) / n;
    const fresh = stat(s.free)[0];
    const row = { fresh, name, query, ok, frames: s.main.length, main: M, gpu: G, sync: Y, free: F, gpuproc: per('CrGpuMain'), renderer: per('CrRendererMain'), raster, rest: rest.slice(0, 5).map(([k, v]) => [k, v / n]), info };
    rows.push(row); fs.writeFileSync(path.join(out, 'cost.json'), JSON.stringify(rows, null, 1));
    const pick = k => info.match(new RegExp(`\\b${k}=(\\S+)`))?.[1];
    console.log(`${name.padEnd(26)} ${String(s.main.length).padStart(5)}  ${f1(M[0])} ${f1(M[1])}   ${f1(G[0])} ${f1(G[1])}   ${f1(Y[0])} ${f1(Y[1])}   ${f1(row.gpuproc)} ${f1(raster)} ${f1(rest.reduce((a, [, v]) => a + v, 0) / n)}   ${f1(fresh)}   ${ok ? '' : 'NOT COMPLETE '}scale=${pick('scale')} aa=${pick('aa')} draws=${pick('draws')} encode=${pick('encode')} s=${pick('s')} mph=${pick('mph')}`);
    if (!process.env.NOSHOT) await pg.screenshot({ path: path.join(out, name + '.png') });
    if (logs.length) console.log('  console:', [...new Set(logs)].slice(0, 4).join('\n    ').slice(0, 800));
  }
  const g = await b.newPage(); console.log('GPU:', await g.evaluate(() => { const x = document.createElement('canvas').getContext('webgl2'); return x.getParameter(x.getExtension('WEBGL_debug_renderer_info').UNMASKED_RENDERER_WEBGL) + (x.getExtension('EXT_disjoint_timer_query_webgl2') ? ' (timer ok)' : ' (NO TIMER)'); }));
} finally { await closeBrowser(b); srv.close(); }
