// Drives the built game with real keys into real things and looks at where the car ends up. usage: node tool/feel_test.mjs <build> <shots dir> [only]
import { at } from './route/places.mjs';
import { browserLock, closeBrowser } from './browser_lock.mjs';
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import puppeteer from 'puppeteer-core';
const [root, out, only] = process.argv.slice(2); fs.mkdirSync(out, { recursive: true });
const mime = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json' };
const srv = http.createServer((q, r) => { const u = decodeURIComponent(new URL(q.url, 'http://x').pathname), inRoute = u.startsWith('/route/'), base = path.resolve(inRoute ? process.env.ROUTE ?? 'route_data' : root); let f = path.join(base, inRoute ? u.slice(6) : u); if (f.endsWith('/')) f += 'index.html'; if (!f.startsWith(base) || !fs.existsSync(f)) { r.writeHead(404); return r.end(); } r.writeHead(200, { 'content-type': mime[path.extname(f)] ?? 'application/octet-stream', 'cross-origin-opener-policy': 'same-origin', 'cross-origin-embedder-policy': 'credentialless' }); fs.createReadStream(f).pipe(r); }).listen(0, '127.0.0.1'); await new Promise(r => srv.once('listening', r));
await browserLock();
const b = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', '--window-size=1720,720'], defaultViewport: { width: 1720, height: 720 } });
const wait = ms => new Promise(r => setTimeout(r, ms)); let bad = 0;
// name, start, keys held before the crash, what should be hit, view
const cases = [
  ['divider', at('Daly City', 460), ['ArrowUp', 'ArrowLeft'], ['divider']], ['rail', at('Lucia', 2920), ['ArrowUp', 'ArrowRight'], ['rail']], ['pole', at('Lake Street', 455), ['ArrowUp', 'ArrowRight'], ['pole']], ['keys', at('Bixby Creek Bridge', -588), null, null], ['wreck', at('San Gregorio', 1128), null, null],
].filter(c => !only || only.split(',').includes(c[0]));
try {
  // Street furniture can stand in front of a lamp post, so that case tries a few places along the avenue.
  const runs = cases.flatMap(c => c[0] === 'pole' ? [0, 60, 130, 210, 300].map(d => [c[0], c[1] + d, c[2], c[3]]) : [c]); let poled = false; const broken = new Set();
  for (const [n, [name, go, keys, want]] of runs.entries()) {
    if (name === 'pole' && poled) continue;
    // Every case starts with an empty save: a car wrecked in one must not be the car of the next.
    const context = await b.createBrowserContext(), p = await context.newPage(); p.on('console', m => { if (/World job failed/.test(m.text()) && !broken.has(m.text())) { broken.add(m.text()); bad++; console.log('FAIL world', m.text().slice(0, 160)); } }); if (name === 'wreck') await p.evaluateOnNewDocument(station => { if (localStorage.getItem('highway1.wreckTest')) return; localStorage.setItem('highway1.wreckTest', '1'); localStorage.setItem('highway1.position.gate', String(station)); localStorage.setItem('highway1.bodywork', '[["building",30,0,0,-2.2,0,0,1,1]]'); }, go); const st = async () => JSON.parse(await p.evaluate(() => globalThis.gameState ?? '{}'));
    await p.goto(`http://127.0.0.1:${srv.address().port}/?go=${go}&hour=15&weather=clear&view=near`);
    const t0 = Date.now(); while ((await st()).phase !== 'driving' && Date.now() - t0 < 40000) await wait(100);
    if (name === 'wreck') {
      // A saved car too broken to drive: the game must notice and offer a repair that works.
      const t = Date.now(); let s; await p.keyboard.down('ArrowUp'); do { s = await st(); await wait(100); } while (s.screen !== 'wrecked' && Date.now() - t < 12000); await p.keyboard.up('ArrowUp'); await wait(500); await p.screenshot({ path: path.join(out, 'wreck.jpg'), type: 'jpeg', quality: 85 });
      const offered = s.screen === 'wrecked'; await p.keyboard.press('Enter'); const t2 = Date.now(); do { s = await st(); await wait(100); } while (s.phase !== 'driving' && Date.now() - t2 < 20000); await p.keyboard.down('ArrowUp'); await wait(3500); s = await st(); await p.keyboard.up('ArrowUp'); const pass = offered && +s.mph > 15; if (!pass) bad++;
      console.log(pass ? 'ok  ' : 'FAIL', 'wreck', offered ? 'offers a repair' : 'was never noticed', 'and then drives at', s.mph, 'mph');
    } else if (keys) {
      let hit = null, s; await p.keyboard.down('ArrowUp'); await wait(name === 'divider' ? 3500 : 1500);
      // Track the poles 3.25 m from the lane centre at Lake Street.
      // Short presses: a fifth of a second is already a full turn of the wheel.
      if (name === 'pole') {
        const t = Date.now();
        while (Date.now() - t < 9000) {
          s = await st();
          if (s.hit === 'pole') break;
          const key = s.off < 2.9 ? 'ArrowRight' : s.off > 3.6 ? 'ArrowLeft' : null;
          if (key) {
            await p.keyboard.down(key);
            await wait(110);
            await p.keyboard.up(key);
          }
          await wait(60);
        }
      } else for (const k of keys) await p.keyboard.down(k);
      const t = Date.now(); while (Date.now() - t < 7000) { s = await st(); if (want.includes(s.hit)) { hit = s; break; } await wait(30); }
      await p.screenshot({ path: path.join(out, name + '.jpg'), type: 'jpeg', quality: 85 }); await wait(1200); s = await st(); await p.screenshot({ path: path.join(out, name + '-after.jpg'), type: 'jpeg', quality: 85 });
      for (const k of keys) await p.keyboard.up(k);
      if (name === 'pole') { poled = !!hit && +hit.before > 8; if (!poled && runs[n + 1]?.[0] === 'pole') { await context.close(); continue; } if (!poled) hit = null; }
      if (!hit) bad++; console.log(hit ? 'ok  ' : 'FAIL', name, 'hit', hit?.hit ?? s.hit, 'at', hit?.before, 'mph, then', s.mph, 'mph,', s.off, 'm from the lane, tyres', s.tyres);
    } else {
      // Taps only: hold the throttle, let the help follow the road.
      await p.keyboard.down('ArrowUp'); await wait(3000); await p.keyboard.up('ArrowUp'); let far = 0, gap = 0; const from = +(await st()).s; const t = Date.now();
      while (Date.now() - t < 12000) { const s = await st(); far = Math.max(far, Math.abs(+s.off)); for (const g of s.tyres ?? []) gap = Math.max(gap, Math.abs(g)); await p.keyboard[+s.mph < 38 ? 'down' : 'up']('ArrowUp'); await p.keyboard[+s.mph > 46 ? 'down' : 'up']('ArrowDown'); if (Math.abs(+s.off) > .7) { const k = +s.off > 0 ? 'ArrowLeft' : 'ArrowRight'; await p.keyboard.down(k); await wait(90); await p.keyboard.up(k); await wait(160); } await wait(50); }
      const s = await st(); await p.screenshot({ path: path.join(out, name + '.jpg'), type: 'jpeg', quality: 85 }); const went = +s.s - from, pass = went > 120 && far < 1.9 && gap < .05; if (!pass) bad++;
      console.log(pass ? 'ok  ' : 'FAIL', name, `drove ${went.toFixed(0)} m with keys, widest ${far.toFixed(2)} m from the lane middle, tyre gap at most ${(gap * 100).toFixed(1)} cm`);
    }
    await context.close();
  }
} finally { await closeBrowser(b); srv.close(); }
process.exit(bad ? 1 : 0);
