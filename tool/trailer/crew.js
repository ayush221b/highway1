// Runs inside the game's page: the shutter, the stunt driver's helpers and the camera rigs. See film.mjs.
import { shots } from './shots.js';
const V = (x, y, z) => [x, y, z], add = (a, b, k = 1) => [a[0] + b[0] * k, a[1] + b[1] * k, a[2] + b[2] * k], sub = (a, b) => add(a, b, -1), dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2], len = a => Math.hypot(...a), unit = a => add([0, 0, 0], a, 1 / (len(a) || 1)), mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t);
const clamp = (v, a, b) => Math.min(b, Math.max(a, v)), ramp = (t, a, b) => clamp((t - a) / (b - a), 0, 1), ease = (t, a = 0, b = 1) => { const x = ramp(t, a, b); return x * x * (3 - 2 * x); }, wrap = a => a - Math.round(a / (2 * Math.PI)) * 2 * Math.PI;
const turn = (q, v) => { const [x, y, z, w] = q, t = [2 * (y * v[2] - z * v[1]), 2 * (z * v[0] - x * v[2]), 2 * (x * v[1] - y * v[0])]; return [v[0] + w * t[0] + y * t[2] - z * t[1], v[1] + w * t[1] + z * t[0] - x * t[2], v[2] + w * t[2] + x * t[1] - y * t[0]]; };
/** Smooth, never repeating, about -1 to 1. */
const noise = (t, seed = 0) => (Math.sin(t * 1.93 + seed * 7.1) + Math.sin(t * 3.17 + seed * 3.3) * .7 + Math.sin(t * 5.71 + seed * 1.7) * .4) / 2.1;

let road; // the southbound line: {p, h} at any s
let line; // along the sand of Monterey State Beach, at the water's edge: {p, f, r, h} at d metres
async function loadBeach() {
  const at = (await (await fetch('/route/beaches.json')).json()).find(b => b.name.startsWith('Monterey')).line, d = [0]; for (let i = 1; i < at.length; i++) d.push(d[i - 1] + Math.hypot(at[i][0] - at[i - 1][0], at[i][1] - at[i - 1][1]));
  line = s => { let i = Math.max(1, d.findIndex(v => v > s)), a = at[i - 1], b = at[i], t = (s - d[i - 1]) / (d[i] - d[i - 1]), h = Math.atan2(b[0] - a[0], -(b[1] - a[1])); return { p: [a[0] + (b[0] - a[0]) * t, 0, a[1] + (b[1] - a[1]) * t], h, f: [Math.sin(h), 0, -Math.cos(h)], r: [Math.cos(h), 0, Math.sin(h)] }; };
}
/** The same stunt driver on the beach: [off] metres towards the sea. */
function along(c, { off = 0, speed = 25, angle = 0, firm = 7, throttle = 1 }) {
  M.d = (M.d ?? BEACH) + speed * c.dt; const here = line(M.d), to = add(here.p, here.r, off), dv = sub(add([0, 0, 0], here.f, speed), c.v), k = 1 - Math.exp(-firm * c.dt), e = wrap(here.h + angle - c.h), side = dot(sub(to, c.p), here.r), fore = dot(sub(to, c.p), here.f);
  const v = add(add(dv, here.r, clamp(side * 2, -8, 8)), here.f, clamp(fore * 1.5, -8, 8)); M.rate = c.dt > 0 ? wrap(c.h - (M.h ?? c.h)) / c.dt : 0; M.h = c.h;
  return { throttle, steer: clamp(-angle, -1, 1), push: dot(v, c.f) * k, slide: dot(v, c.r) * k, yaw: (clamp(e * 6, -4, 4) - M.rate) * (1 - Math.exp(-12 * c.dt)) };
}
const BEACH = 1150;
async function loadRoad() {
  const about = await (await fetch('/route/road.json')).json(), v = new DataView(await (await fetch('/route/road.bin')).arrayBuffer()), n = about.count, at = (i, o, wide) => wide ? v.getFloat64(i * about.stride + o, true) : v.getFloat32(i * about.stride + o, true);
  road = s => { const g = clamp(s / 4, 0, n - 1.001), i = Math.floor(g), t = g - i, a = V(at(i, 0, 1), at(i, 16), at(i, 8, 1)), b = V(at(i + 1, 0, 1), at(i + 1, 16), at(i + 1, 8, 1)), h0 = at(i, 20), h = h0 + wrap(at(i + 1, 20) - h0) * t, lanes = v.getUint8(i * about.stride + 48), split = v.getUint8(i * about.stride + 51), w = at(i, 36); return { p: mix(a, b, t), h, f: V(Math.sin(h), 0, -Math.cos(h)), r: V(Math.cos(h), 0, Math.sin(h)), lane: split ? w * (lanes / 2 - .5) : w * (lanes - .5), k: at(i, 28), w }; };
}

