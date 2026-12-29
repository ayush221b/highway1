import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import '../../core/features.dart';
import 'geometry.dart';
import 'fixtures.dart';
import 'placement.dart';

/// Prototypes are built once and shared by every section.
class Furniture {
  Furniture(this.concrete, this.hardware) {
    stud = _model((m) {
      m.color = linearColor(0xa39375);
      m.box(0, -.52, 0, .157, 1.304, .196);
      m.color = linearColor(0x847664);
      m.box(0, .487, 0, .17, .287, .221);
    }, matte);
    signPost = _model((m) {
      m.color = linearColor(0x968461);
      m.box(0, 0, 0, .104, 1, .115);
    }, matte);
    reflector = _model((m) {
      m.color = linearColor(0xe4e1ce);
      m.box(0, -.36, 0, .103, 1.48, .038);
      m.color = linearColor(0x211f1a);
      m.box(0, .824, .021, .101, .239, .012);
      m.color = linearColor(0xfff2cb);
      m.box(0, .885, .032, .069, .13, .014);
    }, matte);
    marker = _model((m) {
      // Shallow adhesive bed, sloped casing and two inset cat's eyes.
      m.color = linearColor(0x4c453c);
      m.box(0, -.006, 0, .103, .011, .082, flare: 1.06);
      m.color = linearColor(0xcfc9b9);
      m.box(0, .005, 0, .078, .014, .049, flare: 1.27);
      for (final side in [-1.0, 1.0]) {
        final bottom = V3(0, .005, .033 * side);
        final top = V3(0, .017, .027 * side);
        final half = right * (.033 * side);
        m.color = linearColor(0xfffdeb);
        m.quad(bottom - half, bottom + half, top + half, top - half);
      }
    }, matte);
    light = _model((m) => m.box(0, 0, 0, .20, .11, 2.8), luminous);
    terminal = _model((m) {
      m.color = linearColor(0xb9b7ae);
      m.box(0, .375, 0, .277, .47, .185);
      m.color = linearColor(0xfbb725);
      m.box(0, .409, .098, .248, .407, .024);
      m.color = linearColor(0x151713);
      for (final y in [.42, .604]) {
        m.quad(
          V3(-.12, y, .113),
          V3(.12, y + .101, .113),
          V3(.12, y + .183, .113),
          V3(-.12, y + .082, .113),
        );
      }
    }, matte);

    pole = _model((m) {
      m.color = linearColor(0x795338);
      const n = 10;
      m.tag = 1;
      V3 xy(int i, double radius, double y) => V3(
        math.cos(i * 2 * math.pi / n) * radius,
        y,
        math.sin(i * 2 * math.pi / n) * radius,
      );
      for (var i = 0; i < n; i++) {
        m.quad(
          xy(i, .176, -1),
          xy(i, .119, 10.45),
          xy(i + 1, .119, 10.45),
          xy(i + 1, .176, -1),
          u0: -1,
          u1: 10.45,
          v0: i / n,
          v1: (i + 1) / n,
        );
      }
      m.tag = 0;
      m.box(0, 9.54, .139, 2.58, .15, .145);
      m.box(0, 7.28, -.14, 1.08, .14, .139);
      for (final x in [-1.06, -.39, 1.06]) {
        m.color = linearColor(0x4e5753);
        m.box(x, 9.66, .139, .06, .223, .06);
        m.color = linearColor(0x96ad9e);
        for (final y in [9.78, 9.87]) {
          m.box(x, y, .139, .145, .063, .145, flare: 1.23);
        }
      }
      for (final s in [-1, 1]) {
        final a = V3(s * .07, 8.82, .22), b = V3(s * .78, 9.59, .22);
        m.color = linearColor(0x544d43);
        m.quad(a, b, b + up * .057, a + up * .057);
      }
    }, hardware);

    // San Francisco steel lamp post (19th Avenue): tapered steel shaft with
    // curved luminaire arm over the lanes, zero overhead timber wires.
    steelLamp = _model((m) {
      m.color = linearColor(0x4d555a);
      m.box(0, 0.0, 0, .34, .54, .34, flare: 1.2);
      m.color = linearColor(0x6c747a);
      const n = 8;
      V3 xy(int i, double r, double y) => V3(
        math.cos(i * 2 * math.pi / n) * r,
        y,
        math.sin(i * 2 * math.pi / n) * r,
      );
      for (var i = 0; i < n; i++) {
        m.quad(
          xy(i, .11, .50),
          xy(i + 1, .11, .50),
          xy(i + 1, .068, 8.45),
          xy(i, .068, 8.45),
        );
      }
      // Curved bracket arm extending over the carriageway (towards -X).
      const arm = [
        V3(0, 8.1, 0),
        V3(-.6, 8.65, 0),
        V3(-1.45, 8.92, 0),
        V3(-2.35, 8.96, 0),
      ];
      for (var i = 0; i < arm.length - 1; i++) {
        m.beam(
          arm[i],
          arm[i + 1],
          const V3(0, 0, 1),
          const V3(0, 0, 1),
          .042,
          -.042,
          .042,
        );
      }
      m.color = linearColor(0x7c848a);
      m.box(-2.45, 8.92, 0, .66, .13, .30, flare: 1.1);
      m.color = linearColor(0xf7e7be);
      m.box(-2.45, 8.85, 0, .44, .03, .18);
    }, steel);
  }
  final Material concrete, hardware;
  final steel = PhysicallyBasedMaterial()
    ..metallicFactor = .68
    ..roughnessFactor = .36;
  final matte = PhysicallyBasedMaterial()
    ..metallicFactor = 0
    ..roughnessFactor = .86;
  final wires = PhysicallyBasedMaterial()
    ..metallicFactor = .14
    ..doubleSided = true
    ..baseColorFactor = linearColor(0x343231);
  final luminous = UnlitMaterial()
    ..baseColorFactor = vm.Vector4(3.9, 3.53, 2.87, 1);

