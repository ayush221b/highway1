// From the project root:
//   npm install --prefix tool puppeteer-core
//   flutter build web --wasm --no-web-resources-cdn -t lib/audio/demo.dart
//   node tool/audio_check.mjs [build/web]
import { browserLock, closeBrowser } from './browser_lock.mjs';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import { createRequire } from 'node:module';
import path from 'node:path';

const require = createRequire(import.meta.url);
const puppeteer = require('puppeteer-core').default;
const root = path.resolve(process.argv[2] ?? 'build/web');
const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript',
  '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png' };
assert(fs.existsSync(path.join(root, 'main.dart.wasm')), 'Build lib/audio/demo.dart with --wasm first');
const server = http.createServer((request, response) => {
  const url = new URL(request.url, 'http://localhost');
  const file = path.join(root, url.pathname === '/' ? 'index.html' : decodeURIComponent(url.pathname));
  if (!file.startsWith(root + path.sep) || !fs.statSync(file, { throwIfNoEntry: false })?.isFile()) {
    response.writeHead(404).end();
    return;
  }
  response.writeHead(200, {
    'content-type': types[path.extname(file)] ?? 'application/octet-stream',
    'cross-origin-opener-policy': 'same-origin',
    'cross-origin-embedder-policy': 'credentialless',
  });
  fs.createReadStream(file).pipe(response);
});
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
const url = 'http://127.0.0.1:' + server.address().port;
fs.mkdirSync('.work', { recursive: true });
const profile = fs.mkdtempSync(path.resolve('.work/audio-chrome-'));
let browser;
try {
await browserLock();
  browser = await puppeteer.launch({
    executablePath: process.env.CHROME_PATH ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    userDataDir: profile, headless: true,
    args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', '--mute-audio'],
    defaultViewport: { width: 1280, height: 720 },
  });
  const page = await browser.newPage();
  const errors = [];
  page.on('pageerror', error => { errors.push(error.message); console.error(error); });
  page.setDefaultTimeout(15000);
  await page.evaluateOnNewDocument(() => {
    window.contexts = [];
    window.AudioContext = class extends AudioContext {
      constructor(...args) { super(...args); window.contexts.push(this); }
    };
  });
  await page.goto(url);
  await page.waitForSelector('input[type=range]');
  assert.equal(await page.$$eval('input[type=range]', inputs => inputs.length), 12);
  assert.equal(await page.evaluate(() => contexts.length), 0, 'context before gesture');
  await page.screenshot({ path: '.work/audio-demo.png' });
  const speed = await page.$('input[aria-label="Speed"]');
  await speed.click();
  const value = await speed.evaluate(input => input.valueAsNumber);
  assert(value > 0, 'slider is covered');
  await page.keyboard.press('ArrowLeft');
  assert.equal(await speed.evaluate(input => input.previousElementSibling.textContent), (value - 1) + ' km/h');
  await page.click('button');
  await page.waitForFunction(() => contexts[0]?.state === 'running' && !document.querySelector('button').disabled);
  await page.evaluate(() => contexts[0].suspend());
  await page.waitForFunction(() => contexts[0].state === 'running');
  await page.click('button');
  await page.waitForFunction(() => contexts[0].state === 'closed');
  assert.equal(await page.evaluate(() => contexts.length), 1);
  console.log('Demo: 12 sliders, gesture start, suspend/resume and disposal passed');

  await page.goto(url + '/?check');
  await page.waitForFunction(() => typeof window.offlineAudio === 'function');
  assert(await page.evaluate(() => performance.getEntriesByType('resource')
    .some(entry => entry.name.endsWith('/main.dart.wasm'))), 'Dart Wasm was not loaded');
  const result = await page.evaluate(render);
  assert.deepEqual(errors, []);
  console.table(result.pitches.map(p => Object.fromEntries(
    Object.entries(p).map(([key, value]) => [key, +value.toFixed(3)]))));
  console.table(result.metrics);
  const m = result.metrics;
  assert(result.pitches.every(p => p.errorPercent <= 3), 'dominant frequency off by more than 3%');
  assert(m.peakDbFS <= -1 && m.peakDbFS > -4, 'ceiling exceeded or limiter never exercised');
  assert(m.sweepMinRms > .05, 'quiet or missing sweep');
  assert(m.sweepMaxJump < .12, 'sample discontinuity in sweep');
  assert(m.beforePauseRms > .05 && m.afterResumeRms > .05, 'missing audio around pause');
  assert(m.fadeMs >= 140 && m.fadeMs <= 160 && m.pausedPeak <= 1e-5, 'pause did not fade to silence');
  assert(m.resumeJump < .001, 'discontinuity at resume');
  assert(m.meanUpdateMs < .1 && m.p99UpdateMs < .1, 'update took too long');
  // The beach: idle, sand, splash, wading, coughing, under water. One second each.
  await page.goto(url + '/?check'); await page.waitForFunction(() => typeof window.offlineAudio === 'function');
  const beach = await page.evaluate(water); console.table(beach);
  const [idle, sand, splash, wading, , under] = beach;
  assert(beach.every(b => b.peak < .9 && b.rms > .004), 'a beach sound is silent or clips');
  // Sand is a hiss above the engine's band: louder, and mostly brighter.
  assert(sand.rms > idle.rms * 1.06 && sand.bright > idle.bright * 2 && splash.peak > sand.peak * 1.2 && wading.rms > idle.rms * 1.2, 'sand, splash or wading cannot be heard over the engine');
  assert(under.bright < wading.bright * .35, 'under water should sound muffled');
  console.log('PASS: 20 s stereo, 48 kHz, 1,200 frames, and the beach');
} finally {
  if (browser) await closeBrowser(browser);
  server.close();
  fs.rmSync(profile, { recursive: true, force: true });
}

