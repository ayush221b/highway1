// Capture the actual view on the road. Run after building the game, before
// bundling the atlas. Optional arguments after the build path are place names.
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import puppeteer from 'puppeteer-core';
import {browserLock} from '../browser_lock.mjs';

const [build, ...names] = process.argv.slice(2);
const route = process.env.ROUTE ?? 'route_data';
const {places} = JSON.parse(fs.readFileSync(path.join(route, 'features.json')));
// Frame views from the bridge toward the islands, and from the coast
// toward the two spans. The eye follows the road deck at the named stop.
const road = fs.openSync(path.join(route, 'road.bin'), 'r');
function at(s) {
  const sample = Buffer.alloc(20);
  fs.readSync(road, sample, 0, 20, Math.round(s / 4) * 52);
  return [sample.readDoubleLE(), sample.readFloatLE(16), sample.readDoubleLE(8)];
}
// What each place is known for: the landmark, how high to aim, how far away
// to stand on the road's side of it (negative: beyond it), how much higher,
// and the lens in degrees.
const {sites} = (d => ({sites: Array.isArray(d) ? d : d.sites ?? d}))(
  JSON.parse(fs.readFileSync('assets/world/landmarks/sites.json')));
const known = {
  'Alcatraz': ['alcatraz', 14, 3500, 40, 9],
  'Montara': ['montara', 6, 80, 9, 42],
  'Pillar Point': ['pillar', 3, 210, 44, 50],
  'Pigeon Point': ['pigeon', 14, 170, 9, 34],
  'Davenport': ['cement', 6, 230, 52, 42],
  'Moss Landing': ['stacks', 55, -420, 24, 42],
  'Point Sur': ['sur', 45, 760, 30, 22],
  'McWay Falls': ['mcway', 14, -150, 26, 46],
  'Piedras Blancas': ['blancas', 10, 260, 8, 28],
  'Elephant Seal Vista Point': ['seals', 1, 46, 8, 48],
};
// The sun behind the camera, for the views across the bay.
const starts = {'San Francisco': 9560, 'MacArthur Tunnel': 4270, 'Santa Cruz': 125300};
const hours = {'Alcatraz': 15.5, 'Angel Island': 15.5, 'Santa Cruz': 11, 'McWay Falls': 15.5,
  'Devil\u2019s Slide': 16, 'Hearst Castle': 16.6, 'San Francisco': 16.6};
// Along the sand, from the land side of it.
const beaches = JSON.parse(fs.readFileSync(path.join(route, 'beaches.json')));
function shore(b) {
  const a = b.line[Math.floor(b.line.length * .3)], c = b.line[Math.min(b.line.length - 1, Math.floor(b.line.length * .3) + 7)];
  const l = Math.hypot(c[0] - a[0], c[1] - a[1]), dx = (c[0] - a[0]) / l, dz = (c[1] - a[1]) / l;
  const side = Math.sign((b.track[0][0] - a[0]) * -dz + (b.track[0][1] - a[1]) * dx);
  return [a[0] - dz * side * 13, 5.4, a[1] + dx * side * 13, c[0] + dz * side * 10, .4, c[1] - dx * side * 10, 52];
}
function camera(p) {
  const sand = beaches.find(b => b.name === p.name);
  if (sand) return shore(sand);
  const [x, y, z] = at(p.s);
  if (known[p.name]) {
    const [id, up, away, above, lens] = known[p.name];
    const site = sites[id] ?? sites.find(v => v.name === id || v.id === id);
    const d = Math.hypot(x - site.x, z - site.z), base = Math.max(site.y ?? 0, 0);
    return [site.x + (x - site.x) / d * away, base + up + above,
      site.z + (z - site.z) / d * away, site.x, base + up, site.z, lens];
  }
  if (p.name === 'Hearst Castle') {
    const c = sites.castle ?? sites.find(v => (v.name ?? v.id) === 'castle');
    return [x, y + 9, z, c.x, c.y - 30, c.z, 6];
  }
  if (p.name === 'Devil\u2019s Slide') return [42250, 78, -157700, 42720, 48, -158120, 52];
  if (p.name === 'Golden Gate Toll Plaza') return [x + 20, y + 24, z + 85, 45893, 62, -185500, 44];
  if (p.name === 'Crissy Field') return [47250, 12, -184950, 45900, 66, -185900, 46];
  if (p.name === 'Angel Island') {
    return [x, y + 26, z, p.x, 8, p.z, 13];
  }
  if (p.name === 'Golden Gate Bridge') {
    return [x - 220, y + 104, z - 470, x, y - 18, z, 36];
  }
  if (p.name === 'Bixby Creek Bridge') {
    return [x - 130, y + 60, z - 78, x + 12, y - 24, z + 110, 42];
  }
  if (p.name === 'Marin Headlands') {
    return [x - 80, y + 95, z + 270, x - 220, y - 25, z, 50];
  }
}
const out = 'assets/atlas/places';
fs.mkdirSync(out, {recursive: true});
const mime = {'.html':'text/html', '.js':'text/javascript', '.mjs':'text/javascript',
  '.wasm':'application/wasm', '.json':'application/json'};
const server = http.createServer((req, res) => {
  const uri = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
  const data = uri.startsWith('/route/');
  const base = path.resolve(data ? route : build);
  const file = path.join(base, data ? uri.slice(6) : uri === '/' ? 'index.html' : uri);
  if (!file.startsWith(base + path.sep) || !fs.existsSync(file)) {
    res.writeHead(404);
    return res.end();
  }
  res.writeHead(200, {'content-type': mime[path.extname(file)] ?? 'application/octet-stream',
    'cross-origin-opener-policy':'same-origin', 'cross-origin-embedder-policy':'credentialless'});
  fs.createReadStream(file).pipe(res);
});
console.log('Waiting for browser');
await browserLock();
console.log('Photographing places');
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
const browser = await puppeteer.launch({
  executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  headless: true,
  args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'],
  defaultViewport: {width: 640, height: 360}
});
const failed = [];
try {
  for (const [i, place] of places.entries()) {
    if (names.length && !names.includes(place.name)) continue;
    const slug = place.name.toLowerCase().replace(/[’']/g,'').replace(/[^a-z0-9]+/g,'_').replace(/^_+|_+$/g,'');
    const page = await browser.newPage();
    const params = new URLSearchParams({bare:1, go: starts[place.name] ?? place.name, weather:'clear',
      hour: hours[place.name] ?? (beaches.some(b => b.name === place.name) ? 17.6 : undefined) ?? [15.5, 11, 16.6, 11.5, 14][i % 5], view:'chase'});
    const cam = camera(place);
    if (cam) params.set('cam',cam.join(','));
    try {
      await page.goto(`http://127.0.0.1:${server.address().port}/?${params}`);
      await page.waitForFunction(() => JSON.parse(globalThis.gameState ?? '{}').phase === 'driving',
        {timeout: 60000, polling: 100});
      // A view away from the car also needs its own surroundings built.
      await new Promise(resolve => setTimeout(resolve, cam ? 6000 : 1000));
      await page.screenshot({path: path.join(out, slug + '.jpg'), type: 'jpeg', quality: 86});
      console.log(place.name, slug);
    } catch (e) {
      failed.push(place.name);
      console.log('FAILED', place.name, String(e.message).slice(0, 120));
    }
    await page.close();
  }
} finally {
  fs.closeSync(road);
  await browser.close();
  server.close();
}
if (failed.length) process.exitCode = 1;
