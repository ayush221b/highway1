import 'dart:math' as math;

import '../core/contracts.dart';
import '../core/features.dart';
import '../sim/autopilot.dart';

/// One picture of the opening: camera, lens, light and car lighting.
class Shot {
  const Shot(
    this.eye,
    this.target,
    this.fov, {
    this.focus = 0,
    this.stop = 0,
    this.exposure = 0,
    this.inside = false,
    this.headlamps,
    this.hour = 16.5,
    this.weather = Weather.clear,
    this.wetness = 0,
  });

  final V3 eye, target;

  /// Vertical field of view, degrees.
  final double fov;

  /// Metres to the sharp plane and the f-number. No blur when [stop] is 0.
  final double focus, stop;

  /// Temporary exposure shift (e.g. emerging from a tunnel into noon sun).
  final double exposure;

  /// True when the lens sits inside the cabin (hides head, clears glass).
  final bool inside;

  /// Explicit headlamp level 0..1 when the story switches them on/off.
  final double? headlamps;

  final double hour;
  final Weather weather;
  final double wetness;
}

/// The film's next moment. The picture runs on frame time, which is even, and
/// leans towards the music's [clock], which a browser moves in uneven steps.
/// Copying the clock directly makes the camera shudder at any frame rate.
double followMusic(double time, double dt, double clock) {
  final next = time + dt;
  final apart = clock - next;
  if (apart > .25) return clock; // The page slept: catch up in one go.
  if (apart < -.25) return time; // The sound stalled: hold for it.
  // At most a tenth faster or slower, too little to see.
  return next + (apart * dt * 3).clamp(-dt * .1, dt * .1);
}

/// Seven places along Highway 1, 19 shots in 59.5 seconds:
/// morning fog at the Golden Gate, taking the wheel, leaving San Francisco,
/// emerging at Devil's Slide, Half Moon Bay farms, Big Sur River redwoods,
/// coast squall and Pigeon Point, dusk at Bixby.
/// Time of day advances monotonically from pre-dawn (5.68) to dusk (20.16).
class Opening {
  Opening(this.road, this.features) {
    final ggb = features.bridges.all.firstWhere(
      (b) => b.name.contains('Golden Gate'),
      orElse: () => RoadBridge(0, 2768, height: 77),
    );
    gateStart = ggb.start;
    gateEnd = ggb.end;
    gateMid = (ggb.start + ggb.end) / 2;

    ave19 = features.placeNamed('19th Avenue').s;

    final lantos = features.tunnels.all.firstWhere(
      (t) => t.name.contains('Tom Lantos'),
      orElse: () => RoadTunnel(31380, 32656),
    );
    tunnelEnd = lantos.end;

    halfMoonBay = features.placeNamed('Half Moon Bay').s;

    bigSurVillage = features.placeNamed('Big Sur Village').s;

    pigeon = features.placeNamed('Pigeon Point').s;
    // Lighthouse headland sits ~428 m west of Highway 1 at Pigeon Point.
    final pp = road.at(pigeon);
    pigeonLight =
        pp.position + pp.right * 428 - pp.forward * 48 + const V3(0, 26, 0);

    final bixby = features.bridges.all.firstWhere(
      (b) => b.name.contains('Bixby'),
      orElse: () => features.bridges.all.last,
    );
    bridgeStart = bixby.start;
    bridgeEnd = bixby.end;
  }

  final RoadModel road;
  final RoadFeatures features;

  late final double gateStart, gateEnd, gateMid;
  late final double ave19;
  late final double tunnelEnd;
  late final double halfMoonBay;
  late final double bigSurVillage;
  late final double pigeon;
  late final V3 pigeonLight;
  late final double bridgeStart, bridgeEnd;