async function water() {
  const rate = 48000, fps = 60, parts = [['idle', {}], ['sand', { speed: 14, sand: 1 }], ['splash', { speed: 9, splash: .8, wading: .5 }], ['wading', { speed: 7, wading: .8 }], ['coughing', { speed: 2, wading: .3, coughing: true }], ['under', { speed: 0, under: 1, rpm: 0 }]];
  const context = new OfflineAudioContext(2, rate * parts.length, rate), update = window.offlineAudio(context);
  const drive = i => { const [, more] = parts[Math.min(parts.length - 1, Math.floor(i / fps))]; update({ rpm: 1500, throttle: .2, speed: 0, tireSlip: 0, offRoad: 0, impact: 0, surf: .5, rain: 0, tunnel: 0, masterVolume: 1, insideCar: false, paused: false, ...more, splash: i % fps === 3 ? more.splash ?? 0 : 0 }, 1 / fps); };
  drive(0); let next = context.suspend(1 / fps); const done = context.startRendering();
  for (let i = 1; i < fps * parts.length; i++) { await next; if (i + 1 < fps * parts.length) next = context.suspend((i + 1) / fps); drive(i); await context.resume(); }
  const d = (await done).getChannelData(0);
  return parts.map(([name], k) => { let e = 0, h = 0, peak = 0; const a = (k + .35) * rate | 0, b = (k + 1) * rate; for (let i = k * rate + 1; i < b; i++) { peak = Math.max(peak, Math.abs(d[i])); if (i > a) { e += d[i] ** 2; h += (d[i] - d[i - 1]) ** 2; } } return { name, rms: +Math.sqrt(e / (b - a)).toFixed(4), peak: +peak.toFixed(3), bright: +Math.sqrt(h / (b - a)).toFixed(5) }; });
}

