// Plays the built game with real key presses and checks what happens. usage: node tool/play_test.mjs <build> <shots dir>
import { at } from './route/places.mjs';
import { browserLock, closeBrowser } from './browser_lock.mjs';
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import puppeteer from 'puppeteer-core';
const [root, out] = process.argv.slice(2); fs.mkdirSync(out, { recursive: true });
const mime = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json' };
const srv = http.createServer((q, r) => { const u = decodeURIComponent(new URL(q.url, 'http://x').pathname), inRoute = u.startsWith('/route/'), base = inRoute ? path.resolve(process.env.ROUTE ?? 'route_data') : path.resolve(root); let f = path.join(base, inRoute ? u.slice(6) : u); if (f.endsWith('/')) f += 'index.html'; if (!f.startsWith(base) || !fs.existsSync(f)) { r.writeHead(404); return r.end(); } r.writeHead(200, { 'content-type': mime[path.extname(f)] ?? 'application/octet-stream', 'cross-origin-opener-policy': 'same-origin', 'cross-origin-embedder-policy': 'credentialless' }); fs.createReadStream(f).pipe(r); }).listen(0, '127.0.0.1'); await new Promise(r => srv.once('listening', r));
await browserLock();
const b = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', '--window-size=1600,900', '--autoplay-policy=no-user-gesture-required'], defaultViewport: { width: 1280, height: 720 } });
let bad = 0; const ok = (name, pass, note = '') => { if (!pass) bad++; console.log(pass ? 'ok  ' : 'FAIL', name, note); }; const wait = ms => new Promise(r => setTimeout(r, ms));
let missingGround = false, delayGround = false;
const waiting = [], external = [], errors = [];
const url = `http://127.0.0.1:${srv.address().port}/`;
async function openPage() {
  const page = await b.newPage();
  // Reapply the download directory when the previous renderer closes.
  const cdp = await page.createCDPSession();
  await cdp.send('Browser.setDownloadBehavior', {behavior: 'allow', downloadPath: path.resolve(out)});
  page.on('pageerror', e => errors.push(e.message.slice(0, 200)));
  page.on('console', m => {
    const text = m.text();
    if (missingGround && /Ground missing at the start/.test(text)) return;
    if (/failed|could not|did not/i.test(text) && !/404/.test(text)) errors.push(text.slice(0, 200));
  });
  await page.setRequestInterception(true);
  page.on('request', r => {
    if (/^https?:/.test(r.url()) && !r.url().startsWith(url)) {
      external.push(r.url());
      void r.abort();
    } else if (missingGround && r.url() === url + 'route/index.json') {
      void r.respond({status: 200, contentType: 'application/json', body: '{"near":[],"far":[]}'});
    } else if (delayGround && r.url().endsWith('.h')) waiting.push(r);
    else void r.continue();
  });
  return page;
}
try {
  let p = await openPage();
  const st = async () => JSON.parse(await p.evaluate(() => globalThis.gameState ?? '{}')), until = async (f, ms = 30000) => { const t = Date.now(); let s; do { s = await st(); if (f(s)) return s; await wait(120); } while (Date.now() - t < ms); return s; };
  const shot = n => p.screenshot({ path: path.join(out, n + '.jpg'), type: 'jpeg', quality: 80 }), hold = async (k, ms) => { await p.keyboard.down(k); await wait(ms); await p.keyboard.up(k); }, press = async (...k) => { for (const x of k) { await p.keyboard.press(x); await wait(260); } };
  // Everything goes through the arrow keys, by the name of what is selected.
  const selected = () => p.evaluate(() => globalThis.selected ?? '');
  const pick = async (name, enter = true) => {
    await wait(250);
    for (let i = 0; i < 90 && (await selected()) !== name; ++i) {
      await p.keyboard.press('ArrowDown');
      await wait(25);
    }
    if ((await selected()) !== name) throw Error(`The arrow keys never reach ${name}, only ${await selected()}`);
    if (enter) await p.keyboard.press('Enter');
  };
  // Enter opens a place, with the best way to travel there selected.
  const goNow = async place => {
    await pick(place);
    await wait(250);
    if (!/^Go /.test(await selected())) await p.keyboard.press('ArrowRight');
    await wait(120);
    if (!/^Go /.test(await selected())) throw Error(`No way to go to ${place} now: ${await selected()}`);
    await p.keyboard.press('Enter');
  };
  const phase = (name, ms = 5000) => until(s => s.phase === name, ms);
  const screen = (name, ms = 5000) => until(s => s.screen === name, ms);
  const events = name => p.evaluate(name =>
    JSON.parse(localStorage.getItem('highway1.log') ?? '[]').filter(e => e.event === name), name);
  await p.goto(url);
  await screen('opening', 60000);
  await wait(3000);
  let s = await st();
  ok('opening waits for a key', s.screen === 'opening' && s.phase === 'opening' &&
    (await events('opening')).length === 0, JSON.stringify(s));
  await shot('opening-wait');
  await press('Space');
  const started = await st();
  await wait(3300);
  s = await st();
  ok('first key plays the opening', s.screen === 'opening' &&
    s.phase === 'opening' && s.s > started.s, JSON.stringify(s));
  await shot('opening-play');
  await press('KeyK');
  s = await screen('start');
  const film = (await events('opening')).at(-1);
  // Only the time after the first key should count towards playback.
  ok('another key skips the film to the start menu', s.screen === 'start' &&
    s.phase === 'menu' && film?.end === 'skipped' && film.seconds >= 2 &&
    film.seconds <= 5, JSON.stringify(film));
  await wait(1500);
  await shot('1-start');
  const a = await st();
  await wait(1500);
  ok('the car drives itself behind the menu', (await st()).s > a.s);
  // Vista Point is already loaded behind the menu. Choose a distant,
  // uncached first drive so help closes while terrain is still outstanding.
  await pick('Choose a place');
  await screen('places');
  delayGround = true;
  await goNow('Pacifica');
  s = await screen('controls');
  ok('controls are shown on the first drive', s.screen === 'controls', JSON.stringify(s));
  await shot('2-first');
  await press('Escape');
  await wait(550);
  s = await st();
  ok('closing help waits for the destination', waiting.length > 0 && s.phase === 'travelling' && s.screen === 'driving', JSON.stringify(s));
  delayGround = false;
  await Promise.all(waiting.splice(0).map(r => r.continue()));
  s = await phase('driving', 30000);
  ok('first destination loads after help', s.phase === 'driving' &&
    Math.abs(s.s - at('Pacifica')) < 60, JSON.stringify(s));
  await press('Escape');
  await screen('pause');
  await pick('Choose a place');
  await screen('places');
  await goNow('Vista Point');
  s = await phase('driving', 30000);
  ok('driving from Vista Point', s.phase === 'driving' && s.s < at('Vista Point', 200), JSON.stringify(s));
  // Sample the steering tap before reaching the bend at the merge.
  await p.keyboard.down('ArrowUp');
  await wait(1800);
  const a0 = (await st()).off;
  await wait(1000);
  const a1 = (await st()).off;
  await hold('ArrowRight', 400);
  await wait(600);
  const turned = (await st()).off - a1 - (a1 - a0);
  ok('a tap steers right gently', turned > .1 && turned < 5, `${turned.toFixed(1)} m further than before`);
  await wait(1200);
  s = await st();
  ok('accelerates', s.mph > 25, `${s.mph} mph after 5 s`);
  await shot('3-drive');
  await p.keyboard.up('ArrowUp');
  const v = (await st()).mph; await hold('ArrowDown', 2600); s = await st(); ok('brakes', s.mph < v * .6, `${v} to ${s.mph} mph`); await wait(300); await hold('ArrowDown', 2500); s = await st(); ok('reverses after stopping', s.gear === -1 || s.mph < -1, JSON.stringify(s));
  for (const want of ['near', 'inside', 'bonnet', 'chase']) { await press('KeyC'); s = await until(s => s.view === want, 3000); ok('camera ' + want, s.view === want); if (want === 'inside') { await wait(500); await shot('4-inside'); } }
  await press('Escape'); s = await until(s => s.screen === 'pause', 4000); ok('pauses', s.phase === 'paused'); await wait(400); await shot('5-pause'); const held = await st(); await wait(900); ok('stays still while paused', Math.abs((await st()).s - held.s) < .01); await press('Escape'); s = await until(s => s.phase === 'driving', 4000); ok('resumes', s.phase === 'driving');
  const beforeReset = (await events('drive_start')).length;
  await press('KeyR');
  s = await until(s => s.phase === 'driving' && Math.abs(s.mph) < 3 && Math.abs(s.off) < 1.2, 7000);
  ok('back on the road', s.phase === 'driving' && Math.abs(s.off) < 1.2 && Math.abs(s.mph) < 3 &&
    (await events('drive_start')).length === beforeReset + 1, JSON.stringify(s));
  await press('KeyP');
  s = await screen('photo');
  ok('photo mode', s.phase === 'photo');
  await shot('photo');
  await press('KeyH', 'Enter');
  const pictureDeadline = Date.now() + 5000;
  while (!(await events('photo_saved')).length && Date.now() < pictureDeadline) await wait(100);
  ok('hidden photo controls save a picture', (await events('photo_saved')).length === 1);
  await press('Escape');
  s = await screen('pause');
  ok('leaving photo goes back to pause', s.phase === 'paused');
  await pick('Settings');
  s = await screen('settings');
  ok('settings keep the car paused', s.phase === 'paused' && s.screen === 'settings');
  await p.setViewport({width: 844, height: 390});
  await wait(450);
  await shot('settings-small');
  await press('ArrowRight');
  ok('metric setting saved', await p.evaluate(() => localStorage.getItem('highway1.units') === 'metric'));
  await press('ArrowDown', 'ArrowDown', 'ArrowRight');
  ok('steering help switched off', await p.evaluate(() => localStorage.getItem('highway1.steeringHelp') === 'false'));
  await press('ArrowRight');
  await press('ArrowDown', 'ArrowRight');
  ok('manual transmission selected', await p.evaluate(() => localStorage.getItem('highway1.automatic') === 'false'));
  await press('ArrowDown', 'ArrowDown', 'ArrowDown', 'ArrowDown', 'ArrowRight');
  ok('blue paint is available before the first stamp',
    await p.evaluate(() => localStorage.getItem('highway1.colour') === 'blue') &&
    (await events('colour')).at(-1)?.name === 'blue');
  // Camera distance, field of view, traffic, time, weather, quality, volume, film.
  for (let i = 0; i < 8; i++) await press('ArrowDown');
  await press('ArrowRight');
  ok('Opening film can be switched off for later visits',
    await p.evaluate(() => localStorage.getItem('highway1.openingFilm') === 'false'));
  await press('Escape');
  s = await screen('pause');
  ok('settings return to pause', s.phase === 'paused' && s.screen === 'pause');
  await shot('pause-small');
  await press('Escape');
  await phase('driving');
  await press('KeyQ', 'KeyQ');
  s = await until(s => s.gear === -1, 3000);
  ok('manual shifts through neutral to reverse', s.gear === -1, JSON.stringify(s));
  await press('KeyE', 'KeyE');
  s = await until(s => s.gear === 1, 3000);
  ok('manual shifts back to first', s.gear === 1);
  await p.keyboard.down('ArrowUp');
  await wait(350);
  await p.evaluate(() => window.dispatchEvent(new Event('blur')));
  s = await screen('pause', 1800);
  ok('focus loss pauses with accelerator down', s.phase === 'paused' && s.screen === 'pause', JSON.stringify(s));
  if (s.screen === 'pause') {
    await press('Escape');
    await phase('driving');
    await wait(1000);
    ok('resume ignores stale accelerator', (await st()).mph < s.mph + 3);
  }
  await p.keyboard.up('ArrowUp');
  const blank = await b.newPage();
  await blank.bringToFront();
  await wait(450);
  const hidden = await p.evaluate(() => document.hidden);
  await blank.close();
  await p.bringToFront();
  s = await screen('pause', 3000);
  ok('hiding the tab pauses driving', hidden && s.screen === 'pause' && s.phase === 'paused', JSON.stringify(s));
  if (s.screen === 'pause') await press('Escape');
  await p.setViewport({width: 1280, height: 720});
  await hold('ArrowUp', 3000); await press('Escape'); await until(s => s.screen === 'pause'); const saved = (await st()).s; await p.reload(); s = await until(s => s.screen === 'start', 60000); await wait(700); await press('Enter'); s = await until(s => s.phase === 'driving'); ok('continues from the saved spot', Math.abs(s.s - saved) < 60, `${saved} and ${s.s}`);
  ok('units survive reload', await p.evaluate(() => localStorage.getItem('highway1.units') === 'metric'));
  // Block a different destination, pause and quit before its tiles arrive.
  await press('Escape');
  await screen('pause');
  await pick('Choose a place');
  s = await screen('places');
  ok('place picker opens from pause', s.screen === 'places');
  const starts = (await events('drive_start')).length;
  delayGround = true;
  await goNow('Half Moon Bay');
  s = await until(s => s.phase === 'travelling' && s.s > 1000, 3000);
  const firstTarget = s.s;
  await press('Escape');
  await screen('pause');
  await pick('Choose a place');
  await screen('places');
  await goNow('Santa Cruz');
  s = await until(s => s.phase === 'travelling' && s.s > firstTarget + 1000, 3000);
  ok('second destination supersedes the first', s.phase === 'travelling' && s.s > firstTarget + 1000 && waiting.length > 0, JSON.stringify(s));
  await press('Escape');
  await screen('pause');
  await pick('Quit to start');
  await screen('start');
  delayGround = false;
  await Promise.all(waiting.splice(0).map(r => r.continue()));
  await wait(2800);
  s = await st();
  ok('quit cancels unfinished travel', s.phase === 'menu' && s.screen === 'start' &&
    (await events('drive_start')).length === starts, JSON.stringify(s));
  await press('Enter');
  s = await phase('driving', 30000);
  ok('continue after cancelled travel', s.phase === 'driving' && Math.abs(s.s - saved) < 60, JSON.stringify(s));
  // Close each renderer before loading the next scene. The browser
  // retains the saved drive, settings and local log between pages.
  const fresh = async (query, journey = false) => {
    await p.close();
    p = await openPage();
    if (journey) {
      // The WASM module captures Date.now at startup. Advance the clock
      // faster only after loading, leaving all movement to the autopilot.
      await p.evaluateOnNewDocument(() => {
        const now = Date.now;
        let start;
        Date.now = () => start == null ? now() : start + (now() - start) * 5;
        globalThis.startStoryClock = () => { start = now(); };
      });
    }
    await p.goto(url + query);
  };
  await fresh(`?go=${at('Hearst Castle Road')}`);
  await phase('driving', 30000);
  await wait(900);
  s = await st();
  ok('last place is playable before the finish', s.phase === 'driving' && s.s > at('Hearst Castle Road', -260), JSON.stringify(s));
  await fresh(`?go=${at('Bixby Creek Bridge', -388)}&auto=1`); s = await until(s => s.phase === 'driving' && s.mph > 20, 60000); await wait(1200); await shot('6-bixby'); ok('Bixby Creek loads directly', s.phase === 'driving' && s.s > at('Bixby Creek Bridge', -988));
  await fresh(`?go=${at('Hearst Castle Road', -560)}&auto=1`); s = await until(s => s.phase === 'driving', 60000); s = await until(s => s.s < at('Lake Street') && s.phase === 'driving', 90000); ok('the end leads to a new morning in Marin', s.s < at('Lake Street') && s.hour < 9, JSON.stringify(s)); await wait(1200); await shot('7-again');
  missingGround = true;
  await fresh('');
  s = await screen('failure', 12000);
  ok('missing initial ground shows a recoverable failure', s.screen === 'failure' && (await events('start_failed')).length === 1);
  await shot('missing-ground');
  missingGround = false;
  if (s.screen === 'failure') {
    await press('Enter');
    await wait(700);
    s = await screen('start', 30000);
    ok('retry after restoring the road', s.phase === 'menu' && s.screen === 'start');
  }
  const pictures = async name => {
    for (const [width, height] of [[1720, 720], [844, 390]]) {
      await p.setViewport({width, height});
      await wait(450);
      await shot(`${name}-${width}x${height}`);
    }
  };
  const latestPhoto = place => Math.max(0, ...fs.readdirSync(out)
    .filter(f => f.startsWith('highway-1-' + place) && f.endsWith('.png'))
    .map(f => fs.statSync(path.join(out, f)).mtimeMs));
  const stamp = i => p.evaluate(i => +localStorage.getItem('highway1.leg.' + i), i);
  const openStory = async () => {
    await phase('driving', 40000);
    await press('Escape');
    await screen('pause');
    await pick('Quit to start');
    await screen('start');
    await pick('Story mode');
    s = await screen('journey');
    ok('open Story mode from the start menu', s.screen === 'journey');
  };
  const startLeg = async i => {
    await press('Enter');
    s = await phase('driving', 40000);
    const event = (await events('leg_start')).at(-1);
    ok(`start leg ${i}`, s.phase === 'driving' && event?.leg === i && !event.replay, JSON.stringify(s));
  };

  await fresh(`?go=${at('Sharp Park')}&auto=1`, true);
  await openStory();
  await startLeg(1);
  await p.evaluate(() => globalThis.startStoryClock());
  await until(s => s.mph > 20, 6000);
  await pictures('running');
  s = await screen('result', 320000);
  const first = await stamp(1);
  ok('self-driving car earns the Pacifica stamp', s.screen === 'result' &&
    first > 180 && first < 360 && (await events('leg_done')).at(-1)?.best === first, JSON.stringify(s));
  await pictures('finish');
  await p.reload();
  await openStory();
  await pictures('list');
  ok('best time survives reload', first > 0 && first === await stamp(1));
  await startLeg(2);

  // Seed only the intervening, non-photo legs covered by the route test.
  for (const [i, start, target, place] of [
    [4, at('Bean Hollow'), at('Pigeon Point'), 'Pigeon-Point'],
    [7, at('Garrapata Creek Bridge'), at('Bixby Creek Bridge'), 'Bixby-Creek-Bridge'],
  ]) {
    await p.evaluate(i => {
      const raw = localStorage.getItem('highway1.save.1');
      const slot = raw ? JSON.parse(raw) : null;
      for (const n of [2, 3, 5, 6]) {
        if (n < i) {
          localStorage.setItem('highway1.leg.' + n, '275');
          if (slot?.storyTimes) slot.storyTimes[n - 1] = 275;
        }
      }
      if (slot) localStorage.setItem('highway1.save.1', JSON.stringify(slot));
    }, i);
    await fresh(`?go=${start}&auto=1`, true);
    await openStory();
    await startLeg(i);
    await p.evaluate(() => globalThis.startStoryClock());
    if (i === 7) {
      s = await screen('result', 360000);
      ok('missing the bridge photo fails without a stamp', s.screen === 'result' &&
        (await events('leg_failed')).at(-1)?.leg === 7 && !(await stamp(7)), JSON.stringify(s));
      await pictures('failure');
      await startLeg(7);
    }
    const count = (await events('photo_saved')).length, before = latestPhoto(place);
    s = await until(s => s.screen === 'result' ||
      (s.s >= target && (i === 7 || Math.abs(s.mph) < .8)), 360000);
    ok(`photo spot on leg ${i}`, s.screen === 'driving' && s.s >= target &&
      (i === 7 ? s.hour < 20.2 : Math.abs(s.mph) < .8), JSON.stringify(s));
    await press('KeyP');
    await screen('photo');
    await press('KeyH', 'Enter');
    s = await screen('result', 7000);
    const deadline = Date.now() + 5000;
    while (latestPhoto(place) <= before && Date.now() < deadline) await wait(100);
    const done = (await events('leg_done')).at(-1);
    ok(`saving the photo stamps leg ${i}`, s.screen === 'result' &&
      latestPhoto(place) > before && (await events('photo_saved')).length === count + 1 &&
      done?.leg === i && (await stamp(i)) > 0, JSON.stringify(s));
  }
  // Trip checks: atlas (M), navigation, manual save, skip-to-next-place, arrival.
  await fresh(`?go=${at('Pigeon Point')}&dest=McWay%20Falls`);
  s = await phase('driving', 40000);
  await wait(700);
  s = await st();
  ok('navigation sets destination and offers skip on long stretch',
    s.dest === 'McWay Falls' && s.skip === 'Carmel-by-the-Sea', JSON.stringify(s));
  await press('KeyM');
  s = await screen('atlas', 4000);
  ok('M opens full-screen road atlas', s.screen === 'atlas' &&
    (await events('map')).some(e => e.open === true), JSON.stringify(s));
  await press('KeyM');
  s = await screen('driving', 4000);
  ok('M closes road atlas back to driving', s.screen === 'driving' &&
    (await events('map')).some(e => e.open === false), JSON.stringify(s));
  await press('Escape');
  await screen('pause');
  await pick('Save');
  await wait(500);
  ok('pause Save writes a manual save event',
    (await events('save')).some(e => e.how === 'manual'));
  ok('save includes the game view', await p.evaluate(() =>
    JSON.parse(localStorage.getItem('highway1.save.1'))?.picture?.startsWith('data:image/')));
  await press('Escape');
  await phase('driving');
  await press('KeyJ');
  s = await until(s => s.screen === 'travel', 5000);
  ok('skip triggers atlas travel scene', s.screen === 'travel' &&
    (await events('skip')).length > 0, JSON.stringify(s));
  s = await until(s => s.phase === 'driving' && s.screen === 'driving' && s.s > at('Carmel-by-the-Sea', -500), 30000);
  ok('skip arrives just outside Carmel', s.s > at('Carmel-by-the-Sea', -500) && s.s < at('Carmel-by-the-Sea'), JSON.stringify(s));

  // Scenic drives: from the list to the end of one, on to the next, and out again. The saved trip must not notice.
  await fresh(`?go=${at('Pigeon Point')}&auto=1&glide=70`);
  await phase('driving', 40000);
  await wait(700);
  await press('Escape');
  await screen('pause');
  await pick('Quit to start');
  await screen('start');
  await wait(900);
  const trip = () => p.evaluate(() => JSON.stringify(['save.1', 'activeSlot', 'position.gate', 'bodywork'].map(k => localStorage.getItem('highway1.' + k)))), kept = await trip();
  await pick('Scenic drives');
  s = await screen('scenic');
  ok('Scenic drives open from the start menu', s.screen === 'scenic' && (await events('scenic_list')).at(-1)?.from === 'start');
  await wait(900);
  await shot('scenic-list');
  await pick('Golden Gate Bridge');
  s = await until(s => s.phase === 'driving' && s.scenic, 40000);
  ok('a scenic drive starts at its first metre, in its own light', s.scenic === 'golden-gate-bridge' && s.s < at('Vista Point', 200) &&
    Math.abs(s.hour - 16.5) < .1 && !s.skip && (await events('scenic_start')).at(-1)?.how === 'list', JSON.stringify(s));
  s = await until(s => s.skip, 150000);
  ok('its end offers the next one and the car rolls on', s.screen === 'driving' && s.skip === 'Devil’s Slide' &&
    s.s >= at('Golden Gate Toll Plaza') && (await events('scenic_done')).at(-1)?.seconds > 20, JSON.stringify(s));
  const rolled = s.s;
  await shot('scenic-offer');
  s = await until(s => s.s > rolled + 100, 9000);
  await press('KeyJ');
  await screen('travel', 5000);
  await shot('scenic-travel');
  s = await until(s => s.phase === 'driving' && s.scenic === 'devils-slide', 40000);
  ok('the offer leads to the next drive', s.s >= at('Pacifica', 690) && s.s < at('Pacifica', 1200) && !s.skip &&
    (await events('scenic_next')).at(-1)?.to === 'devils-slide', JSON.stringify(s));
  // Out again with a gamepad: Menu, down to the last line, A.
  await p.evaluate(() => {
    const pad = { connected: true, axes: [0, 0, 0, 0], buttons: Array.from({length: 17}, () => ({value: 0})) };
    navigator.getGamepads = () => [pad];
    globalThis.padPress = async i => { pad.buttons[i].value = 1; await new Promise(r => setTimeout(r, 150)); pad.buttons[i].value = 0; await new Promise(r => setTimeout(r, 200)); };
  });
  const padPress = i => p.evaluate(i => globalThis.padPress(i), i);
  await padPress(9);
  s = await screen('pause');
  await shot('scenic-pause');
  for (let i = 0; i < 15 && (await selected()) !== 'Quit to start'; i++) await padPress(13);
  await padPress(0);
  s = await screen('start');
  ok('a gamepad pauses and quits', s.screen === 'start' && s.phase === 'menu' && !s.scenic &&
    (await events('scenic_left')).at(-1)?.drive === 'devils-slide', JSON.stringify(s));
  await wait(900);
  ok('scenic drives leave the saved trip alone', (await trip()) === kept);
  ok('the finished drive is remembered', await p.evaluate(() => localStorage.getItem('highway1.scenic') === 'golden-gate-bridge'));
  // The last of them all, from just before its end.
  await fresh('?scenic=9&run=all&left=300&auto=1');
  s = await screen('scenicEnd', 90000);
  ok('driving them all ends with a closing sheet', s.screen === 'scenicEnd' && s.phase === 'paused' &&
    (await events('scenic_all_done')).length === 1, JSON.stringify(s));
  await wait(500);
  await shot('scenic-end');
  await press('Escape');
  s = await phase('driving');
  ok('and the road goes on', s.screen === 'driving' && s.scenic === 'ragged-point' && !s.skip, JSON.stringify(s));
  ok('still nothing in the saved trip', (await trip()) === kept);

  // Drive into Pigeon Point to trigger arrival banner and discovery.
  await fresh(`?go=${at('Pigeon Point', -420)}&auto=1`);
  await phase('driving', 40000);
  s = await until(s => s.s > at('Pigeon Point', -120), 30000);
  await wait(600);
  ok('entering Pigeon Point logs arrived event',
    (await events('arrived')).some(e => e.place === 'Pigeon Point'), JSON.stringify(s));

  // Stop by the door, then visit again with the discovery already saved.
  await fresh(`?go=${221 * 1000}`);
  await phase('driving', 40000);
  await wait(600);
  ok('the hidden place reveals 221B', (await events('secret_found')).length === 1 &&
    await p.evaluate(() => localStorage.getItem('highway1.secret') === '221B'));
  await p.reload();
  s = await phase('driving', 40000);
  await wait(600);
  ok('returning to the door keeps the original discovery',
    s.phase === 'driving' && (await events('secret_found')).length === 1);
  ok('only game-server requests', external.length === 0, external.slice(0, 3).join(' '));
  const log = await p.evaluate(() => JSON.parse(localStorage.getItem('highway1.log') ?? '[]').map(e => e.event)); ok('play is logged on the device', ['game_open', 'drive_start', 'camera', 'back_on_road', 'photo_mode', 'setting', 'drive_end', 'route_finished', 'destination', 'arrived', 'skip', 'save', 'load', 'map', 'scenic_start', 'scenic_done'].every(e => log.includes(e)), [...new Set(log)].join(' ')); ok('no errors', errors.length === 0, errors.slice(0, 3).join(' | '));
} finally { await closeBrowser(b); srv.close(); } console.log(bad ? `${bad} failed` : 'all passed'); process.exit(bad ? 1 : 0);
