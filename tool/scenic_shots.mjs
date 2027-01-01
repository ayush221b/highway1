// Pictures of the scenic drives' screens in the built game: the start menu, the list, the first metres of a drive, the
// offer at its end and the closing sheet, at three sizes. The smallest one is a phone held sideways, used by touch.
// usage: node tool/scenic_shots.mjs <build> <out dir> [names]
import { browserLock, closeBrowser } from './browser_lock.mjs';
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import puppeteer from 'puppeteer-core';
const [root, out, only] = process.argv.slice(2); fs.mkdirSync(out, { recursive: true });
const mime = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.webp': 'image/webp' };
const srv = http.createServer((q, r) => { const u = decodeURIComponent(new URL(q.url, 'http://x').pathname), f = u.startsWith('/route/') ? path.join(process.env.ROUTE ?? 'route_data', u.slice(7)) : path.join(root, u.endsWith('/') ? u + 'index.html' : u); if (!fs.existsSync(f)) { r.writeHead(404); return r.end(); } r.writeHead(200, { 'content-type': mime[path.extname(f)] ?? 'application/octet-stream', 'cross-origin-opener-policy': 'same-origin', 'cross-origin-embedder-policy': 'credentialless' }); fs.createReadStream(f).pipe(r); }); await new Promise(r => srv.listen(0, '127.0.0.1', r));
const shots = {
  start: ['go=8&open=start', s => s.screen === 'start', 2500],
  list: ['go=8&open=scenic', s => s.screen === 'scenic', 2500],
  drive: ['scenic=8', s => s.phase === 'driving', 1600],
  wheel: ['scenic=8&auto=1', s => s.phase === 'driving' && s.mph > 35, 1500],
  offer: ['scenic=2&left=60&auto=1', s => s.skip, 1500],
  travel: ['scenic=2&left=60&auto=1', s => s.skip, 300, 'KeyJ'],
  end: ['scenic=9&run=all&left=200&auto=1', s => s.screen === 'scenicEnd', 900],
};
await browserLock();
const b = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'] }); let bad = 0;
try {
  for (const [width, height, touch] of [[1720, 720], [1280, 720], [844, 390, true]]) for (const [name, [query, there, settle, key]] of Object.entries(shots)) {
    if (only && !only.split(',').includes(name) || key && touch) continue;
    const p = await b.newPage(), odd = []; p.on('pageerror', e => odd.push(e.message.slice(0, 200)));
    await p.setViewport({ width, height, deviceScaleFactor: touch ? 2 : 1, hasTouch: !!touch, isMobile: !!touch });
    await p.evaluateOnNewDocument(() => { localStorage.clear(); localStorage.setItem('highway1.controls', 'seen'); localStorage.setItem('highway1.scenic', 'golden-gate-bridge,bixby-creek-bridge'); });
    await p.goto(`http://127.0.0.1:${srv.address().port}/?level=full&${query}`);
    const until = Date.now() + 90000; let s = {}; while (Date.now() < until && !there(s = JSON.parse(await p.evaluate(() => globalThis.gameState ?? '{}')))) await new Promise(r => setTimeout(r, 100));
    if (!there(s)) { bad++; console.log('FAIL', name, width, JSON.stringify(s)); }
    await new Promise(r => setTimeout(r, settle)); if (key) { await p.keyboard.press(key); await new Promise(r => setTimeout(r, 1700)); }
    await p.screenshot({ path: path.join(out, `${name}-${width}x${height}.jpg`), type: 'jpeg', quality: 84 }); console.log(name, width, odd.join(' ')); await p.close();
  }
} finally { await closeBrowser(b); srv.close(); } process.exit(bad ? 1 : 0);