  /// When each shot begins, seconds. Every cut sits on a 0.5 s musical beat.
  static const cuts = [
    0.0, //  0: Golden Gate towers above morning fog (XA — breathe #1)
    5.5, //  1: Headlamps come on at the approach (CU)
    8.0, //  2: Driver's hands grip & steer the wheel (INT)
    10.5, // 3: Pulling away at road height on main span (CU-low)
    12.5, // 4: Along the deck between cables, first sun (W)
    16.5, // 5: Signals turning green down 19th Avenue (XA tele — burst #1)
    19.0, // 6: Pastel Sunset row houses at 19th Ave (M)
    20.5, // 7: Wheel & streetcar tracks leaving the city (CU-low)
    22.0, // 8: Bursting out of Tom Lantos Tunnel into coastal noon (W — exposure #1)
    26.0, // 9: Driver through the windscreen (CU tele)
    28.5, // 10: Low sideways helicopter over Devil's Slide cliff & surf (XA)
    32.0, // 11: Pumpkin & artichoke farm rows at Half Moon Bay (M)
    35.0, // 12: Big Sur River redwoods — low & slow, tall trunks & sunbeams (W-low)
    38.5, // 13: Wheel over the centre line in real coastal rain (CU-low — burst #2)
    41.0, // 14: Pigeon Point lighthouse at dusk, long lens, sweeping beam (W tele)
    43.0, // 15: The plate SUR221B (CU tele)
    45.0, // 16: Low sideways Big Sur sunset helicopter over cliff & surf (XA)
    48.0, // 17: Dusk approach with headlamps (M)
    49.5, // 18: Reveal of Bixby Creek Bridge & title (W->XA — exposure #2, breathe #2)
  ];

  static const titleAt = 53.0, titleGone = 58.0, length = 59.5;

  /// Which of the 7 places (0..6) each shot belongs to.
  static const places = [
    0, 0, 0, 0, 0, // Golden Gate Bridge
    1, 1, 1, // 19th Avenue, San Francisco
    2, 2, 2, // Devil's Slide (Tom Lantos Tunnel)
    3, // Half Moon Bay farm rows
    4, // Big Sur River redwoods
    5, 5, // Pigeon Point headland & lighthouse
    6, 6, 6, 6, // Bixby Creek Bridge
  ];

  /// Where the car is placed at each cut (station m, initial speed m/s).
  late final marks = [
    (gateStart + 120, 12.0), // 0: rolling on Marin approach (off-screen)
    (gateStart + 420, 7.0), // 1: headlamps come on approaching north tower
    (gateStart + 190, 14.0), // 2: hands steering through Marin approach bend
    (gateStart + 880, 21.0), // 3: pulling away past north tower on main span
    (gateStart + 1140, 24.0), // 4: along the deck between cables
    (ave19 - 220, 16.0), // 5: signals turning green down 19th Avenue
    (ave19 + 462, 16.0), // 6: pastel Sunset row houses (~go=9260, pole-free)
    (ave19 - 20, 19.0), // 7: wheel & tram crossing at 19th & Judah
    (tunnelEnd - 24, 24.0), // 8: bursting out of Tom Lantos Tunnel into noon
    (tunnelEnd + 240, 20.0), // 9: driver through windscreen on coastal bend
    (tunnelEnd + 440, 22.0), // 10: low sideways sweep over Devil's Slide surf
    (
      halfMoonBay - 1258,
      14.5,
    ), // 11: Half Moon Bay pumpkin & artichoke rows (~go=47134, no near trees)
    (
      bigSurVillage + 1196,
      10.0,
    ), // 12: Big Sur River redwoods (~go=240196, sunbeams & tall trunks)
    (pigeon - 740, 22.0), // 13: wheel over double yellow line in real rain
    (
      pigeon - 148,
      20.0,
    ), // 14: Pigeon Point white lighthouse at dusk (unobstructed)
    (bridgeStart - 920, 18.0), // 15: rear plate SUR221B
    (bridgeStart - 490, 21.0), // 16: low sideways Big Sur sunset helicopter
    (bridgeStart - 210, 19.5), // 17: dusk approach with headlamps
    (bridgeStart - 46, 17.5), // 18: rolling onto Bixby Creek Bridge
  ];

