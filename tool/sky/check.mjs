// Run with ROUTE set to the road data, after building lib/world/sky_demo.dart.
// node tool/sky/check.mjs build/sky [sweep|time|sheet|quality|serve]
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';

const [root, mode] = process.argv.slice(2);
const route = process.env.ROUTE;
// Set VIEW='' for the default road camera, or VIEW='speed=14' to drive.
const view = process.env.VIEW ?? 's=1080&up=1.6&bearing=181&pitch=2.5';
const types = { '.html': 'text/html', '.js': 'text/javascript',
  '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json' };

// Keep the fixture read-only. Some versions describe the same binary layout
// with a list of named fields and long type names instead of a keyed map.
function roadMetadata(file) {
  const info = JSON.parse(fs.readFileSync(file, 'utf8'));
  if (Array.isArray(info.fields)) {
    const types = { float64: 'f64', float32: 'f32', uint8: 'u8' };
    info.fields = Object.fromEntries(info.fields.map(f =>
      [f.name, { ...f, type: types[f.type] ?? f.type }]));
  }
  return JSON.stringify(info);
}

const server = http.createServer((req, res) => {
  const url = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
  const tile = url.startsWith('/route/');
  const dir = path.resolve(tile ? route : root);
  const file = path.join(dir, tile ? url.slice(7) : url === '/' ? 'index.html' : url);
  if (!file.startsWith(dir + path.sep) || !fs.existsSync(file) || !fs.statSync(file).isFile()) {
    res.writeHead(404);
    return res.end();
  }
  res.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream',
    'cross-origin-opener-policy': 'same-origin', 'cross-origin-embedder-policy': 'credentialless' });
  if (url === '/route/road.json') return res.end(roadMetadata(file));
  fs.createReadStream(file).pipe(res);
});
const browser = mode === 'serve' ? null : await (await import('puppeteer-core')).default.launch({
  executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist',
    '--disable-gpu-vsync', '--disable-frame-rate-limit', '--window-size=1920,1080'],
  defaultViewport: { width: 1920, height: 1080 },
});
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));

async function open(query, sample) {
  const page = await browser.newPage();
  page.on('pageerror', e => console.error(e.message));
  page.on('console', m => { if (m.text().includes('World failed')) console.error(m.text()); });
  if (sample) {
    query += '&measure=1';
    await page.evaluateOnNewDocument(recordFrames, sample);
  }
  await page.goto(`http://127.0.0.1:${server.address().port}/?${view}&${query}`);
  await page.waitForFunction('globalThis.spikeFrames > 30', { timeout: 40000 });
  return page;
}

// Use the same requestAnimationFrame and synchronous readback boundary as
// tool/bench.mjs. This keeps readback out of the middle of presentation.
// Sample brightness separately on the real bitmap.
function recordFrames(sample) {
  const original = OffscreenCanvas.prototype.transferToImageBitmap;
  const context = new OffscreenCanvas(160, 90).getContext('2d', { willReadFrequently: true });
  const pixel = new Uint8Array(4);
  let previous = 0, lastPair, lastLight, lastFrame;
  const frames = globalThis.recorded = [];
  function record(bitmap) {
    const frame = globalThis.spikeFrames;
    if (!(frame > 30) || frame === lastFrame) return;
    lastFrame = frame;
    const now = performance.now();
    const info = globalThis.spikeInfo;
    const pair = globalThis.skyPair;
    let light = 0;
    if (sample === 'light') {
      context.drawImage(bitmap, 0, 0, 160, 90);
      const p = context.getImageData(0, 0, 160, 90).data;
      for (let i = 0; i < p.length; i += 4) {
        light += .2126 * p[i] + .7152 * p[i+1] + .0722 * p[i+2];
      }
      light /= 160 * 90;
    }
    if (previous) frames.push({
      frame, hour: parseFloat(info.split('hour=')[1]), t: parseFloat(info.split('elapsed=')[1]),
      dt: now - previous, pair, changed: pair !== lastPair,
      cpu: globalThis.skyMicros, start: now,
      light, jump: lastLight ? 100 * Math.abs(light / lastLight - 1) : 0,
    });
    previous = now;
    lastLight = light;
    lastPair = pair;
  }
  if (sample === 'light') {
    OffscreenCanvas.prototype.transferToImageBitmap = function () {
      const bitmap = original.call(this);
      if (this.width === 1920 && this.height === 1080) record(bitmap);
      return bitmap;
    };
    return;
  }
  const contexts = new Set();
  for (const type of [HTMLCanvasElement, OffscreenCanvas]) {
    const get = type.prototype.getContext;
    type.prototype.getContext = function (name, ...options) {
      const gl = get.call(this, name, ...options);
      if (gl && name === 'webgl2') contexts.add(gl);
      return gl;
    };
  }
  function tick() {
    if (globalThis.spikeFrames > 30) {
      for (const gl of contexts) {
        const buffer = gl.getParameter(gl.PIXEL_PACK_BUFFER_BINDING);
        const target = gl.getParameter(gl.READ_FRAMEBUFFER_BINDING);
        gl.bindBuffer(gl.PIXEL_PACK_BUFFER, null);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, null);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, pixel);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, target);
        gl.bindBuffer(gl.PIXEL_PACK_BUFFER, buffer);
      }
      record();
    }
    requestAnimationFrame(tick);
  }
  requestAnimationFrame(tick);
}