// Everything below runs in Chrome. Suspend at each frame boundary so the
// production update sees a real audio clock, including its 128-frame quanta.
async function render() {
  const rate = 48000, fps = 60, seconds = 20;
  const context = new OfflineAudioContext(2, rate * seconds, rate);
  const update = window.offlineAudio(context);
  const plateaus = [900, 1100, 1350, 1600, 1900, 2200, 2600, 3000,
    3500, 4000, 4600, 5200, 5800, 6400, 7000, 7600];
  const frame = { rpm: 900, throttle: 0, speed: 0, tireSlip: 0, offRoad: 0,
    impact: 0, surf: 0, rain: 0, tunnel: 0, masterVolume: 1, insideCar: false, paused: false };
  const costs = [];
  function drive(i) {
    const t = i / fps;
    if (t < 8) {
      frame.rpm = plateaus[Math.floor(2 * t)];
      frame.throttle = t / 8;
    } else if (t < 16) {
      // Four full-throttle pulls, with abrupt RPM drops at 10, 12 and 14 s.
      const low = [900, 4200, 4700, 5100][Math.floor((t - 8) / 2)];
      frame.rpm = low + (7600 - low) * (i % 120) / 119;
      frame.throttle = 1;
      frame.speed = 9 * (t - 8);
    } else {
      frame.rpm = 6900 - 500 * (t - 16);
      frame.throttle = t < 17 ? 0 : 1;
      frame.speed = 72 - 4 * (t - 16);
      frame.tireSlip = frame.offRoad = frame.rain = frame.surf = frame.tunnel = 1;
      frame.insideCar = t >= 17.5 && t < 18.5;
      frame.impact = i === 17 * fps || i === 18.9 * fps ? 18 : frame.impact * .89;
      frame.paused = t >= 19 && t < 19.6;
    }
    const start = performance.now();
    update(frame, 1 / fps);
    const ms = performance.now() - start;
    if (t >= 8 && !frame.paused) costs.push(ms);
  }

  drive(0);
  let next = context.suspend(1 / fps);
  const rendering = context.startRendering();
  for (let i = 1; i < fps * seconds; i++) {
    await next;
    if (i + 1 < fps * seconds) next = context.suspend((i + 1) / fps);
    drive(i);
    await context.resume();
  }
  const buffer = await rendering;
  const channels = [buffer.getChannelData(0), buffer.getChannelData(1)];

  // Hann window, zero padding, radix-2 FFT. Search the entire positive
  // spectrum without giving the detector the expected engine frequency.
  function dominant(data, end) {
    const n = 65536, width = 16384;
    const re = new Float64Array(n), im = new Float64Array(n);
    for (let i = 0; i < width; i++) {
      re[i] = data[end - width + i] * (.5 - .5 * Math.cos(2 * Math.PI * i / (width - 1)));
    }
    for (let i = 1, j = 0; i < n; i++) {
      let bit = n >> 1;
      while (j & bit) { j ^= bit; bit >>= 1; }
      j |= bit;
      if (j > i) [re[i], re[j]] = [re[j], re[i]];
    }
    for (let size = 2; size <= n; size *= 2) {
      const half = size / 2;
      for (let j = 0; j < half; j++) {
        const cos = Math.cos(-2 * Math.PI * j / size), sin = Math.sin(-2 * Math.PI * j / size);
        for (let a = j; a < n; a += size) {
          const b = a + half;
          const u = re[b] * cos - im[b] * sin, v = re[b] * sin + im[b] * cos;
          re[b] = re[a] - u; im[b] = im[a] - v;
          re[a] += u; im[a] += v;
        }
      }
    }
    let best = 0, peak = 0;
    for (let i = 1; i <= n / 2; i++) {
      const power = re[i] ** 2 + im[i] ** 2;
      if (power > peak) { peak = power; best = i; }
    }
    return best * rate / n;
  }
  const pitches = plateaus.map((rpm, i) => {
    const expected = rpm * 3 / 60;
    const [left, right] = channels.map(data => dominant(data, (i + 1) * rate / 2));
    const errorPercent = 100 * Math.max(Math.abs(left - expected), Math.abs(right - expected)) / expected;
    return { rpm, expected, left, right, errorPercent };
  });

  const pause = 19 * rate, resume = Math.round(19.6 * rate);
  let peak = 0, sweepMaxJump = 0, pausedPeak = 0, fadeMs = 0, resumeJump = 0;
  let sweepMinRms = 1, beforePauseRms = 1, afterResumeRms = 1;
  for (const samples of channels) {
    function rms(start, end) {
      let energy = 0;
      for (let i = start; i < end; i++) energy += samples[i] ** 2;
      return Math.sqrt(energy / (end - start));
    }
    for (let i = 0; i < samples.length; i++) {
      const amplitude = Math.abs(samples[i]);
      if (!Number.isFinite(amplitude)) throw Error('Non-finite sample at ' + i);
      peak = Math.max(peak, amplitude);
      if (i >= 8 * rate && i < 16 * rate) {
        sweepMaxJump = Math.max(sweepMaxJump, Math.abs(samples[i] - samples[i - 1]));
      }
      if (i >= pause && i < resume) {
        if (amplitude > 1e-5) fadeMs = Math.max(fadeMs, 1000 * (i - pause) / rate);
        if (i >= pause + rate / 5) pausedPeak = Math.max(pausedPeak, amplitude);
      }
    }
    for (let i = 8 * rate; i < 16 * rate; i += rate / 10) {
      sweepMinRms = Math.min(sweepMinRms, rms(i, i + rate / 10));
    }
    resumeJump = Math.max(resumeJump, Math.abs(samples[resume] - samples[resume - 1]));
    beforePauseRms = Math.min(beforePauseRms, rms(pause - rate / 10, pause));
    afterResumeRms = Math.min(afterResumeRms, rms(resume + rate / 5, samples.length));
  }
  costs.sort((a, b) => a - b);
  return { pitches, metrics: {
    peakDbFS: 20 * Math.log10(peak), sweepMinRms, sweepMaxJump,
    beforePauseRms, fadeMs, pausedPeak, resumeJump, afterResumeRms,
    meanUpdateMs: costs.reduce((a, b) => a + b) / costs.length,
    p99UpdateMs: costs[Math.floor(.99 * costs.length)],
  } };
}
