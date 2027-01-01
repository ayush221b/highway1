// On the website the game's files travel in a few compressed packs, made by tool/site/pack.py. This hands each file to
// the game as if it had been downloaded by itself. Without packs.json next to the game, nothing here does anything.
(() => {
  const root = new URL('.', document.baseURI), web = window.fetch.bind(window);
  const types = {json: 'application/json', wasm: 'application/wasm', png: 'image/png', jpg: 'image/jpeg', webp: 'image/webp', mp3: 'audio/mpeg', m4a: 'audio/mp4'};
  const flat = blob => new Response(blob.stream().pipeThrough(new DecompressionStream('deflate-raw'))).arrayBuffer();
  const open = [
    blob => blob.arrayBuffer(),
    flat,
    async blob => { // heights
      const q = new Uint8Array(await flat(blob)), n = Math.round(Math.sqrt(q.length / 2)), all = n * n, out = new Uint16Array(all);
      for (let j = 0, k = 0; j < n; j++) for (let i = 0, row = 0; i < n; i++, k++) { const z = q[k] | q[k + all] << 8; row += z >> 1 ^ -(z & 1); out[k] = row + (j ? out[k - n] : 0); }
      return out.buffer;
    },
    async blob => { // ground cover
      const q = new Uint8Array(await flat(blob)), all = 65536, out = new Uint8Array(all * 4), v = [0, 1, 2].map(() => new Uint8Array(all));
      for (let c = 0; c < 3; c++) for (let j = 0, k = 0; j < 256; j++) for (let i = 0, row = 0; i < 256; i++, k++) { row += q[c * all + k]; v[c][k] = row + (j ? v[c][k - 256] : 0); }
      for (let k = 0; k < all; k++) { const g = v[0][k]; out[k * 4] = v[1][k] + g; out[k * 4 + 1] = g; out[k * 4 + 2] = v[2][k] + g; out[k * 4 + 3] = q[3 * all + k]; }
      return out.buffer;
    },
  ];

  const records = async (blob, n) => {
    const q = new Uint8Array(await flat(blob)), many = Math.floor(q.length / n), out = new Uint8Array(q.length);
    for (let c = 0, k = 0; c < n; c++) for (let i = 0, at = c, v = 0; i < many; i++, k++, at += n) out[at] = v = v + q[k] & 255;
    out.set(q.subarray(many * n), many * n); return out.buffer;
  };

  /** One pack. Its files can be used as they come in, before the whole of it is here. */
  class Pack {
    constructor([name, size]) { this.name = name; this.size = size; this.got = 0; this.used = 0; }
    get(file) {
      this.used = performance.now(); this.loading ??= this.load().catch(e => { this.failed(e); });
      return this.files?.get(file) ? this.files.get(file) : new Promise((yes, no) => (this.files ? yes(null) : (this.asked ??= []).push([file, yes, no])));
    }
    failed(e) { this.loading = this.files = undefined; this.got = 0; const asked = this.asked ?? []; this.asked = []; for (const [, , no] of asked) no(e); for (const w of this.waits?.values() ?? []) w.no(e); this.waits = undefined; }
    async load() {
      const r = await web(new URL(this.name, root)); if (!r.ok) throw new Error(this.name + ': ' + r.status);
      const from = r.body.getReader(); let held = [], have = 0;
      const take = async n => { // the next n bytes, as a Blob, which the browser may keep on disk
        while (have < n) { const {value, done} = await from.read(); if (done) throw new Error(this.name + ' ended early'); held.push(value); have += value.length; this.got += value.length; this.onprogress?.(); }
        const all = new Blob(held); held = [all.slice(n)]; have -= n; return all.slice(0, n);
      };
      const long = new DataView(await (await take(4)).arrayBuffer()).getUint32(0, true), list = JSON.parse(new TextDecoder().decode(await flat(await take(long))));
      const waits = this.waits = new Map(), files = new Map();
      for (const [file] of list) { let yes, no; const p = new Promise((a, b) => { yes = a; no = b; }); p.catch(() => {}); waits.set(file, {yes, no}); files.set(file, p); }
      this.files = files; for (const [file, yes, no] of this.asked ?? []) files.has(file) ? files.get(file).then(yes, no) : yes(null); this.asked = [];
      for (const [file, method, n] of list) { waits.get(file).yes({method, blob: await take(n)}); waits.delete(file); }
      this.here = true;
    }
    drop() { if (this.here) { this.loading = this.files = this.here = undefined; this.got = 0; } }
  }

  const ready = web(new URL('packs.json', root)).then(r => r.ok ? r.json() : null).then(index => index && {packs: index.packs.map(p => new Pack(p)), where: new Map(Object.entries(index.where))}, () => null);
  const find = ({where}, name) => where.get(name) ?? where.get(name.split('.')[0]);
  window.fetch = async (what, how) => {
    const url = new URL(typeof what === 'string' ? what : what.url ?? what, document.baseURI);
    if (url.origin !== root.origin || !url.pathname.startsWith(root.pathname)) return web(what, how);
    const name = decodeURIComponent(url.pathname.slice(root.pathname.length)), all = await ready, at = all && find(all, name);
    if (at === undefined || at === null) return web(what, how);
    const pack = all.packs[at], file = await pack.get(name);
    if (!file) return new Response(null, {status: 404});
    // The road behind the car can go: the browser still has it if the driver turns round.
    const far = all.packs.filter(p => p.here && /^(road|far)-/.test(p.name)).sort((a, b) => a.used - b.used); for (const p of far.slice(0, -14)) p.drop();
    return new Response(await (file.method > 9 ? records(file.blob, file.method - 10) : open[file.method](file.blob)), {headers: {'content-type': types[name.split('.').pop()] ?? 'application/octet-stream'}});
  };
  /** Starts the first pack and tells [show] how much of it is here, 0 to 1. The rest of the game follows by itself. */
  window.loadStart = async show => {
    const all = await ready; if (!all) return;
    const first = all.packs.filter(p => p.name.startsWith('start')), size = first.reduce((n, p) => n + p.size, 0);
    for (const p of first) { p.onprogress = () => show(first.reduce((n, q) => n + q.got, 0) / size, Math.round(size / 1e6)); p.get('').catch(() => {}); }
    addEventListener('flutter-first-frame', () => setTimeout(() => { for (const p of all.packs) if (p.name.startsWith('more')) void p.get('').catch(() => {}); }, 8000), {once: true});
  };
})();