async function sweep(sample, quality = false) {
  const duration = quality ? 8 : 60;
  const page = await open(quality ? 'hour=16.5&toggle=1' : 'hour=0&sweep=60', sample);
  await page.waitForFunction(t => globalThis.recorded.at(-1)?.t >= t, { timeout: 95000 }, duration);
  const frames = await page.evaluate(() => globalThis.recorded);
  const reads = await page.evaluate(start => performance.getEntriesByType('resource').filter(
    r => r.name.includes('/world/sky/') && r.responseEnd >= start).length, frames[0].start);
  console.log('Sky fetches during drive', reads,
    'max CPU update (us)', Math.max(...frames.map(f => f.cpu)));
  await page.close();
  const key = quality ? 'quality' : sample;
  fs.writeFileSync(`.work/${key}.json`, JSON.stringify(frames));
  const slowest = list => list.reduce((a, b) => a.dt > b.dt ? a : b);
  const times = frames.map(x => x.dt).sort((a,b) => a-b);
  const changes = frames.filter(x => x.changed);
  const missed = frames.at(-1).frame - frames[0].frame + 1 - frames.length;
  if (missed) console.log('Unobserved frames', missed);
  console.log(key, 'frames', frames.length, 'elapsed', frames.at(-1).t, 'p50', times[times.length>>1],
    'p99', times[Math.floor(times.length*.99)], 'max', JSON.stringify(slowest(frames)));
  if (quality) {
    const switches = frames.filter((f, i) => i && Math.floor(f.t) !== Math.floor(frames[i-1].t));
    console.log('quality switches', switches.length, 'worst', JSON.stringify(slowest(switches)));
    return;
  }
  console.log('sky changes', changes.length, 'max CPU update (us)',
    Math.max(...changes.map(f => f.cpu)), 'worst', JSON.stringify(slowest(changes)));
  if (sample === 'light') {
    if (!frames.every(x => x.light > 0)) throw Error('Blank frame');
    console.log('largest jump (%)', JSON.stringify(frames.reduce((a,b) => a.jump > b.jump ? a : b)));
  }
}

async function sheet() {
  fs.mkdirSync('.work/sheet', { recursive: true });
  for (const hour of [0, 5.25, 6, 7.5, 9.5, 12.75, 16.5, 18.5, 19.5, 20, 20.75, 21.5]) {
    for (const weather of ['clear', 'highCloud', 'marineLayer', 'rain']) {
      const page = await open(`hour=${hour}&weather=${weather}`);
      await page.waitForFunction('globalThis.spikeFrames > 85');
      await page.screenshot({ path: `.work/sheet/${hour}-${weather}.png` });
      await page.close();
    }
    console.log('Captured hour', hour);
  }
}

try {
  if (mode === 'serve') {
    console.log(`http://127.0.0.1:${server.address().port}/?${view}&hour=16.5&weather=clear`);
    await new Promise(resolve => {
      process.once('SIGINT', resolve);
      process.once('SIGTERM', resolve);
    });
  }
  if (mode === 'time') await sweep('time');
  if (!mode || mode === 'sweep') {
    await sweep('time');
    await sweep('light');
  }
  if (!mode || mode === 'quality') await sweep('time', true);
  if (!mode || mode === 'sheet') await sheet();
} finally {
  await browser?.close();
  server.close();
}
