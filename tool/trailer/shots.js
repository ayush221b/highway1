// The trailer's shots. t runs from 0; `pre` seconds before that let the car and the smoke settle.
// Everything is the game: its road, its light, its car. Only the driver and the camera work for the film.
// The light: cold dawn on the Golden Gate, then one long sunset. Driving north the car is lit; driving south it is in front of the sun.
const still = c => ({ brake: 1, throttle: 0, push: -c.v[0] * c.f[0] - c.v[2] * c.f[2], slide: -(c.v[0] * c.r[0] + c.v[2] * c.r[2]), yaw: 0 });
/** A point [right, up, along] of the road at s, or of the car (`ride`), as the road runs there. */
const spot = (k, s, [r, u, f]) => { const a = k.road(s); return k.add(k.add(k.add(a.p, a.r, r), a.f, f), [0, 1, 0], u); };
const ride = (c, k, dir, [r, u, f]) => { const a = k.road(c.s); return k.add(k.add(k.add(c.p, a.r, r * dir), a.f, f * dir), [0, 1, 0], u); };
/** A camera car beside the car: it keeps the road's line, so a slide shows. */
const beside = (c, k, eye, at, fov, { dir = 1, shake = 1, ...more } = {}) => k.shaken(c, { eye: ride(c, k, dir, eye), target: ride(c, k, dir, at), fov, ...more }, shake);
const lerp = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t);
/** Into the guardrail at t = [when]: a swing to the right, the nose caught by the steel, then held against it. */
const rail = (when = .15) => (c, k) => k.hold(c, { speed: 42, off: 1.1 + 2.9 * k.ease(c.t, when - .55, when + .05), wide: 7, firm: 11, angle: .075 * k.ease(c.t, when - .5, when - .05) - .11 * k.ease(c.t, when, when + .10) + .035 * k.ease(c.t, when + .12, when + .5) + .012 * Math.sin(c.t * 31) * (c.t > when ? 1 : 0) });
/** The camera takes the blow too. */
const blow = (c, when = .15) => 1.3 + (c.t > when ? 6 * Math.min(1, (c.t - when) / .05) * Math.exp(-(c.t - when) * 6) + 1 : 0);