const M = {}; // what the driver and camera remember from one drawing to the next
/** The stunt driver: keeps the car [off] metres right of the lane's middle at [speed] m/s, its nose turned [angle] out of the way it moves. */
function hold(c, { off = 0, speed = 30, angle = 0, dir = 1, firm = 9, throttle = .8, steer, brake = 0, handbrake = 0, look = .12, wide = 9 }) {
  const here = road(c.s + dir * c.speed * look), f = add([0, 0, 0], here.f, dir), now = road(c.s), side = dot(sub(c.p, now.p), now.r), want = dir > 0 ? now.lane + off : -(now.lane + off);
  const v = add(add([0, 0, 0], f, speed), here.r, clamp((want - side) * 2.6, -wide, wide)), dv = sub(v, c.v), k = 1 - Math.exp(-firm * c.dt), heading = here.h + (dir < 0 ? Math.PI : 0) + angle, e = wrap(heading - c.h);
  const rate = (c.h - (M.h ?? c.h)); M.h = c.h; M.rate = c.dt > 0 ? wrap(rate) / c.dt : 0; const yaw = (clamp(e * 7, -5, 5) - M.rate) * (1 - Math.exp(-14 * c.dt));
  return { throttle, brake, handbrake, steer: steer ?? clamp(-angle * 1.5 + here.k * dir * 6, -1, 1), push: dot(dv, c.f) * k, slide: dot(dv, c.r) * k, yaw };
}
const place = (s, { off = 0, speed = 0, dir = 1, angle = 0 } = {}) => { const a = road(s), p = add(a.p, a.r, dir > 0 ? a.lane + off : -(a.lane + off)); return { x: p[0], y: a.p[1] + .5, z: p[2], heading: a.h + (dir < 0 ? Math.PI : 0) + angle, speed }; };

/** A camera bolted to the car: [eye] and [at] in metres right, up and back of it. */
const mount = (c, eye, at, fov, more = {}) => ({ eye: add(add(add(c.p, c.r, eye[0]), c.u, eye[1]), c.f, -eye[2]), target: add(add(add(c.p, c.r, at[0]), c.u, at[1]), c.f, -at[2]), fov, ...more });
/** A camera car that follows: it lags behind the turn, sinks under power and shakes with speed. */
function chase(c, { back = 5.2, up = 1.25, side = 0, fov = 62, lag = 5, aim = .55, shake = 1, ahead = 4, ...more }) {
  const flat = unit([c.v[0], 0, c.v[2]]), way = len(c.v) > 2 ? flat : unit([c.f[0], 0, c.f[2]]), k = M.way ? 1 - Math.exp(-lag * c.dt) : 1; M.way = unit(mix(M.way ?? way, way, k)); const r = [-M.way[2], 0, M.way[0]];
  return shaken(c, { eye: add(add(add(c.p, M.way, -back), r, side), [0, 1, 0], up), target: add(add(c.p, M.way, ahead), [0, 1, 0], aim), fov, ...more }, shake);
}
/** Hand and engine: fine shaking that grows with speed, in the eye and in where it looks. */
function shaken(c, cam, much = 1) {
  const v = clamp(c.speed / 60, 0, 1.4) * much, t = c.time * 9, d = len(sub(cam.target, cam.eye)); cam.eye = add(cam.eye, [noise(t, 1), noise(t * 1.3, 2), noise(t, 3)], .012 * v); cam.target = add(cam.target, [noise(t * 1.1, 4), noise(t * 1.7, 5), noise(t, 6)], .006 * v * d);
  const roll = (cam.roll ?? 0) + noise(t * .6, 7) * .006 * v; cam.roll = roll; return cam;
}
globalThis.kit = { along, line: s => line(s), V, add, sub, dot, len, unit, mix, clamp, ramp, ease, wrap, noise, hold, place, mount, chase, shaken, road: s => road(s), M };

