// Holds one steering key at speed and shows how the car answers. HOLD=<ms> sets for how long. usage: node tool/key_feel.mjs <pictures dir> <metres> <mph> <build> [<build> ...]
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import puppeteer from 'puppeteer-core';
import { browserLock, closeBrowser } from './browser_lock.mjs';
const hold = +(process.env.HOLD ?? 420), [out, go, mph, ...builds] = process.argv.slice(2), R = process.env.ROUTE ?? 'route_data', wait = ms => new Promise(r => setTimeout(r, ms)); fs.mkdirSync(out, { recursive: true });
const mime = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json' };
const serve = async root => { const srv = http.createServer((q, r) => { const u = decodeURIComponent(new URL(q.url, 'http://x').pathname), route = u.startsWith('/route/'), base = path.resolve(route ? R : root); let f = path.join(base, route ? u.slice(6) : u); if (f.endsWith('/')) f += 'index.html'; if (!f.startsWith(base) || !fs.existsSync(f)) { r.writeHead(404); return r.end(); } r.writeHead(200, { 'content-type': mime[path.extname(f)] ?? 'application/octet-stream', 'cross-origin-opener-policy': 'same-origin', 'cross-origin-embedder-policy': 'credentialless' }); fs.createReadStream(f).pipe(r); }); await new Promise(r => srv.listen(0, '127.0.0.1', r)); return srv; };
await browserLock();
const b = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', '--window-size=1720,720'], defaultViewport: { width: 1720, height: 720 } });
try {
  for (const root of builds) {
    const srv = await serve(root), c = await b.createBrowserContext(), p = await c.newPage(), name = path.basename(path.resolve(root)), st = async () => JSON.parse(await p.evaluate(() => globalThis.gameState ?? '{}'));
    await p.goto(`http://127.0.0.1:${srv.address().port}/?go=${go}&hour=15&weather=clear&view=chase`); const t0 = Date.now(); while ((await st()).phase !== 'driving' && Date.now() - t0 < 40000) await wait(100); await wait(1500);
    await p.keyboard.down('ArrowUp'); while (+(await st()).mph < +mph && Date.now() - t0 < 60000) await wait(20);
    const from = await st(), t = Date.now(), line = []; await p.keyboard.down('ArrowRight');
    const shot = async (n) => p.screenshot({ path: path.join(out, `${name}-${n}.jpg`), type: 'jpeg', quality: 88 });
    while (Date.now() - t < hold) { await wait(60); line.push([Date.now() - t, +((await st()).off - from.off).toFixed(2)]); } await shot('hold');
    await p.keyboard.up('ArrowRight'); await p.keyboard.up('ArrowUp'); await p.keyboard.down('ArrowDown'); await wait(550); await shot('brake'); await p.keyboard.up('ArrowDown');
    console.log(name, 'at', from.mph, 'mph, sideways after the key went down (ms, m):', JSON.stringify(line)); await c.close(); srv.close();
  }
} finally { await closeBrowser(b); }
