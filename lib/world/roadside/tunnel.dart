import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import '../../core/features.dart';
import '../../core/lamps.dart';
import '../../core/road_line.dart';
import 'geometry.dart';
import 'placement.dart';

/// Height at which the arch springs from the walls.
const _spring = 2.8;

/// Metres of the bore with an outside, from each mouth.
const _casing = 24.0;

/// Middle of the bore across the road, half its width, and the rise of the
/// arch. The cut through the hill has to fit around the same section.
({double centre, double radius, double rise, bool pair}) tunnelBore(
  RoadRange tunnel,
  RoadModel road,
) {
  final mid = road.at((tunnel.start + tunnel.end) / 2);
  final pair = tunnel.name.toLowerCase().contains('lantos');
  final shift = tunnel is RoadTunnel ? tunnel.centreOffset : 0.0;
  final radius = (mid.edge(1) - mid.edge(-1)) * .5 + shift.abs() + 1.07;
  return (
    centre: (mid.edge(-1) + mid.edge(1)) * .5 + shift,
    radius: radius,
    rise: math.max(3.3, radius * (pair ? .77 : .57)),
    pair: pair,
  );
}

/// Metres from the road to the top of the lining.
double tunnelCeiling(RoadRange tunnel, RoadModel road) =>
    _spring + tunnelBore(tunnel, road).rise;

/// The bore the northbound road has to itself beside [tunnel], and that road.
/// Null where both directions share one.
(RoadLine, RoadTunnel)? otherBore(
  RoadRange tunnel,
  RoadLine road,
  List<RoadLine> norths,
) {
  if (!tunnelBore(tunnel, road).pair) return null;
  final mid = road.at((tunnel.start + tunnel.end) / 2).position;
  bool bored(RoadLine line, int i) =>
      i >= 0 && i < line.count && line.kind[i] == RoadKind.tunnel.index;
  for (final line in norths) {
    if (!line.passesNear(mid.x, mid.z)) continue;
    var a = (line.project(mid.x, mid.z) / line.step).round(), b = a;
    if (!bored(line, a)) continue;
    while (bored(line, a - 1)) {
      a--;
    }
    while (bored(line, b + 1)) {
      b++;
    }
    return (line, RoadTunnel(a * line.step, b * line.step, name: tunnel.name));
  }
  return null;
}

/// The lamps of [tunnel] over the southbound [road] and over whichever of the
/// northbound carriageways runs through it.
TunnelLamps tunnelLamps(
  RoadRange tunnel,
  RoadLine road, [
  List<RoadLine> norths = const [],
]) {
  final (:centre, :radius, :rise, :pair) = tunnelBore(tunnel, road);
  final mouth = road.at(tunnel.start), at = mouth.position;
  (double, double)? north;
  if (otherBore(tunnel, road, norths) case (final line, final own)?) {
    north = (own.start, tunnelBore(own, line).centre);
  }
  for (final line in pair ? const <RoadLine>[] : norths) {
    if (!line.passesNear(at.x, at.z)) continue;
    final s = line.project(at.x, at.z);
    final off = (line.at(s).position - at).dot(mouth.right);
    final middle = centre - off;
    if (middle.abs() < radius) north = (s, middle);
  }
  return TunnelLamps(
    north: north,
    start: tunnel.start,
    end: tunnel.end,
    centre: centre,
    radius: radius,
    spring: _spring,
    rise: rise,
  );
}