  Mesh _model(void Function(Blocks) build, Material material) {
    final m = Blocks(painted: true, textured: material == hardware);
    build(m);
    return Mesh(m.mesh(), material);
  }

  late final Mesh stud,
      signPost,
      reflector,
      marker,
      light,
      terminal,
      pole,
      steelLamp;
  Iterable<void> _rail(
    RoadModel road,
    GuardRail run,
    double a,
    double b,
    V3 origin,
    Node into,
    Copies copies, {
    bool barrier = false,
  }) sync* {
    final side = run.side;
    final lo = math.max(run.start, a), hi = math.min(run.end, b);
    if (lo >= hi) return;
    // Two convex corrugations on a galvanized W beam, or the battered toe
    // and steep upper face of a concrete median barrier.
    final profile = barrier
        ? const [
            (0.0, -.17),
            (0.0, .083),
            (.165, .325),
            (.241, .897),
            (.414, .897),
            (.49, .325),
            (.655, .083),
            (.655, -.17),
          ]
        : const [
            (.091, .473),
            (.049, .481),
            (0.0, .56),
            (.072, .638),
            (0.0, .719),
            (.05, .8),
            (.088, .802),
          ];
    V3 at(RoadPoint p, double dx, double h) {
      var scale = 1.0;
      if (barrier) {
        final from = run.start == 0 ? 10 : p.s - run.start;
        final to = run.end == road.length ? 10 : run.end - p.s;
        scale = .09 + .91 * (math.min(from, to) / 5).clamp(0, 1);
      }
      return p.atOffset(p.edge(side) + side * dx, h * scale) - origin;
    }

    Blocks sheet() =>
        Blocks(textured: true, capacity: 4096)..tag = barrier ? 1 : 2;
    var m = sheet();
    // Keep splice plates and bolt heads aligned to the post stations even
    // when the run is split across mesh batches or streaming sections.
    final start = barrier ? 0.0 : run.start;
    final offset = (lo - start) % (barrier ? 512 : 487.68);
    RoadPoint? prev;
    for (final p in railStations(road, side, lo, hi)) {
      if (prev != null) {
        for (var i = 1; i < profile.length; i++) {
          final (x, y) = profile[i - 1];
          final (u, v) = profile[i];
          final a = at(prev, x, y),
              b = at(prev, u, v),
              c = at(p, u, v),
              d = at(p, x, y);
          final from = offset + prev.s - lo, to = offset + p.s - lo;
          if (side > 0) {
            m.quad(a, b, c, d, u0: y, u1: v, v0: from, v1: to);
          } else {
            m.quad(d, c, b, a, u0: y, u1: v, v0: to, v1: from);
          }
        }
      }
      prev = p;
      if (m.vertices % 384 == 0) yield null;
      if (m.vertices >= 3800 || p.s == hi) {
        yield null;
        attach(
          into,
          m,
          barrier ? concrete : hardware,
          barrier ? 'Median' : 'W beam',
        );
        m = sheet();
        yield null;
      }
    }
    if (barrier) return;
    var posts = 0;
    for (final s in stations(lo, hi, 1.905, run.start + .56)) {
      if (++posts % 16 == 0) yield null;
      final p = road.at(s);
      copies.put(stud, at(p, .189, 0), p.right);
    }
    for (final s in [run.start, run.end]) {
      if (s >= lo && s <= hi) {
        final p = road.at(s);
        copies.put(
          terminal,
          at(p, .149, 0),
          p.right * (s == run.start ? 1 : -1),
        );
      }
    }
    yield null;
  }