export async function ready(name, W, H) {
  await loadRoad(); await loadBeach(); const shot = shots[name], put = more => { if (shot.place !== 'beach') return place(shot.s, { off: shot.off, dir: shot.dir, ...more }); const a = line(BEACH), p = add(a.p, a.r, shot.off ?? 2); return { x: p[0], z: p[2], heading: a.h + (shot.turn ?? 0), ...more }; }, T = { t: -(shot.pre ?? 1.5), started: false };
  const read = a => { const q = [a[9], a[10], a[11], a[12]], f = turn(q, [0, 0, -1]); return { time: T.t, t: T.t, dt: a[1], s: a[2], p: [a[3], a[4], a[5]], v: [a[6], a[7], a[8]], q, f, r: turn(q, [1, 0, 0]), u: turn(q, [0, 1, 0]), h: Math.atan2(f[0], -f[2]), speed: Math.hypot(a[6], a[7], a[8]), rpm: a[14], gear: a[15], wade: a[16] }; };
  let first = true, settle = 3, last = null; const flat = c => { const o = { ex: c.eye[0], ey: c.eye[1], ez: c.eye[2], tx: c.target[0], ty: c.target[1], tz: c.target[2], fov: c.fov, focus: c.focus ?? 0, stop: c.stop ?? 0, light: c.light ?? 0, sign: c.sign ?? 0, hour: c.hour ?? shot.hour ?? 16, weather: ['clear', 'highCloud', 'marineLayer', 'rain'].indexOf(c.weather ?? shot.weather ?? 'clear'), wet: c.wet ?? shot.wet ?? (shot.weather === 'rain' ? 1 : 0), traffic: c.traffic ?? shot.traffic ?? 0, inside: c.inside ? 1 : 0 };
    const lamps = c.lamps ?? shot.lamps; if (lamps !== undefined) o.lamps = lamps; if (c.roll) { const f = unit(sub(c.target, c.eye)), r = unit([-f[2], 0, f[0]]), u = [r[1] * f[2] - r[2] * f[1], r[2] * f[0] - r[0] * f[2], r[0] * f[1] - r[1] * f[0]], m = add(add([0, 0, 0], u, Math.cos(c.roll)), r, Math.sin(c.roll)); o.ux = m[0]; o.uy = m[1]; o.uz = m[2]; } return o; };
  const up = shot.sign, over = up && road(up.s), at = up && add(over.p, over.r, up.off ?? over.lane), sign = up && { picture: new Uint8Array(await (await fetch('/' + up.picture)).arrayBuffer()), x: at[0], y: at[1], z: at[2], heading: over.h + (up.turn ?? 0), width: up.width, height: up.height, bottom: up.bottom };
  globalThis.stage = { sign,
    drive(a) { const c = read(a); if (!T.started) return put({ speed: 0 }); if (first) { first = false; for (const k in M) delete M[k]; return { ...put({ speed: shot.speed ?? 30 }), throttle: .5 }; } T.t += c.dt * (T.rate ?? 1) / (T.rate ?? 1); return shot.drive(c, kit) ?? {}; },
    look(a) { const c = read(a), cam = shot.look(c, kit); last = c; if (c.wade > .05 && T.t > 0) T.wet ??= +T.t.toFixed(3); if (T.t > .05 && shot.place !== 'beach') { const y = q => road(q).p[1], nose = (Math.asin(c.f[1]) - Math.atan((y(c.s + 4) - y(c.s - 4)) / 8) * Math.sign(dot(c.f, road(c.s).f))) * 57.3, high = c.p[1] - y(c.s); (T.sit ??= []).push([+T.t.toFixed(2), +nose.toFixed(1), +high.toFixed(2), +(Math.asin(c.r[1]) * 57.3).toFixed(1), +(dot(c.v, c.f) * 2.237).toFixed(1), c.gear]); } return { ...flat(cam), settle: settle-- > 0 ? 1 : 0 }; },
  };
  // Wait for the place to be built, in ordinary time, then stop the clock.
  let calm = 0; for (const from = performance.now(); calm < 45;) { await new Promise(r => setTimeout(r, 60)); calm = globalThis.stageReady && filmClock.drawn > 40 ? calm + 1 : 0; if (performance.now() - from > 150000) throw new Error('the place was never finished'); }
  if (globalThis.live) { // the same drive at normal speed, to see what it costs
    const ms = [], long = []; let was = performance.now(); T.started = true; await new Promise(done => requestAnimationFrame(function tick(now) { ms.push(now - was); if (now - was > 60) long.push([+T.t.toFixed(2), Math.round(now - was)].join(' s: ') + ' ms'); was = now; T.t < 5 ? requestAnimationFrame(tick) : done(); }));
    ms.splice(0, 30); ms.sort((a, b) => a - b); const at = q => +ms[Math.floor(q * (ms.length - 1))].toFixed(1); globalThis.crew = { film: async () => ({ frames: ms.length, median: at(.5), p95: at(.95), p99: at(.99), worst: at(1), over20ms: ms.filter(v => v > 20).length, long }) }; return;
  }
  const eye = new Shutter(W, H); globalThis.filming = true; await new Promise(r => setTimeout(r, 300)); filmClock.stop(); globalThis.crew = { async film({ seconds, fps, sub, shutter, stills }) {
    let frames = 0; T.started = true; const step = async (ms, keep) => { filmClock.onpicture = keep ? c => eye.expose(c) : null; await filmClock.step(ms); };
    const rate = t => shot.rate?.(t, kit) ?? 1, one = 1000 / fps; while (T.t < 0) await step(Math.min(8, Math.max(.5, -T.t * 1000 + .5)), false);
    if (globalThis.probe) { const seen = []; for (let i = 0; i < 12; i++) { filmClock.onpicture = () => {}; const before = filmClock.drawn; await filmClock.step(8); seen.push([filmClock.drawn - before, +T.t.toFixed(4), last.p.map(v => +v.toFixed(2)).join(' '), +last.dt.toFixed(5)].join(' | ')); } console.log('error probe\n' + seen.join('\n')); }
    if (stills) { for (const t of stills) { while (T.t < t - 1e-3) await step(Math.min(one * rate(T.t) / 2, 8), false); for (let i = 0; i < sub; i++) await step(one * rate(T.t) * shutter / sub, true); await eye.send(sub); frames++; } const pick = i => { const v = (T.sit ?? []).map(q => q[i]); return v.length ? [Math.min(...v), Math.max(...v)] : null; }; return { frames, mph: Math.round(last.speed * 2.237), wet: T.wet, nose: pick(1), high: pick(2), roll: pick(3), rolls: shot.tell ? (T.sit ?? []).filter((q, i) => i % 12 === 0).map(q => q[0] + ':' + q[4] + '/' + q[5]).join(' ') : undefined }; }
    const speeds = []; for (; frames < Math.round(seconds * fps); frames++) { const k = rate(frames / fps); for (let i = 0; i < sub; i++) await step(one * k * shutter / sub, true); await eye.send(sub); if (shutter < 1) await step(one * k * (1 - shutter), false); speeds.push(last.speed * 2.237); }
    return { frames, s: Math.round(last.s), mph: [Math.min(...speeds), Math.max(...speeds)].map(Math.round) };
  } };
}

