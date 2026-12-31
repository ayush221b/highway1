// What Auto does from the moment a drive is uncovered: the level, the cap and the new pictures in every half second.
// usage: SIZE=1440x790@2 node auto.mjs <webroot> <outdir> <seconds> name=query ...   (&card=Apple+M1 starts as on another chip)
import { browserLock, closeBrowser } from './browser_lock.mjs';
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import puppeteer from 'puppeteer-core';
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
  args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', `--window-size=${W},${H}`], defaultViewport: { width: +W, height: +H, deviceScaleFactor: +(D ?? 1) } });
try {
  for (const c of cases) {
    const i = c.indexOf('='), name = c.slice(0, i), query = c.slice(i + 1), pg = await b.newPage(); if (process.env.CPU) await pg.emulateCPUThrottling(+process.env.CPU);
    pg.on('pageerror', e => console.log('PAGEERROR', e.message));
    await pg.goto(`http://127.0.0.1:${srv.address().port}/?${query}`);
    await pg.waitForFunction('JSON.parse(globalThis.gameState ?? "{}").phase === "driving" && globalThis.stageReady', { timeout: 90000, polling: 50 }).catch(() => console.log(name, 'never ready'));
    const rows = await pg.evaluate(ms => new Promise(done => {
      const rows = [], t0 = performance.now(); let f = spikeFrames, h = heldFrames, last = t0, level = '', long = 0, was = 0;
      const tick = t => { if (was) long = Math.max(long, t - was); was = t; if (performance.now() - t0 < ms) requestAnimationFrame(tick); }; requestAnimationFrame(tick);
      const id = setInterval(() => { const now = performance.now(), i = globalThis.spikeInfo ?? '', pick = k => i.match(new RegExp(`\\b${k}=(\\S+)`))?.[1];
        rows.push([((now - t0) / 1000).toFixed(1), Math.round(((spikeFrames - f) - (heldFrames - h)) / (now - last) * 1000), pick('level'), pick('cap'), pick('scale'), Math.round(long)]); f = spikeFrames; h = heldFrames; last = now; long = 0;
        if (now - t0 > ms) { clearInterval(id); done(rows); } }, 500);
    }), +secs * 1000);
    let level = '', line = [];
    console.log(name); for (const [t, fps, l, cap, scale, long] of rows) { const now = `${l}${cap === 'null' ? '' : ' cap ' + cap} (${scale})`; if (now !== level) { if (line.length) console.log('  ' + line.join(' ')); line = [`${t}s ${now}:`]; level = now; } line.push(`${fps}${long > 40 ? `[${long}ms]` : ''}`); } console.log('  ' + line.join(' '));
    const log = await pg.evaluate(() => JSON.parse(localStorage.getItem('highway1.log') ?? '[]').filter(e => e.event === 'frame_rate' || e.event === 'speed_check')); for (const e of log.slice(-6)) console.log('  log', JSON.stringify(e));
    const said = await pg.evaluate('globalThis.speedCheck ?? ""'); if (said) console.log(said.split('\n').map(l => '  | ' + l).join('\n'));
    await pg.screenshot({ path: path.join(out, name + '.png') }); await pg.evaluate(() => localStorage.clear()); await pg.close();
  }
} finally { await closeBrowser(b); srv.close(); }
