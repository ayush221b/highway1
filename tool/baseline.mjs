// Frame timing of an empty page, to tell a busy computer from a slow game. usage: node tool/baseline.mjs [seconds]
import { browserLock, closeBrowser } from './browser_lock.mjs';
import puppeteer from 'puppeteer-core';
await browserLock();
const b = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', '--window-size=1920,1080'] });
try { const p = await b.newPage(); await p.setContent('<canvas width=1920 height=1080></canvas>');
  const g = await p.evaluate(s => new Promise(done => { const c = document.querySelector('canvas').getContext('webgl2'), out = []; let l = 0; const end = performance.now() + s * 1000; const f = t => { c.clearColor(Math.random(), 0, 0, 1); c.clear(16384); if (l) out.push(t - l); l = t; t < end ? requestAnimationFrame(f) : done(out); }; requestAnimationFrame(f); }), +(process.argv[2] ?? 10));
  g.sort((a, b) => a - b); const q = x => g[Math.floor(x * (g.length - 1))].toFixed(1); console.log(`empty page  p50 ${q(.5)}  p95 ${q(.95)}  p99 ${q(.99)}  max ${q(1)} ms  late>20ms ${(100 * g.filter(x => x > 20).length / g.length).toFixed(1)}%`); } finally { await closeBrowser(b); }
