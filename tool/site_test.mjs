// Opens the packed website build as a visitor would and counts what is downloaded. usage: node tool/site_test.mjs <pictures> [megabits a second] [address, if it is live]
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import puppeteer from 'puppeteer-core'; import { browserLock, closeBrowser } from './browser_lock.mjs';
const [out, mbit = '0', live] = process.argv.slice(2); fs.mkdirSync(out, { recursive: true }); const root = path.resolve('build/site'), wait = ms => new Promise(r => setTimeout(r, ms));
const mime = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png', '.jpg': 'image/jpeg', '.mp4': 'video/mp4' };
let files = [], bytes = 0;
const srv = http.createServer((q, r) => { const f = path.join(root, decodeURIComponent(new URL(q.url, 'http://x').pathname)), at = f.endsWith('/') ? f + 'index.html' : f; if (!at.startsWith(root) || !fs.existsSync(at)) { files.push('404 ' + q.url); r.writeHead(404); return r.end(); }
  const b = fs.readFileSync(at); files.push(path.basename(at)); bytes += b.length; r.writeHead(200, { 'content-type': mime[path.extname(at)] ?? 'application/octet-stream', 'cross-origin-opener-policy': 'same-origin', 'cross-origin-embedder-policy': 'credentialless' }); r.end(b); });
await new Promise(r => srv.listen(0, '127.0.0.1', r)); await browserLock(); let bad = 0; const ok = (n, pass, note = '') => { if (!pass) bad++; console.log(pass ? 'ok  ' : 'FAIL', n, note); };
const b = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'], defaultViewport: { width: 1600, height: 900 } });
const url = live ?? `http://127.0.0.1:${srv.address().port}/play/highway1/`, mb = () => (bytes / 1e6).toFixed(1) + ' MB in ' + files.length + ' files';
try {
  const p = await b.newPage(), errors = []; p.on('pageerror', e => errors.push(e.message)); p.on('console', m => { if (/fail|could not|did not|error/i.test(m.text())) errors.push(m.text().slice(0, 160)); });
  const c = await p.createCDPSession(); await c.send('Network.enable'); if (live) { p.on('requestfinished', async r => { files.push(r.url().split('/').pop()); }); c.on('Network.loadingFinished', e => { bytes += e.encodedDataLength; }); }
  if (+mbit) await c.send('Network.emulateNetworkConditions', { offline: false, latency: 30, downloadThroughput: +mbit * 125000, uploadThroughput: 1e6 });
  const st = async () => JSON.parse(await p.evaluate(() => globalThis.gameState ?? '{}')), until = async (f, ms) => { const t = Date.now(); let s; do { s = await st().catch(() => ({})); if (f(s)) return s; await wait(100); } while (Date.now() - t < ms); return s; };
  const t0 = Date.now(); await p.goto(url); await wait(+mbit ? 2500 : 250); const line = await p.evaluate(() => document.getElementById('much')?.textContent); await p.screenshot({ path: `${out}/loading.jpg`, quality: 80 });
  let s = await until(s => s.screen === 'opening', 120000); ok('the opening is ready', s.screen === 'opening', `${((Date.now() - t0) / 1000).toFixed(1)} s, ${mb()}, the page said "${line}"`); await p.screenshot({ path: `${out}/opening.jpg`, quality: 85 });
  ok('all from packs', !files.some(f => /\.(h|c|p|st|bl)$|^404 /.test(f)), files.filter(f => /^404 /.test(f)).join(' ')); console.log('     ' + files.join(' '));
  await p.keyboard.press('Enter'); await wait(12000); await p.screenshot({ path: `${out}/film.jpg`, quality: 85 }); console.log('     after 12 s of film', mb());
  files = []; bytes = 0; await p.goto(url + '?go=250500&auto=1&hour=11&weather=clear'); s = await until(s => s.phase === 'driving', 120000); await wait(4000); s = await st(); ok('a drive in Big Sur', s.phase === 'driving', mb()); await p.screenshot({ path: `${out}/drive.jpg`, quality: 85 });
  files = []; bytes = 0; const from = s.s; await wait(30000); s = await st(); const miles = (s.s - from) / 1609; ok('drives on', s.phase === 'driving' && miles > .1, `${miles.toFixed(2)} miles, ${mb()}`); ok('no errors', !errors.length, errors.slice(0, 4).join(' | '));
} finally { await closeBrowser(b); srv.close(); }
console.log(bad ? bad + ' failed' : 'all passed'); process.exit(bad ? 1 : 0);
