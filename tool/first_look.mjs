// Opens fresh pages at places inside tunnels and among houses and photographs the first uncovered moment.
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path';
import puppeteer from 'puppeteer-core';
import { browserLock, closeBrowser } from './browser_lock.mjs';
const [build, out, ...at] = process.argv.slice(2); const route = process.env.ROUTE; fs.mkdirSync(out, {recursive: true});
const mime = {'.html':'text/html','.js':'text/javascript','.mjs':'text/javascript','.wasm':'application/wasm','.json':'application/json'};
const srv = http.createServer((q, r) => { const u = decodeURIComponent(new URL(q.url, 'http://x').pathname); const d = u.startsWith('/route/'); const f = path.join(d ? route : build, d ? u.slice(6) : u === '/' ? 'index.html' : u); if (!fs.existsSync(f)) { r.writeHead(404); return r.end(); } r.writeHead(200, {'content-type': mime[path.extname(f)] ?? 'application/octet-stream','cross-origin-opener-policy':'same-origin','cross-origin-embedder-policy':'credentialless'}); fs.createReadStream(f).pipe(r); });
await browserLock(); await new Promise(r => srv.listen(0, '127.0.0.1', r));
const b = await puppeteer.launch({executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--use-angle=metal','--enable-gpu','--ignore-gpu-blocklist'], defaultViewport: {width: 1280, height: 540}});
try { for (const s of at) { const p = await b.newPage(); const t = Date.now(); await p.goto(`http://127.0.0.1:${srv.address().port}/?go=${s}&hour=11&weather=clear&bare=1`); await p.waitForFunction(() => JSON.parse(globalThis.gameState ?? '{}').phase === 'driving', {timeout: 60000, polling: 50}); const load = Date.now() - t; await new Promise(r => setTimeout(r, 450)); await p.screenshot({path: `${out}/${String(s).replace(/\W/g,'')}.jpg`, type: 'jpeg', quality: 85}); console.log(s, 'driving after', load, 'ms'); await p.close(); } } finally { await closeBrowser(b); srv.close(); }