  Iterable<void> build(
    RoadModel road,
    RoadFeatures features,
    double a,
    double b,
    V3 origin,
    double Function(double, double) ground,
    Node into,
    Copies copies,
    Fixtures fixtures,
  ) sync* {
    final rails = features.railsFor(road);
    yield null;
    for (final rail in rails.within(a, b)) {
      final cuts = <RoadRange>[
        ...features.bridges.within(rail.start, rail.end),
        ...features.tunnels.within(rail.start, rail.end),
      ]..sort((x, y) => x.start.compareTo(y.start));
      var start = rail.start;
      for (final cut in cuts) {
        if (start < cut.start) {
          yield* _rail(
            road,
            GuardRail(start, cut.start, rail.side),
            a,
            b,
            origin,
            into,
            copies,
          );
        }
        start = math.max(start, cut.end);
      }
      if (start < rail.end) {
        yield* _rail(
          road,
          GuardRail(start, rail.end, rail.side),
          a,
          b,
          origin,
          into,
          copies,
        );
      }
    }

    // Include the full approach ramps on either side of the requested slice.
    for (final run in features.mediansFor(road).within(a - 8, b + 8)) {
      yield* _rail(
        road,
        GuardRail(run.start, run.end, road.at(run.start).medianSide),
        a,
        b,
        origin,
        into,
        copies,
        barrier: true,
      );
    }
    yield null;
    for (final (at, right) in fixtures.markers) {
      copies.put(reflector, at - origin, right);
    }
    yield null;
    final amber = linearColor(0xf7b624), white = linearColor(0xf6f5e9);
    for (final s in stations(a, b, 7.62, 2)) {
      final p = road.at(s);
      final first = p.divided ? -p.lanesSouth * .5 : -p.lanesNorth.toDouble();
      for (var i = 1; i < p.lanesSouth + p.lanesNorth; i++) {
        final x = (first + i) * p.laneWidth;
        copies.put(
          marker,
          markerFoot(p, x) - origin,
          p.right,
          slope: p.grade,
          tint: !p.divided && x == 0 ? amber : white,
        );
      }
    }
    yield null;
    final cable = Blocks();
    V3? foot(double s) {
      final base = fixtures.poles[s];
      return base == null ? null : base - origin;
    }

    for (final s in stations(a, b, 35, 8)) {
      final x = foot(s);
      if (x == null) continue;
      final p = road.at(s);
      if (hasBuriedWires(p, features)) {
        // City steel lamp post with luminaire arm reaching over the street.
        copies.put(steelLamp, x, p.right * (-p.medianSide).toDouble());
        continue;
      }
      copies.put(pole, x, p.right);
      final y = foot(s + 35);
      if (y == null) continue;
      final q = road.at(s + 35);
      if (hasBuriedWires(q, features)) continue;
      for (final dx in [-1.06, -.39, 1.06, .41]) {
        V3 anchor(V3 base, RoadPoint frame) =>
            base +
            frame.right * dx +
            up * (dx == .41 ? 7.42 : 9.91) +
            frame.forward * (dx == .41 ? .14 : -.139);
        final v = anchor(x, p), w = anchor(y, q);
        V3 wire(double t) =>
            v + (w - v) * t - up * (4 * t * (1 - t) * (dx == .41 ? 1.04 : .72));
        for (var i = 0; i < 10; i++) {
          final c = wire(i / 10),
              d = wire((i + 1) / 10),
              thick = dx == .41 ? .037 : .022;
          cable.quad(c, d, d + up * thick, c + up * thick);
          cable.quad(c, d, d + p.right * thick, c + p.right * thick);
        }
      }
      yield null;
    }
    attach(into, cable, wires, 'Power lines', shadow: false);
    yield null;
  }
}
