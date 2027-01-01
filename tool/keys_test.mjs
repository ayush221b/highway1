// Goes through the game with the keyboard alone and photographs each screen. About a minute.
// usage: ROUTE=<road data> node tool/keys_test.mjs <build> <shots dir> [width height]
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path';
import puppeteer from 'puppeteer-core';
import { browserLock, closeBrowser } from './browser_lock.mjs';
const [build, out, w = 3440, h = 1440] = process.argv.slice(2), route = process.env.ROUTE ?? 'route_data';
fs.mkdirSync(out, {recursive: true});
const mime = {'.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json'};
const srv = http.createServer((q, r) => {
  const u = decodeURIComponent(new URL(q.url, 'http://x').pathname), d = u.startsWith('/route/');
  const f = path.join(d ? route : build, d ? u.slice(6) : u === '/' ? 'index.html' : u);
  if (!fs.existsSync(f)) { r.writeHead(404); return r.end(); }
  r.writeHead(200, {'content-type': mime[path.extname(f)] ?? 'application/octet-stream'}); fs.createReadStream(f).pipe(r);
});
await browserLock(); await new Promise(r => srv.listen(0, '127.0.0.1', r));
const b = await puppeteer.launch({executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', '--autoplay-policy=no-user-gesture-required'], defaultViewport: {width: +w, height: +h}});
let bad = 0; const errors = [], wait = ms => new Promise(r => setTimeout(r, ms));
const ok = (name, pass, note = '') => { if (!pass) bad++; console.log(pass ? 'ok  ' : 'FAIL', name, note); };
try {
  const p = await b.newPage(); p.on('pageerror', e => errors.push(e.message.slice(0, 200)));
  const st = async () => JSON.parse(await p.evaluate(() => globalThis.gameState ?? '{}')), sel = () => p.evaluate(() => globalThis.selected ?? '');
  const screen = async (name, ms = 6000) => { const t = Date.now(); let s; do { s = await st(); if (s.screen === name) return true; await wait(80); } while (Date.now() - t < ms); return false; };
  const press = async (...keys) => { for (const k of keys) { await p.keyboard.press(k); await wait(70); } };
  const hold = async (k, ms) => { await p.keyboard.down(k); await wait(ms); await p.keyboard.up(k); await wait(250); };
  const shot = async n => { await wait(350); await p.screenshot({path: path.join(out, n + '.jpg'), type: 'jpeg', quality: 82}); };
  const pick = async name => { for (let i = 0; i < 90 && await sel() !== name; i++) await press('ArrowDown'); const at = await sel(); if (at !== name) ok('reach ' + name, false, at); await press('Enter'); };
  await p.goto(`http://127.0.0.1:${srv.address().port}/?film=56`);
  await p.waitForFunction(() => JSON.parse(globalThis.gameState ?? '{}').screen === 'opening', {timeout: 60000});
  await p.waitForFunction(() => +JSON.parse(globalThis.gameState).film > 55, {timeout: 20000}); await shot('1-title');
  await press('KeyM'); ok('any key leaves the opening, and does no more', await screen('start') && (await wait(500), await st()).screen === 'start');
  ok('the start menu opens with a line selected', (await sel()).startsWith('Start from'), await sel()); await shot('2-start');
  await press('KeyM'); ok('M opens the map from the start menu', await screen('atlas')); await wait(500);
  const first = await sel(); await press('ArrowDown', 'ArrowDown', 'ArrowRight'); ok('arrows step along the road', await sel() !== first && (await sel()).startsWith('Map: '), `${first} to ${await sel()}`); await shot('3-map');
  await press('Digit3'); await wait(300); await shot('4-map-whole'); await press('Digit1'); await wait(200); await hold('KeyS', 500); await hold('Equal', 400); await shot('5-map-moved');
  await press('KeyL'); await wait(300); await press('ArrowDown', 'ArrowDown'); await shot('6-map-list'); await press('Escape'); ok('Esc closes the list and keeps the map', (await wait(200), await st()).screen === 'atlas');
  await press('Enter'); await wait(150); await shot('7-map-go'); ok('Enter goes to the ways to travel', /^(Drive|Go) /.test(await sel()), await sel());
  await press('Escape'); ok('Esc closes the map', await screen('start')); ok('back on the same line', (await sel()).startsWith('Start from'), await sel());
  await pick('Settings'); await screen('settings'); await press('ArrowDown', 'ArrowRight', 'ArrowRight'); await shot('8-settings');
  ok('right turns a setting up', await p.evaluate(() => localStorage.getItem('highway1.sensitivity')) === '0.6', await p.evaluate(() => localStorage.getItem('highway1.sensitivity')));
  await press('Escape'); await screen('start'); ok('settings go back to Settings', await sel() === 'Settings', await sel());
  await pick('Credits'); await screen('credits'); await shot('9-credits'); await press('Backspace'); await screen('start');
  await pick('Story mode'); await screen('journey'); await shot('10-story'); await press('Escape'); await screen('start');
  await pick('Scenic drives'); await screen('scenic'); await shot('10-scenic'); await press('Escape'); await screen('start');
  await pick('Choose a place'); await screen('places'); for (let i = 0; i < 12; i++) await press('ArrowDown'); await press('Enter'); await shot('11-places'); await press('Escape'); await screen('start');
  await pick('Start from Vista Point'); await screen('controls'); await shot('12-controls'); await press('Enter'); await screen('driving'); await p.waitForFunction(() => JSON.parse(globalThis.gameState).phase === 'driving', {timeout: 30000});
  await hold('ArrowUp', 1500); await press('KeyP'); ok('P opens photo mode', await screen('photo')); await wait(600); await shot('13-photo'); await hold('ArrowRight', 1300); await hold('Equal', 500); await wait(600); await shot('14-photo-turned');
  await press('Escape'); ok('Esc leaves for the pause menu', await screen('pause')); await shot('15-pause');
  await pick('Saved trips'); await screen('trips'); await press('ArrowRight', 'ArrowRight', 'Enter'); await wait(150); ok('deleting asks, with Cancel selected', await sel() === 'Cancel', await sel()); await shot('16-trips'); await press('Escape'); ok('Esc keeps the trip', (await wait(200), await st()).screen === 'trips' && await sel() === 'Delete', await sel());
  await press('Escape'); await screen('pause'); await press('Escape'); ok('Esc drives on', await screen('driving')); await hold('Space', 300); ok('space only brakes', (await st()).screen === 'driving');
  ok('no errors', errors.length === 0, errors.join(' | '));
} catch (e) { ok('finished', false, e.message); } finally { await closeBrowser(b); srv.close(); }
console.log(bad ? `${bad} failed` : 'all passed'); process.exit(bad ? 1 : 0);
