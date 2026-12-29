import 'dart:math' as math;

import '../../core/contracts.dart';
import 'placement.dart' show up;

typedef RoofFace = ({V3 a, V3 b, V3 c, bool end, (V3, V3)? verge});
typedef _Slope = double Function(V3);

double _turn(V3 a, V3 b, V3 c) =>
    (b.x - a.x) * (a.z - c.z) - (b.z - a.z) * (a.x - c.x);
bool _same(V3 a, V3 b) => a.x == b.x && a.z == b.z;

/// Decompose before clipping. Cutting the complete outline at a ridge can
/// otherwise connect the two wings of a U across the light well.
Iterable<(V3, V3, V3)> _ears(List<V3> ring) sync* {
  final poly = List.of(ring);
  while (poly.length > 2) {
    final n = poly.length;
    int? ear;
    for (var i = 0; i < n; i++) {
      final a = poly[(i + n - 1) % n], b = poly[i], c = poly[(i + 1) % n];
      final turn = _turn(a, b, c);
      if (turn < -1e-8) continue;
      if (turn > 1e-8) {
        var blocked = false;
        for (final p in poly) {
          if (_same(p, a) || _same(p, b) || _same(p, c)) continue;
          if (_turn(a, b, p) >= -1e-8 &&
              _turn(b, c, p) >= -1e-8 &&
              _turn(c, a, p) >= -1e-8) {
            blocked = true;
            break;
          }
        }
        if (blocked) continue;
        yield (a, b, c);
      }
      ear = i;
      break;
    }
    if (ear == null) {
      throw FormatException('Crossing roof outline at ${ring.first}');
    }
    poly.removeAt(ear);
  }
}

List<V3> _clip(List<V3> points, _Slope plane, _Slope other) {
  if (points.isEmpty) return points;
  final result = <V3>[];
  var a = points.last, da = plane(a) - other(a);
  for (final b in points) {
    final db = plane(b) - other(b);
    if ((da < 0 && db > 0) || (da > 0 && db < 0)) {
      result.add(a + (b - a) * (da / (da - db)));
    }
    if (db <= 0) result.add(b);
    a = b;
    da = db;
  }
  return result;
}

/// All heights relative to the wall plate. The lower envelope of two
/// sloping planes gives a gable, four a hip. Clip each ear and each wall
/// edge by the same half spaces, including cheeks facing into an inset.
Iterable<RoofFace> roofFaces(List<V3> ring, double rise, bool hip) sync* {
  if (rise == 0) {
    for (final (a, b, c) in _ears(ring)) {
      yield (a: a, b: b, c: c, end: false, verge: null);
    }
    return;
  }
  final edges = [
    for (var i = 0; i < ring.length; i++) ring[(i + 1) % ring.length] - ring[i],
  ];
  final along = edges.reduce((a, b) => a.dot(a) >= b.dot(b) ? a : b).unit;
  final across = along.cross(up);
  final planes = <_Slope>[];
  final triangles = _ears(ring).toList();
  final span = ring.map(across.dot);
  final half = (span.reduce(math.max) - span.reduce(math.min)) * .5;
  for (final axis in [across, if (hip) along]) {
    final coords = ring.map(axis.dot);
    final lo = coords.reduce(math.min), hi = coords.reduce(math.max);
    // Equal pitch on all four slopes leaves a ridge on a long rectangle.
    final scale = rise / math.max(.001, math.min(half, (hi - lo) * .5));
    planes.addAll([
      (p) => (axis.dot(p) - lo) * scale,
      (p) => (hi - axis.dot(p)) * scale,
    ]);
  }
  // A hip centred on a light well can lose its peak. Rescale to the
  // highest surviving ridge vertex, using the same factor on the cheeks.
  final facets = <(V3, V3, V3, _Slope)>[];
  var peak = 0.0;
  for (final plane in planes) {
    for (final (a, b, c) in triangles) {
      var poly = [a, b, c];
      for (final other in planes) {
        if (plane != other) poly = _clip(poly, plane, other);
      }
      for (var i = 2; i < poly.length; i++) {
        if (_turn(poly.first, poly[i - 1], poly[i]) > 1e-8) {
          facets.add((poly.first, poly[i - 1], poly[i], plane));
          peak = math.max(
            peak,
            math.max(
              plane(poly.first),
              math.max(plane(poly[i - 1]), plane(poly[i])),
            ),
          );
        }
      }
    }
  }
  final factor = peak > .001 ? rise / peak : 1.0;
  for (final (a, b, c, plane) in facets) {
    V3 lift(V3 p) => p + up * (plane(p) * factor);
    yield (a: lift(a), b: lift(b), c: lift(c), end: false, verge: null);
  }
  for (final plane in planes) {
    V3 lift(V3 p) => p + up * (plane(p) * factor);
    for (var i = 0; i < ring.length; i++) {
      final a = ring[i], d = edges[i], b = a + d;
      var lo = 0.0, hi = 1.0;
      for (final other in planes) {
        if (plane == other) continue;
        final da = plane(a) - other(a), db = plane(b) - other(b);
        if (da > 0 && db > 0) {
          hi = 0;
          break;
        }
        if (da > 0) lo = math.max(lo, da / (da - db));
        if (db > 0) hi = math.min(hi, da / (da - db));
      }
      if (hi - lo < 1e-7) continue;
      final l = a + d * lo, r = a + d * hi;
      if (plane(r) > .0001) {
        yield (
          a: l,
          b: r,
          c: lift(r),
          end: true,
          verge: plane(l) > .0001 ? null : (l, lift(r)),
        );
      }
      if (plane(l) > .0001) {
        yield (
          a: l,
          b: lift(r),
          c: lift(l),
          end: true,
          verge: (lift(l), lift(r)),
        );
      }
    }
  }
}
