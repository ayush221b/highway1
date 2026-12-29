import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';

import '../../core/contracts.dart';
import '../../core/features.dart';
import 'geometry.dart';
import 'placement.dart';

/// One open arch per baluster pair, built once. The sill and top rail are
/// separate continuous sweeps. Local +Z points back along the road.
Mesh railing(Material concrete) {
  final m = Blocks();
  m.box(0, .175, 0, .222, .585, .173);
  for (final side in [-1.0, 1.0]) {
    for (var i = 0; i < 5; i++) {
      double soffit(double u) => .605 + .148 * math.sqrt(1 - u * u);
      final a = i / 5, b = (i + 1) / 5;
      final k = side > 0 ? b : a, l = side > 0 ? a : b;
      m.beam(
        forward * (side * (.34 - .26 * k)),
        forward * (side * (.34 - .26 * l)),
        right,
        right,
        .105,
        soffit(k),
        .79,
        endLow: soffit(l),
        start: false,
        end: false,
      );
    }
  }
  return Mesh(m.mesh(), concrete);
}

/// Shared by the Bixby prototype and the section streamer. The 1932 general
/// plans (Hoehler, fig. 2.4) give a 320 ft opening, 120 ft rise, 5–8 ft
/// ribs and six north / three south approach spans of 40 ft.
Iterable<void> buildBridge(
  RoadBridge bridge,
  RoadPoint Function(double) at,
  double a,
  double b,
  V3 origin,
  double Function(double, double) ground,
  Node into,
  Material concrete,
  Copies copies,
  Mesh baluster,
) sync* {
  final arch = bridge.arch;
  final bixby = bridge.name.toLowerCase().contains('bixby');
  final span = math.min(
    bridge.length * .9,
    bixby
        ? 97.54
        : bridge.name.toLowerCase().contains('rocky')
        ? 72.85
        : bridge.length * .63,
  );
  final start =
      bridge.archStart ??
      (bridge.start + (bridge.length - span) * (bixby ? 2 / 3 : .5));
  final end = bridge.archEnd ?? (start + span);
  final lo = math.max(a, bridge.start), hi = math.min(b, bridge.end);
  bool owns(double s) => s >= lo && s < hi;
  final mid = at((start + end) * .5);
  final left = mid.edge(-1), rightEdge = mid.edge(1);
  final offset = (left + rightEdge) * .5;
  final girder = (rightEdge - left) * .35;
  V3 point(RoadPoint p, double x, [double y = 0]) => p.atOffset(x, y) - origin;
  double foot(V3 p) => ground(p.x + origin.x, p.z + origin.z) - origin.y - 1.4;
  var m = Blocks(capacity: 4096);
  void flush() {
    attach(into, m, concrete, bridge.name);
    m = Blocks(capacity: 4096);
  }

  // Clip continuous elements exactly at the section boundary. No internal
  // end caps: adjacent sections share just the perimeter of the cut.
  var pieces = 0;
  for (var s = lo; s < hi;) {
    final e = math.min(hi, s + 3), p = at(s), q = at(e);
    void beam(double x, double half, double low, double high) {
      m.beam(
        point(p, x),
        point(q, x),
        p.right,
        q.right,
        half,
        low,
        high,
        start: s == bridge.start,
        end: e == bridge.end,
      );
    }

    // Below the pavement even where it slopes away for drainage.
    beam(offset, (rightEdge - left) * .5 + .47, -.68, -.15);
    for (final side in [-1, 1]) {
      final x = mid.edge(side) + side * .224;
      beam(offset + side * girder, arch ? .38 : .53, arch ? -1.96 : -1.72, -.6);
      if (arch) {
        beam(x, .203, -.106, .212);
        beam(x, .174, .762, 1.002);
        beam(x, .191, .978, 1.036);
        beam(x, .218, -.73, -.536);
      } else {
        beam(x, .204, -.114, .29);
        beam(x, .144, .26, .94);
      }
    }
    s = e;
    if (m.vertices ~/ 920 > pieces) {
      pieces = m.vertices ~/ 920;
      yield null;
    }
    if (m.vertices >= 3700) {
      flush();
      pieces = 0;
      yield null;
    }
  }
  flush();
  yield null;

  if (arch) {
    final count = (bridge.length / .68).round().clamp(1, 100000);
    final pitch = bridge.length / count;
    var k = 0;
    for (final s in stations(lo, hi, pitch, bridge.start + pitch * .5)) {
      final p = at(s);
      for (final side in [-1, 1]) {
        final x = mid.edge(side) + side * .224;
        if ((s - start).abs() > 1.67 && (s - end).abs() > 1.67) {
          copies.put(
            baluster,
            point(p, x),
            p.right,
            depth: pitch / .68 * (1 - p.curvature * x) * .998,
            slope: p.grade,
          );
        }
      }
      if (++k % 16 == 0) yield null;
    }
  }

  // The two rib centrelines lie on the chord of the opening. Approach
  // girders follow the road, including the curve at the north abutment.
  final p0 = point(at(start), offset), p1 = point(at(end), offset);
  final dir = V3(p1.x - p0.x, 0, p1.z - p0.z).unit, side = V3(-dir.z, 0, dir.x);
  final rise = math.min(
    (end - start) * .375,
    bridge.height > 4 ? bridge.height * .82 : double.infinity,
  );
  double fraction(double s) => (s - start) / (end - start);
  double depth(double t) => .762 + .457 * math.pow((2 * t - 1).abs(), 1.6);
  V3 rib(double t, double x) =>
      p0 +
      (p1 - p0) * t +
      side * x -
      up * (2.65 + rise * math.pow((2 * t - 1).abs(), 2.15));
  if (arch && lo < end && hi > start) {
    for (var s = math.max(lo, start); s < math.min(hi, end);) {
      final e = math.min(math.min(hi, end), s + 1.65);
      final t = fraction(s), u = fraction(e);
      for (final x in [-girder, girder]) {
        m.beam(
          rib(t, x),
          rib(u, x),
          side,
          side,
          .686,
          -depth(t),
          depth(t),
          endLow: -depth(u),
          endHigh: depth(u),
          start: false,
          end: false,
        );
      }
      s = e;
      yield null;
      if (m.vertices > 3600) {
        flush();
        yield null;
      }
    }
    flush();
    yield null;
  }

  void upright(
    RoadPoint p,
    V3 base,
    double y,
    double top,
    double w,
    double d,
    double flare,
  ) {
    if (top > y) {
      m.post(
        V3(base.x, y, base.z),
        p.right,
        p.forward,
        w,
        top - y,
        d,
        flare: flare,
      );
    }
  }

  void tower(double s) {
    if (!owns(s)) return;
    final p = at(s), c = point(p, offset);
    final y = math.min(foot(c), rib(fraction(s), 0).y - 1.5);
    upright(p, c, y, c.y - .51, girder * 2, 2.18, 1.13);
    for (final sign in [-1, 1]) {
      final x = mid.edge(sign);
      final pier = point(p, x - sign * .42);
      upright(p, pier, math.min(y, foot(pier)), pier.y - .34, 1.87, 3.55, 1.32);
      final cap = point(p, x + sign * .48);
      upright(p, cap, cap.y - .45, cap.y + 1.26, .91, 3.34, 1.04);
      upright(p, cap, cap.y + 1.24, cap.y + 1.4, 1.025, 3.48, 1);
    }
    upright(p, c, c.y - 4, c.y - 2.85, girder * 2 + 2.2, 3.72, 1);
  }

  // One continuous haunch at each end of a bay, curving away from the
  // column. The central opening remains clear.
  void haunch(
    double s,
    double length,
    double x,
    double drop, {
    bool reverse = false,
  }) {
    for (var i = 0; i < 5; i++) {
      final p = at(s + length * i / 5), q = at(s + length * (i + 1) / 5);
      double bottom(double u) =>
          -1.93 - drop * (1 - math.sqrt(1 - (1 - u) * (1 - u)));
      m.beam(
        point(p, x),
        point(q, x),
        p.right,
        q.right,
        .351,
        bottom(reverse ? 1 - i / 5 : i / 5),
        -1.67,
        endLow: bottom(reverse ? 1 - (i + 1) / 5 : (i + 1) / 5),
        start: false,
        end: false,
      );
    }
  }

  Iterable<void> bays(double first, double last, int n, bool overArch) sync* {
    final pitch = (last - first) / n;
    for (var i = 0; i < n; i++) {
      final s = first + i * pitch;
      if (!owns(s)) continue;
      final p = at(s), c = point(p, offset);
      final t = fraction(s);
      final floor = overArch ? rib(t, 0).y + depth(t) - .32 : foot(c);
      final top = c.y - (arch ? 1.85 : 1.62);
      if (i != 0 && floor < top - .15) {
        for (final x in [-girder, girder]) {
          final base = overArch ? rib(t, x) : point(p, offset + x);
          upright(
            p,
            base,
            overArch ? floor : foot(base),
            top,
            arch ? .81 : 1.22,
            arch ? .74 : 1.36,
            overArch ? 1 : 1.14,
          );
        }
        for (var h = top; h > floor + .3; h -= 11) {
          upright(p, c, h - .76, h + .07, girder * 2 + .24, .62, 1);
        }
      }
      if (arch) {
        final drop = overArch
            ? math.min(1.32, math.max(0.0, top - floor - .24))
            : 1.65;
        for (final sign in [-1, 1]) {
          final x = offset + sign * girder;
          if (drop > .2) {
            haunch(s, pitch * .47, x, drop);
            haunch(s + pitch * .53, pitch * .47, x, drop, reverse: true);
          }
          // Outriggers under the overhanging slab, shallow at the fascia.
          for (final fraction in [.25, .75]) {
            final q = at(s + pitch * fraction);
            final normal = q.forward * (-sign.toDouble());
            m.beam(
              point(q, x),
              point(q, mid.edge(sign) + sign * .32),
              normal,
              normal,
              .205,
              -1.47,
              -.59,
              endLow: -.744,
            );
          }
        }
      }
      if (m.vertices > 3600) {
        yield null;
        flush();
      }
      yield null;
    }
  }

  if (arch) {
    tower(start);
    tower(end);
    yield null;
    yield* bays(
      bridge.start,
      start,
      bixby ? 6 : math.max(1, ((start - bridge.start) / 10).round()),
      false,
    );
    yield* bays(start, end, math.max(4, ((end - start) / 6.1).round()), true);
    yield* bays(
      end,
      bridge.end,
      bixby ? 3 : math.max(1, ((bridge.end - end) / 10).round()),
      false,
    );
  } else {
    yield* bays(
      bridge.start,
      bridge.end,
      math.max(1, (bridge.length / 22).round()),
      false,
    );
  }
  flush();
  yield null;
}