  /// Anchor point for each of the 7 places so the world preloads it early.
  late final List<V3> placeAnchors = [
    road.at(gateStart + 900).position,
    road.at(ave19 + 180).position,
    road.at(tunnelEnd + 220).position,
    road.at(halfMoonBay - 1250).position,
    road.at(bigSurVillage + 1236).position,
    road.at(pigeon - 360).position,
    road.at(bridgeStart - 420).position,
  ];

  double time = 0;
  int _shot = -1;

  int shotAt(double t) {
    var i = 0;
    while (i + 1 < cuts.length && t >= cuts[i + 1]) {
      i++;
    }
    return i;
  }

  /// Moves to [t]. Returns where to put the car when a new shot has begun.
  (double s, double speed)? advance(double t) {
    time = t;
    final now = shotAt(t);
    if (now == _shot) return null;
    _shot = now;
    return marks[now];
  }

  bool get over => time >= length;

  /// The next distant place to prepare in the background, or null on the
  /// final place (so the caller can prepare the menu's destination instead).
  V3? get nextPlace {
    final p = places[shotAt(time)];
    // Give the opening 1.5 seconds of pure rendering before streaming Place 2.
    if (p == 0 && time < 1.5) return null;
    if (p + 1 < placeAnchors.length) return placeAnchors[p + 1];
    return null;
  }

  /// Where plants and scenery should be ready next: the coming shot's road.
  V3 get next {
    final i = math.min(shotAt(time) + 1, marks.length - 1);
    return road.at(marks[i].$1 + 30).position;
  }

  static double _ease(double t) {
    final x = t.clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }

  static double _ramp(double t, double from, double to) =>
      ((t - from) / (to - from)).clamp(0.0, 1.0);

  /// Subtle organic handheld drift for human-operated shots, smooth C-infinity.
  static V3 _handheld(double t, double scale) => V3(
    (math.sin(t * 2.3) * .6 + math.sin(t * 5.1 + .8) * .4) * scale,
    (math.sin(t * 1.9 + 1.3) * .65 + math.cos(t * 4.3) * .35) * scale * .7,
    math.sin(t * 2.7 + 2.1) * scale * .4,
  );

  /// 0 clear .. 1 black, between major acts and at both ends.
  double get black {
    final t = time;
    var b = 1 - _ease(_ramp(t, .2, 1.9));
    // A held breath of dark and silence before the Bixby Bridge reveal.
    final bixbyAt = cuts.last;
    b = math.max(
      b,
      _ramp(t, bixbyAt - .45, bixbyAt - .18) *
          (1 - _ramp(t, bixbyAt, bixbyAt + .16)),
    );
    // Subtle dark scrim so the title reads clearly against dusk sky.
    b = math.max(b, .10 * _ease(_ramp(t, titleAt - .15, titleAt + .45)));
    return math.max(b, _ease(_ramp(t, length - 1.1, length)));
  }

  /// 0..1 presence of the single line at the start, and of the title.
  double get line =>
      _ease(_ramp(time, 1.5, 2.4)) * (1 - _ease(_ramp(time, 4.3, 5.1)));
  double get title =>
      _ramp(time, titleAt, titleAt + .18) *
      (1 - _ease(_ramp(time, titleGone, length - .6)));

  /// Seconds since the title appeared.
  double get titleAge => time - titleAt;

  static V3 _mix(V3 a, V3 b, double t) => a + (b - a) * t;