/** Adds up drawings in linear light and hands over their average as one frame. */
class Shutter {
  constructor(W, H) {
    Object.assign(this, { W, H }); const c = new OffscreenCanvas(W, H), g = this.g = c.getContext('webgl2', { antialias: false, alpha: false }); if (!g.getExtension('EXT_color_buffer_float')) throw new Error('no float targets'); g.getExtension('OES_texture_float_linear'); if (!g.getExtension('EXT_float_blend')) throw new Error('cannot add up drawings');
    const prog = f => { const p = g.createProgram(); for (const [t, s] of [[g.VERTEX_SHADER, '#version 300 es\nout vec2 uv;void main(){uv=vec2(gl_VertexID&1,gl_VertexID>>1)*2.;gl_Position=vec4(uv*2.-1.,0,1);}'], [g.FRAGMENT_SHADER, '#version 300 es\nprecision highp float;in vec2 uv;out vec4 o;uniform sampler2D t;uniform float k;uniform float n;' + f]]) { const sh = g.createShader(t); g.shaderSource(sh, s); g.compileShader(sh); if (!g.getShaderParameter(sh, g.COMPILE_STATUS)) throw new Error(g.getShaderInfoLog(sh)); g.attachShader(p, sh); } g.linkProgram(p); return p; };
    this.sum = prog('void main(){vec3 c=texture(t,uv).rgb;o=vec4(mix(c/12.92,pow((c+.055)/1.055,vec3(2.4)),step(.04045,c)),1);}');
    this.out = prog('float r(vec2 p){return fract(sin(dot(p,vec2(12.9898,78.233))+n)*43758.5453);}void main(){vec3 c=texture(t,uv).rgb*k;c=mix(c*12.92,1.055*pow(max(c,1e-6),vec3(1./2.4))-.055,step(.0031308,c));vec2 p=gl_FragCoord.xy;o=vec4(c+(vec3(r(p),r(p+31.),r(p+67.))-.5)/255.,1);}');
    const tex = (f, w) => { const t = g.createTexture(); g.bindTexture(g.TEXTURE_2D, t); for (const [a, b] of [[g.TEXTURE_MIN_FILTER, g.LINEAR], [g.TEXTURE_MAG_FILTER, g.LINEAR], [g.TEXTURE_WRAP_S, g.CLAMP_TO_EDGE], [g.TEXTURE_WRAP_T, g.CLAMP_TO_EDGE]]) g.texParameteri(g.TEXTURE_2D, a, b); if (f) g.texStorage2D(g.TEXTURE_2D, 1, f, W, H); return t; }, into = t => { const f = g.createFramebuffer(); g.bindFramebuffer(g.FRAMEBUFFER, f); g.framebufferTexture2D(g.FRAMEBUFFER, g.COLOR_ATTACHMENT0, g.TEXTURE_2D, t, 0); return f; };
    this.pic = tex(null); this.acc = tex(g.RGBA32F); this.accF = into(this.acc); this.end = tex(g.RGBA8); this.endF = into(this.end); g.viewport(0, 0, W, H); this.data = new Uint8Array(W * H * 4); this.n = 0; this.sent = 0;
  }
  expose(canvas) { const g = this.g; g.bindTexture(g.TEXTURE_2D, this.pic); g.texImage2D(g.TEXTURE_2D, 0, g.RGBA, g.RGBA, g.UNSIGNED_BYTE, canvas); g.bindFramebuffer(g.FRAMEBUFFER, this.accF); if (!this.n++) { g.clearColor(0, 0, 0, 0); g.clear(g.COLOR_BUFFER_BIT); } g.enable(g.BLEND); g.blendFunc(g.ONE, g.ONE); g.useProgram(this.sum); g.drawArrays(g.TRIANGLES, 0, 3); g.disable(g.BLEND); g.readPixels(0, 0, 1, 1, g.RGBA, g.FLOAT, this.one ??= new Float32Array(4)); /* wait for the card */ }
  async send() { const g = this.g; g.bindFramebuffer(g.FRAMEBUFFER, this.endF); g.bindTexture(g.TEXTURE_2D, this.acc); g.useProgram(this.out); g.uniform1f(g.getUniformLocation(this.out, 'k'), 1 / Math.max(1, this.n)); g.uniform1f(g.getUniformLocation(this.out, 'n'), this.sent++ % 97 * 1.37); g.drawArrays(g.TRIANGLES, 0, 3); g.readPixels(0, 0, this.W, this.H, g.RGBA, g.UNSIGNED_BYTE, this.data); this.n = 0; const wrong = g.getError(); if (wrong) throw new Error('shutter: ' + wrong); await fetch('/frame', { method: 'POST', body: this.data }); }
}