/// A horseshoe section with vertical walls down to the raised walk. [lit]
/// is the concrete whose shader works out the light of the lamps.
Iterable<void> buildTunnel(
  RoadRange tunnel,
  RoadModel road,
  double a,
  double b,
  V3 origin,
  Node into,
  Material concrete,
  Material lit,
  Copies copies,
  Mesh light,
) sync* {
  final lo = math.max(a, tunnel.start), hi = math.min(b, tunnel.end);
  final (:centre, :radius, :rise, :pair) = tunnelBore(tunnel, road);
  const spring = _spring, steps = 18;
  V3 point(RoadPoint p, double x, double y) =>
      p.atOffset(centre + x, y) - origin;
  V3 arch(RoadPoint p, int i, [double extra = 0]) {
    final t = math.pi * i / steps;
    return point(
      p,
      -(radius + extra) * math.cos(t),
      spring + (rise + extra) * math.sin(t),
    );
  }

  // The road surface itself belongs to the road builder.
  Blocks lining() =>
      Blocks(painted: true, textured: true, capacity: 4096)..tag = 2;
  Blocks walkway() => Blocks(textured: true, capacity: 1024);
  var shell = lining(), walk = walkway();
  for (var s = lo; s < hi;) {
    final e = math.min(hi, s + 4), p = road.at(s), q = road.at(e);
    final ambient =
        1 - .68 * (math.min(s - tunnel.start, tunnel.end - s) / 34).clamp(0, 1);
    void paint(int rgb) {
      final c = linearColor(rgb);
      shell.color = vm.Vector4(
        c.x * ambient,
        c.y * ambient,
        c.z * ambient,
        // Lets the shader take the painted darkness out again.
        ambient,
      );
    }

    final foot = point(p, 0, 0);
    (double, double, double) locate(V3 v) {
      final d = v - foot, x = d.dot(p.right), z = d.dot(p.forward);
      final y = d.y - z * p.grade + x * math.tan(p.bank);
      return (x, s - tunnel.start + z, y);
    }

    shell.locate = walk.locate = locate;

    void strip(V3 x, V3 y, V3 u, V3 v) {
      shell.quad(x, u, v, y);
    }

    V3 inward(int i) {
      final t = math.pi * i / steps;
      return (p.right * (math.cos(t) / radius) - up * (math.sin(t) / rise))
          .unit;
    }

    for (var i = 0; i < steps; i++) {
      paint(i == 3 || i == 14 ? 0x52504c : 0x797672);
      shell.quad(
        arch(p, i),
        arch(q, i),
        arch(q, i + 1),
        arch(p, i + 1),
        lowerNormal: inward(i),
        upperNormal: inward(i + 1),
      );
    }
    for (final side in [-1, 1]) {
      final x = side * radius;
      void stripe(double bottom, double top, int rgb) {
        paint(rgb);
        final y0 = side < 0 ? bottom : top, y1 = side < 0 ? top : bottom;
        strip(
          point(p, x, y0),
          point(p, x, y1),
          point(q, x, y0),
          point(q, x, y1),
        );
      }

      stripe(-.32, .55, 0x716f67);
      stripe(.55, 1.04, 0xc6c1af);
      stripe(1.04, 1.21, pair ? 0x527c80 : 0x947652);
      stripe(1.21, 2.57, 0xded9c8);
      stripe(2.57, spring, 0x858379);
      final k = x - side * .51;
      walk.beam(
        point(p, k, 0),
        point(q, k, 0),
        p.right,
        q.right,
        .496,
        -.16,
        .205,
        start: s == tunnel.start,
        end: e == tunnel.end,
      );
    }
    s = e;
    yield null;
    if (shell.vertices >= 3800 || s == hi) {
      yield null;
      attach(into, shell, lit, 'Tunnel lining');
      shell = lining();
      yield null;
      attach(into, walk, lit, 'Walkway');
      walk = walkway();
      yield null;
    }
  }
  for (final s in stations(lo, hi, 6, tunnel.start + 3)) {
    final p = road.at(s);
    for (final sign in [-1, 1]) {
      copies.put(
        light,
        point(p, radius * .55 * sign, spring + rise * .835 - .19),
        p.right,
      );
    }
  }
  yield null;
  // The lining is seen from inside only. Where the bore stands clear of the
  // hill it has walls and a roof around it, as far in as the hill can be cut.
  final top = spring + rise + (pair ? 1.44 : 2.05);
  for (final (from, to) in [
    (tunnel.start, tunnel.start + _casing),
    (tunnel.end - _casing, tunnel.end),
  ]) {
    final m = Blocks();
    for (var s = math.max(lo, from); s < math.min(hi, to);) {
      final e = math.min(math.min(hi, to), s + 4),
          p = road.at(s),
          q = road.at(e);
      void slab(double x, double half, double low, double high) => m.beam(
        point(p, x, 0),
        point(q, x, 0),
        p.right,
        q.right,
        half,
        low,
        high,
        start: s == from,
        end: e == to,
      );
      slab(-radius - .95, .35, -1.2, top - .5);
      slab(radius + .95, .35, -1.2, top - .5);
      slab(0, radius + 1.3, top - .62, top - .34);
      s = e;
    }
    attach(into, m, concrete, 'Casing');
    yield null;
  }
  for (final entry in [true, false]) {
    if (entry ? lo != tunnel.start : hi != tunnel.end) continue;
    final p = road.at(entry ? tunnel.start : tunnel.end);
    final sign = entry ? 1.0 : -1.0;
    final r = p.right * sign, f = p.forward * sign;
    final m = Blocks();
    void face(V3 x, V3 y, V3 u, V3 v) {
      if (entry) {
        m.quad(x, y, u, v);
      } else {
        m.quad(v, u, y, x);
      }
    }

    for (var i = 0; i < steps; i++) {
      final x = arch(p, i),
          y = arch(p, i + 1),
          u = arch(p, i, .47),
          v = arch(p, i + 1, .47);
      V3 crown(V3 k) => k + up * (top - (k - point(p, 0, 0)).dot(up));
      face(x - f * .29, y - f * .29, v - f * .29, u - f * .29);
      face(x, y, y - f * .29, x - f * .29);
      face(u - f * .29, v - f * .29, v, u);
      face(u, v, crown(v), crown(u));
    }
    for (final side in [-1, 1]) {
      m.post(
        point(p, side * (radius + .235), -.64) - f * .1,
        r,
        f,
        .47,
        spring + .64,
        .38,
      );
      m.post(
        point(p, side * (radius + .955), -.74) + f * .39,
        r,
        f,
        .97,
        top + .74,
        .78,
      );
      if (!pair) {
        m.post(
          point(p, side * (radius + 1.33), -.46),
          r,
          f,
          1.16,
          top + .94,
          1.4,
          flare: 1.25,
        );
      }
    }
    m.post(point(p, 0, top - .04), r, f, 2 * radius + 2.94, .32, 1.18);
    m.post(point(p, 0, top - .51), r, f, 2 * radius + 2.87, .16, .53);
    attach(into, m, concrete, 'Headwall');
    yield null;
  }
}