  /// The picture right now, with the car where the simulation has it.
  Shot shot(CarState car, {V3 driverEye = const V3(0, .484, -.26)}) {
    final i = shotAt(time), t = time - cuts[i];
    final end = i + 1 < cuts.length ? cuts[i + 1] : length;
    final k = (t / (end - cuts[i])).clamp(0.0, 1.0);
    final e = _ease(k);

    final forward = Autopilot.forwardOf(car);
    final flat = V3(forward.x, 0, forward.z);
    final f = flat.length < 1e-6 ? const V3(0, 0, -1) : flat.unit;
    final r = V3(-f.z, 0, f.x);
    final at = car.position;
    const up = V3(0, 1, 0);
    V3 from(double right, double high, double back) =>
        at + r * right + up * high - f * back;

    switch (i) {
      case 0:
        // BREATHE #1: Golden Gate orange towers rising out of morning fog.
        final northTower = road.at(gateStart + 804);
        final southTower = road.at(gateStart + 2084);
        final base = northTower.position;
        final eye =
            base +
            northTower.right * (340 - 45 * e) -
            northTower.forward * (420 - 65 * e) +
            V3(0, 118 - 14 * e, 0);
        final target = _mix(
          base + const V3(0, 108, 0),
          _mix(base, southTower.position, .45) + const V3(0, 82, 0),
          e,
        );
        return Shot(
          eye,
          target,
          27 + 2 * e,
          hour: 5.68 + .10 * e,
          weather: Weather.marineLayer,
          headlamps: 0,
        );

      case 1:
        // CU: Headlamps come on right on the beat (t = 0.5 s -> 6.0 s).
        final lampOn = _ease(_ramp(t, .46, .62));
        final shake = _handheld(t, .012);
        final eye = from(.95 + .22 * e, .22 + .06 * e, -3.75 - .40 * e) + shake;
        return Shot(
          eye,
          from(-.05, .02, -.75),
          33,
          hour: 5.82,
          weather: Weather.marineLayer,
          wetness: .45,
          headlamps: lampOn,
        );

      case 2:
        // INT: Close on the driver's hands gripping and steering the wheel
        // through the Marin approach bend, lit from the brightening windscreen.
        final right = Autopilot.rotate(car, const V3(1, 0, 0));
        final top = Autopilot.rotate(car, const V3(0, 1, 0));
        final eye =
            at +
            right * (driverEye.x + .03 - .03 * e) +
            top * (driverEye.y + .01 - .015 * e) -
            forward * (driverEye.z + .04 - .05 * e);
        final target =
            eye +
            forward * 1.6 +
            top * (-.86 + .30 * e) +
            right * (-.01 * (1 - e));
        return Shot(
          eye,
          target,
          40 - 3 * e,
          inside: true,
          hour: 6.10 + .14 * e,
          weather: Weather.marineLayer,
          headlamps: 0,
        );

      case 3:
        // CU-low: Pulling away at road height on the inboard (roadway) side,
        // completely clear of the outer bridge railing and tower leg.
        final eye = from(-1.58 - .28 * e, -.04 + .09 * e, 2.35 + 1.15 * e);
        return Shot(
          eye,
          from(.15, .18, -6.5),
          52 - 3 * e,
          hour: 6.32,
          weather: Weather.clear,
          headlamps: .6,
        );

      case 4:
        // W: Along the Golden Gate deck between the cables in first morning sun.
        final eye = from(-2.9 + .2 * e, 2.2 + 8.6 * e, 11.2 + 7.0 * e);
        final target = from(-.4, 1.4 + 4.6 * e, -28.0);
        return Shot(
          eye,
          target,
          36 - 4 * e,
          hour: 6.48 + .20 * e,
          weather: Weather.clear,
          headlamps: .25,
        );

      case 5:
        // XA tele (FAST BURST #1): Signals turning green down 19th Avenue.
        final behind = road.at(marks[5].$1 - 36);
        final eye =
            behind.position +
            behind.right * (Autopilot.laneCentre(behind) - 1.4) +
            V3(0, 3.6 + .6 * e, 0);
        return Shot(
          eye,
          at + f * 35 + const V3(0, 2.2, 0),
          21,
          hour: 11.45,
          weather: Weather.clear,
          headlamps: 0,
        );

      case 6:
        // M: Pastel SF Sunset row houses (~go=9260) sliding past behind the
        // full car — lens stays inside the curb so no pole crosses the car.
        final shake = _handheld(t, .012);
        final eye = from(5.1 + .2 * e, 1.45 + .08 * e, -3.0 + 2.4 * e) + shake;
        return Shot(
          eye,
          from(-3.0, 1.18, -.4),
          36,
          hour: 11.55,
          weather: Weather.clear,
          headlamps: 0,
        );

      case 7:
        // CU-low: Front wheel & Judah tram rails, wide lens leaving the city.
        final eye = from(1.56 + .16 * e, -.08 + .04 * e, -2.25 + .65 * e);
        return Shot(
          eye,
          from(-.12, .02, .45),
          50,
          hour: 11.65,
          weather: Weather.clear,
          headlamps: 0,
        );

      case 8:
        // W (Exposure shift #1): Bursting OUT of Tom Lantos Tunnel into coastal
        // noon! Starts inside the glowing southbound bore right behind the car,
        // exploding into bright sunlight as the camera rises toward the ocean.
        final out = _ease(_ramp(t, .85, 3.6));
        final eye = from(-.7 - 4.4 * out, 1.35 + 4.8 * out, 5.6 + 6.8 * out);
        final target = from(.4 + 3.2 * out, .55 + .4 * out, -16.0 - 12.0 * out);
        final flash =
            .62 * _ease(_ramp(t, .55, 1.05)) * (1 - _ease(_ramp(t, 1.15, 2.6)));
        return Shot(
          eye,
          target,
          44 - 5 * out,
          exposure: flash,
          hour: 12.30,
          weather: Weather.clear,
          headlamps: 1 - _ease(_ramp(t, 1.1, 1.8)),
        );

      case 9:
        // CU tele: The driver through the windscreen on the sunny coastal bend.
        final eye = from(1.48 - .14 * e, .58 + .04 * e, -1.68 + .42 * e);
        return Shot(
          eye,
          from(0, .40, .14),
          24,
          hour: 12.60,
          weather: Weather.clear,
          headlamps: 0,
        );

      case 10:
        // XA: Low tangential helicopter along the Devil's Slide cliff edge so
        // cliff face, white Pacific surf, ocean horizon and car share the frame.
        final curve = road.at(marks[10].$1 + 45);
        final eye =
            curve.position +
            curve.right * (16 + 10 * e) +
            curve.forward * (-64 + 50 * e) +
            V3(0, 17.0 - 2.0 * e, 0);
        final horizonAim = _mix(
          at + const V3(0, .5, 0),
          curve.position +
              curve.right * 46 +
              curve.forward * 95 +
              const V3(0, -12, 0),
          .52,
        );
        return Shot(
          eye,
          horizonAim,
          34,
          hour: 14.10,
          weather: Weather.clear,
          headlamps: 0,
        );

      case 11:
        // M: Half Moon Bay pumpkin & artichoke rows (~go=47102..47156), camera
        // inside the right curb looking left-forward across the full red car
        // into open crop beds, wooden ranch fence and coastal hills — no thick
        // trees near the lens.
        final eye = from(5.2 + .4 * e, 2.50 + .25 * e, 8.0 - .8 * e);
        return Shot(
          eye,
          from(-10.5 - 2.0 * e, 0.25, -12.5 - 2.5 * e),
          31,
          hour: 15.80,
          weather: Weather.clear,
          headlamps: 0,
        );

      case 12:
        // W-low: Big Sur River redwoods (~go=240196..240248) — low and slow
        // along the mossy verge as massive trunks glide past the lens and the
        // red car comes downhill through golden afternoon sunbeams.
        final startPt = road.at(marks[12].$1 + 28);
        final endPt = road.at(marks[12].$1 + 58);
        final eye = _mix(
          startPt.position + startPt.right * 4.5 + const V3(0, 1.22, 0),
          endPt.position + endPt.right * 3.9 + const V3(0, 1.38, 0),
          e,
        );
        final aim = _mix(
          at + const V3(0, 1.45, 0),
          road.at(marks[12].$1 - 14).position + const V3(0, 3.8, 0),
          .34 * (1 - e),
        );
        return Shot(
          eye,
          aim,
          35,
          hour: 16.45,
          weather: Weather.clear,
          headlamps: 0,
        );

      case 13:
        // CU-low (FAST BURST #2): Wheel over the double yellow centre line in
        // REAL coastal rain — storm sky, falling streaks, soaked reflections.
        final eye = from(-1.58 - .12 * e, -.14 + .04 * e, 2.30 + .65 * e);
        return Shot(
          eye,
          from(-.22, -.16, -4.5),
          50,
          hour: 17.20,
          weather: Weather.rain,
          wetness: 1.0,
          headlamps: 1.0,
        );

      case 14:
        // W long-telephoto: Pigeon Point lighthouse at dusk — long 13-degree
        // lens from pigeon-140 (right -34..-36) keeps the white tower, keeper
        // cottages & sweeping beam 100% clear of trunks, with the car below.
        final p = road.at(pigeon - 140);
        final eye =
            p.position -
            p.right * (34 + 2 * e) -
            p.forward * (4 - 4 * e) +
            V3(0, 4.4 + .3 * e, 0);
        final target = _mix(
          pigeonLight - const V3(0, 14, 0),
          at + const V3(0, .5, 0),
          .28,
        );
        return Shot(
          eye,
          target,
          13,
          hour: 19.65,
          weather: Weather.clear,
          headlamps: .9,
        );

      case 15:
        // CU tele: Plate SUR221B held clearly, then lifting to Big Sur cliffs.
        final lift = _ease(_ramp(t, 1.25, 2.0));
        final shake = _handheld(t, .009);
        final eye =
            _mix(from(.22 - .07 * t, -.10, 3.45), from(-.65, .65, 5.1), lift) +
            shake;
        return Shot(
          eye,
          _mix(from(0, -.16, 1.95), from(0, .22, 0), lift),
          22 + 8 * lift,
          hour: 19.72,
          weather: Weather.clear,
          headlamps: 0,
        );

      case 16:
        // XA: Low tangential Big Sur sunset helicopter along the unobstructed
        // cliff S-curve above the turquoise cove so sheer cliff face, surf,
        // sunset ocean horizon & red car share the frame with no trees in front.
        final bend = road.at(marks[16].$1 + 45);
        final eye =
            bend.position +
            bend.right * (22 + 10 * e) +
            bend.forward * (-72 + 44 * e) +
            V3(0, 17.5 - 1.5 * e, 0);
        final coastAim = _mix(
          at + const V3(0, .5, 0),
          bend.position +
              bend.right * 46 +
              bend.forward * 80 +
              const V3(0, -8, 0),
          .46,
        );
        return Shot(
          eye,
          coastAim,
          41,
          hour: 19.82,
          weather: Weather.clear,
          headlamps: .9,
        );

      case 17:
        // M: Headlamps into dusk on the curving approach to Bixby Bridge.
        final eye = from(2.8 - .6 * e, 1.15 - .15 * e, -7.8 + 1.2 * e);
        return Shot(
          eye,
          at + const V3(0, .25, 0),
          40,
          hour: 19.95,
          weather: Weather.clear,
          headlamps: 1,
        );

      default:
        // BREATHE #2 (Exposure shift #2): Reveal of Bixby Creek Bridge at dusk,
        // then title in the sky.
        final mid = road.at((bridgeStart + bridgeEnd) / 2);
        final pull = _ease(_ramp(t, .9, 6.2)), drift = t * .32;
        V3 beside(double right, double high, double ahead) =>
            mid.position +
            mid.right * right +
            mid.forward * ahead +
            V3(0, high, 0);
        final eye = beside(
          16 + 136 * pull + drift,
          4.4 - 23 * pull + drift * .35,
          -86 + 120 * pull - drift,
        );
        return Shot(
          eye,
          _mix(
            at + const V3(0, .4, 0),
            beside(0, -13, 2),
            _ease(_ramp(t, 1.6, 5.2)),
          ),
          34 + 6 * pull,
          exposure: .16 * _ease(_ramp(t, .4, 3.0)),
          hour: 19.98 + .18 * _ease(_ramp(t, 0, 8)),
          weather: Weather.clear,
          headlamps: 1,
        );
    }
  }
}