export const shots = {
  // --- quiet
  gate: { sub: 4, s: 700, seconds: 4.4, speed: 30, hour: 6.12, lamps: 1, pre: 2, drive: (c, k) => k.hold(c, { speed: 30 }),
    look: (c, k) => { const e = c.t / 6; return { eye: spot(k, 1116, lerp([214, 99, -345], [182, 93, -300], e)), target: spot(k, 1116, lerp([0, 58, 120], [0, 52, 128], e)), fov: 27 }; } },
  wake: { sub: 4, s: 1240, seconds: 3.4, speed: 0, hour: 5.66, lamps: 0, wet: .4, pre: 2.4, drive: still,
    look: (c, k) => k.mount(c, [-2.35 + .1 * c.t, -.16 + .012 * c.t, -4.7 + .13 * c.t], [.15, .16, .3], 31, { focus: 4.0, stop: 2.4, lamps: c.t < 1.3 ? 0 : c.t < 1.38 ? .8 : c.t < 1.5 ? .1 : 1 }) },
  bixby: { sub: 6, s: 221622, seconds: 4.4, speed: 26, hour: 19.72, lamps: 1, pre: 1.5, drive: (c, k) => k.hold(c, { speed: 26 }),
    look: (c, k) => { const e = c.t / 6; return { eye: spot(k, 221726, lerp([-168, 16, 74], [-140, 9, 50], e)), target: spot(k, 221726, lerp([20, -17, -4], [20, -15, 2], e)), fov: 33 }; } },
  // --- gathering speed
  wheel: { s: 282880, seconds: 1.6, speed: 44, hour: 19.6, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 50 }), look: (c, k) => k.shaken(c, k.mount(c, [-1.62, -.16, -2.5 - .15 * c.t], [-.72, .06, 1.6], 44), 1.3) },
  face: { s: 282860, seconds: 1.9, speed: 46, hour: 19.62, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 52, off: .5 * Math.sin(c.t * 2.2) }), look: (c, k) => beside(c, k, [-1.7 + .5 * c.t, -.18, 6.4 - 1.1 * c.t], [.1, .22, 0], 32, { shake: 1.3 }) },
  dash: { s: 282860, seconds: 1.5, speed: 30, hour: 19.6, pre: .8, drive: (c, k) => k.hold(c, { speed: 36 + 22 * k.ease(c.t, -.2, 1.8) }), look: (c, k) => k.shaken(c, k.mount(c, [.02, .50, -.42], [.02, .16, -1.6], 34, { inside: true }), .8) },
  cables: { s: 1500, seconds: 1.6, speed: 56, hour: 19.6, lamps: 1, pre: .8, drive: (c, k) => k.hold(c, { speed: 62 }), look: (c, k) => beside(c, k, [-3.1, -.1, -4.4 + 1.2 * c.t], [.2, .5, 7], 48, { shake: 1.4 }) },
  pass: { s: 271645, seconds: 3.4, speed: 48, hour: 19.66, lamps: 1, pre: .3, drive: (c, k) => k.hold(c, { speed: 48, off: -.2 }), look: (c, k) => { const a = k.road(271790); return k.shaken({ ...c, speed: 40 }, { eye: spot(k, 271790, [a.lane - 1.9, .34, 0]), target: spot(k, 271720, [a.lane, .75, 0]), fov: 25 }, .7); } },
  // --- the drop
  drift: { s: 250505, seconds: 3.2, speed: 26, hour: 19.62, lamps: 1, pre: 1.6, drive: (c, k) => k.hold(c, { speed: 27, angle: -.66 * k.ease(c.t, -1.3, -.1), off: -1.2, throttle: 1, handbrake: c.t < -.6 ? 1 : 0 }), look: (c, k) => beside(c, k, lerp([2.2, -.1, 7.6], [2.9, -.02, 3.6], k.ease(c.t, -.4, 2.8)), [.1, .25, -.9], 42) },
  smoke: { s: 250560, seconds: 1.4, speed: 27, hour: 19.62, lamps: 1, pre: 1.6, rate: () => .5, drive: (c, k) => k.hold(c, { speed: 28, angle: -.66, off: -1.2, throttle: 1 }), look: (c, k) => beside(c, k, [-4.6, -.16, 2.6], [-.4, .1, -1.4], 36) },
  cliff: { s: 223745, dir: -1, seconds: 1.8, speed: 48, hour: 19.6, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 54, dir: -1 }), look: (c, k) => beside(c, k, [-5.1, .10, 1.7 - 1.1 * c.t], [0, .24, .3 - .5 * c.t], 38, { dir: -1, shake: 1.2 }) },
  flare: { s: 223500, seconds: 1.8, speed: 48, hour: 19.72, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 54 }), look: (c, k) => beside(c, k, [-5.4, -.02, 2.2 - 1.4 * c.t], [.4, .3, -.4], 36, { shake: 1.2 }) },
  heli: { sub: 20, s: 221080, seconds: 2.3, speed: 48, hour: 19.7, lamps: 1, pre: .8, drive: (c, k) => k.hold(c, { speed: 52 }), look: (c, k) => { const e = k.ease(c.t, -.4, 3), w = 2.5 - 1.7 * e, d = 10.5; return beside(c, k, [-Math.sin(w) * d, 3.3 - 1.7 * e, -Math.cos(w) * d], [0, .2, 1.5], 40); } },
  north: { s: 283260, dir: -1, seconds: 1.7, speed: 48, hour: 19.62, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 54, dir: -1 }), look: (c, k) => beside(c, k, [-1.9, .05, -5.6 + .8 * c.t], [-.4, .5, 6], 46, { dir: -1, shake: 1.5 }) },
  burst: { s: 32560, seconds: 2.3, speed: 50, hour: 19.5, lamps: .8, pre: .8, drive: (c, k) => k.hold(c, { speed: 54 }), look: (c, k) => beside(c, k, [1.0, -.05, -5.6 - .5 * c.t], [-.1, .5, 8], 50, { shake: 1.5, light: .4 * k.ease(c.t, .5, .8) * (1 - k.ease(c.t, .8, 1.6)) }) },
  woods: { s: 243500, seconds: 1.5, speed: 40, hour: 19.45, lamps: 1, pre: .8, drive: (c, k) => k.hold(c, { speed: 46 }), look: (c, k) => beside(c, k, [-1.7, .42, 6.6 - .8 * c.t], [.2, .45, 0], 38, { shake: 1.3, light: .3 }) },
  storm: { s: 282500, seconds: 1.4, speed: 36, hour: 19.95, weather: 'rain', lamps: 1, pre: 1.4, drive: (c, k) => k.hold(c, { speed: 44 }), look: (c, k) => beside(c, k, [.9, .0, 7.6 - 1.6 * c.t], [0, .22, 0], 28, { shake: 1.3, light: .25 }) },
  slam: { sub: 20, s: 283050, speed: 40, hour: 20.06, lamps: 1, pre: 1, seconds: 1.5, drive: rail(.35), look: (c, k) => k.shaken(c, k.mount(c, [-1.9 + .2 * c.t, .72, 5.7 - .6 * c.t], [.9, .0, -1.4], 36), blow(c, .35)) },
  scrape: { sub: 30, s: 283050, speed: 40, hour: 20.06, lamps: 1, pre: 1, seconds: 2.4, rate: t => t < .4 ? 1 : .5, drive: rail(-.2), look: (c, k) => k.shaken(c, k.mount(c, [.50, -.12, 5.4 - .5 * c.t], [.80, .07, -.8], 33), blow(c, -.2)) },
  // --- held breath
  leap: { place: 'beach', off: -16, seconds: 4.5, speed: 30, turn: 1.57, hour: 19.86, pre: .75, lamps: 1, rate: (t, k) => t < .2 ? .7 : .235, drive: (c, k) => { const here = k.line(1150), d = here.r, dv = k.sub(k.add([0, 0, 0], d, 31), c.v), g = 1 - Math.exp(-6 * c.dt), up = !k.M.up && c.t > -.18 ? (k.M.up = 1, 8.4) : 0; return { throttle: 1, push: c.t < -.1 ? k.dot(dv, c.f) * g : 0, slide: c.t < -.1 ? k.dot(dv, c.r) * g : 0, lift: up, yaw: up ? .25 : 0 }; }, look: (c, k) => { const a = k.line(1150), w = k.add(k.add(a.p, a.r, 40), a.f, 9); return k.shaken({ ...c, speed: 24 }, { eye: [w[0], 1.0, w[2]], target: k.add(c.p, [0, -.1, 0]), fov: 30 }, .6); } },
  // --- everything
  surf: { place: 'beach', off: 6, seconds: 2.3, speed: 26, hour: 19.72, pre: 1.6, lamps: 1, rate: () => .4, drive: (c, k) => k.along(c, { speed: 29, off: 13.2 + .8 * Math.sin(c.t * 1.5), angle: .10 }), look: (c, k) => k.shaken(c, k.mount(c, [-5.6 + .4 * c.t, .5, -2.4 + 1.2 * c.t], [.2, .22, .2], 34), .5) },
  surf2: { place: 'beach', off: 6, seconds: 1.5, speed: 26, hour: 19.72, pre: 2, lamps: 1, rate: () => .45, drive: (c, k) => k.along(c, { speed: 30, off: 13.4 + 1 * Math.sin(c.t * 2), angle: -.08 }), look: (c, k) => k.shaken(c, k.mount(c, [-2.6 + .4 * c.t, .35, -7.4 + 2 * c.t], [.1, .2, .2], 32), .7) },
  shelf: { sub: 8, s: 283000, seconds: 3.0, speed: 46, hour: 19.74, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 50 }), look: (c, k) => { const e = c.t / 3; return k.shaken({ ...c, speed: 20 }, { eye: spot(k, 283060, lerp([86, 30, -128], [80, 24, -88], e)), target: k.mix(k.add(c.p, [0, 0, 0]), spot(k, 283110, [6, -8, 0]), .35), fov: 32 }, .5); } },
  above: { sub: 8, s: 223690, seconds: 1.9, speed: 46, hour: 20.02, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 50 }), look: (c, k) => k.shaken({ ...c, speed: 20 }, { eye: ride(c, k, 1, [13 - 2 * c.t, 19 - 3 * c.t, 44 - 5 * c.t]), target: ride(c, k, 1, [1, 1, -4]), fov: 34 }, .6) },
  flank: { s: 223745, dir: -1, seconds: 1.7, speed: 50, hour: 19.6, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 55, dir: -1 }), look: (c, k) => k.shaken(c, k.mount(c, [-1.95 - .1 * c.t, -.12, -3.3 + .5 * c.t], [-.35, .10, .9], 46), 1.3) },
  glitter: { s: 220470, seconds: 1.7, speed: 48, hour: 19.64, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 54 }), look: (c, k) => beside(c, k, [-5.0, .0, .4 + 1.6 * c.t], [.4, .3, .3], 36, { shake: 1.2 }) },
  tower: { s: 1560, seconds: 1.6, speed: 56, hour: 19.86, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 60 }), look: (c, k) => beside(c, k, [-2.3 + .5 * c.t, .0, 6.6 - 1.1 * c.t], [.2, .45, -.4], 36, { shake: 1.3 }) },
  span: { sub: 18, s: 221800, dir: -1, seconds: 2.3, speed: 44, hour: 19.55, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 48, dir: -1 }), look: (c, k) => beside(c, k, [-15 + 1.5 * c.t, 4.2 - .8 * c.t, 5 - 3 * c.t], [0, .1, .2], 34, { dir: -1, shake: .9 }) },
  valley: { s: 271700, dir: -1, seconds: 1.6, speed: 48, hour: 19.62, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 52, dir: -1 }), look: (c, k) => beside(c, k, [1.5, -.02, -6.2 + .6 * c.t], [.2, .6, 8], 40, { dir: -1, shake: 1.5 }) },
  dusk: { sub: 8, s: 283236, dir: -1, seconds: 7.6, speed: 22, hour: 20.0, lamps: 1, pre: 1, drive: (c, k) => k.hold(c, { speed: 22, dir: -1 }), look: (c, k) => { const e = k.ease(c.t, -1.5, 9); return k.shaken({ ...c, speed: 14 }, { eye: spot(k, 283190, lerp([15, 12, 46], [40, 48, 60], e)), target: k.mix(k.add(c.p, [0, 1, 0]), spot(k, 282900, [40, 10, 0]), .15 + .6 * e), fov: 34 }, .5); } },
};
