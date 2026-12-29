import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';

import '../../core/contracts.dart';
import 'geometry.dart';
import 'placement.dart' show up;

/// Sidewalk height above terrain, or null outside a mapped street.
typedef WalkLift = double? Function(double x, double z);
typedef HeightAt = double Function(double x, double z);

/// A strip from a surveyed storefront to the first street surface. Depth
/// varies across the lot, e.g. where a driveway crosses a diagonal walk.
class ShopCourt {
  ShopCourt(this.a, this.b, {required this.threshold});
  final double threshold;
  final V3 a, b;
  late final double span = (b - a).length;
  late final V3 axis = (b - a).unit, out = axis.cross(up);
  late final int count = (span / 1.45).ceil();
  final List<({double depth, double lift})> ends = [];

  void sample(int i, WalkLift street, HeightAt road) {
    final p = a + axis * (span * i / count);
    // The highway clearance includes its sidewalk. The side-street
    // graph also tells us the actual lift of a dropped kerb.
    final highway = road(p.x, p.z);
    double? hit(double d) => street(p.x + out.x * d, p.z + out.z * d);
    if (highway <= 0 || hit(0) != null) {
      ends.add((depth: 0, lift: .04));
      return;
    }
    final limit = math.min(32.0, highway);
    for (var d = .4; d <= limit; d += .4) {
      final lift = hit(d);
      if (lift == null) continue;
      var lo = d - .4, hi = d;
      for (var j = 0; j < 4; j++) {
        final mid = (lo + hi) * .5;
        if (hit(mid) == null) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      ends.add((
        depth: hi + .055,
        lift: math.max(.025, (hit(hi) ?? lift) - .012),
      ));
      return;
    }
    // In the absence of a mapped path, keep a short entrance apron.
    ends.add((depth: highway <= 32 ? highway + .03 : 3.25, lift: .05));
  }

  /// The three metre setback includes the ends of the storefront, even
  /// if the sidewalk itself is already right against the door.
  double clearance(double x, double z) {
    final dx = x - a.x, dz = z - a.z;
    final along = dx * axis.x + dz * axis.z, off = dx * out.x + dz * out.z;
    final t = along.clamp(0.0, span);
    final side = (along - t).abs();
    final u = t * count / span, i = math.min(count - 1, u.floor());
    final depth = ends[i].depth + (ends[i + 1].depth - ends[i].depth) * (u - i);
    final toFront = math.sqrt(side * side + off * off) - 3;
    return math.min(toFront, math.max(side, math.max(-off, off - depth)));
  }

  /// Keep the door landing level under the pots, then blend into the
  /// terrain. At the kerb the mapped sidewalk always takes precedence.
  V3 vertex(int i, double t, HeightAt terrain) {
    final e = ends[i];
    final d = e.depth * t;
    final p = a + axis * (span * i / count) + out * d;
    final ground = terrain(p.x, p.z);
    final level = ground + .054 + (e.lift - .054) * t;
    if (e.depth == 0 || t == 1) return p + up * level;
    final landing = math.min(1.4, e.depth * .42);
    final blend = ((d - landing) / math.min(3.0, e.depth - landing)).clamp(
      0.0,
      1.0,
    );
    final rise = (threshold + .024 - level).clamp(0.0, .95);
    return p + up * (level + rise * (1 - blend));
  }

  void lay(Blocks m, V3 origin, HeightAt terrain) {
    final longest = ends.fold(0.0, (d, e) => math.max(d, e.depth));
    if (longest <= 0) return;
    final rows = (longest / 1.4).ceil();
    List<V3> column(int i) => [
      for (var j = 0; j <= rows; j++) vertex(i, j / rows, terrain) - origin,
    ];
    V3 foot(V3 p) =>
        V3(p.x, terrain(p.x + origin.x, p.z + origin.z) - origin.y - .06, p.z);

    m
      ..tag = 24
      ..detail = 0
      ..color = linearColor(0x99948d);
    var left = column(0);
    for (var i = 0; i < count; i++) {
      final right = column(i + 1);
      if (ends[i].depth > 0 || ends[i + 1].depth > 0) {
        for (var j = 0; j < rows; j++) {
          final a = left[j], b = left[j + 1], c = right[j + 1], d = right[j];
          m.quad(
            b,
            c,
            d,
            a,
            u0: i.toDouble(),
            u1: i + 1.0,
            v0: j + 1.0,
            v1: j.toDouble(),
          );
          // Close the exposed edges of the slab on sloping lots.
          if (i == 0) m.quad(foot(a), foot(b), b, a);
          if (i == count - 1) m.quad(foot(c), foot(d), d, c);
        }
      }
      left = right;
    }
  }
}

class ShopCourts {
  // The settlement runs before its street graph in the world's FIFO.
  // Defer the ray samples until the graph has published its walks.
  final _pending =
      <
        Object,
        ({List<ShopCourt> fronts, Node node, V3 origin, HeightAt height})
      >{};
  final _grid = <(int, int), List<ShopCourt>>{};
  final _active = <Object, List<((int, int), ShopCourt)>>{};

  void prepare(
    Object key,
    List<ShopCourt> fronts,
    Node node,
    V3 origin,
    HeightAt height,
  ) {
    if (fronts.isEmpty) return;
    _pending[key] = (
      fronts: fronts,
      node: node,
      origin: origin,
      height: height,
    );
  }

  double clearance(double x, double z) {
    final near = _grid[((x / 32).floor(), (z / 32).floor())];
    var clear = 1e9;
    if (near != null) {
      for (final c in near) {
        clear = math.min(clear, c.clearance(x, z));
      }
    }
    return clear;
  }

  Iterable<void> pave(
    Object key,
    Material material,
    WalkLift street,
    HeightAt road,
    void Function(int, int) refresh,
  ) sync* {
    final tile = _pending.remove(key);
    if (tile == null) return;
    final registered = _active[key] = [];
    final m = Blocks(textured: true, painted: true);
    final affected = <(int, int)>{};
    for (final c in tile.fronts) {
      for (var i = 0; i <= c.count; i++) {
        c.sample(i, street, road);
        if (i % 4 == 3) yield null;
      }
      c.lay(m, tile.origin, tile.height);
      final depth = c.ends.fold(0.0, (d, e) => math.max(d, e.depth));
      final offsets = c.out * depth;
      // Include room for the widest grass cards at the pavement edge.
      int low(double a, double b, double d) =>
          ((math.min(a, b) + math.min(0, d) - 6) / 32).floor();
      int high(double a, double b, double d) =>
          ((math.max(a, b) + math.max(0, d) + 6) / 32).floor();
      for (
        var i = low(c.a.x, c.b.x, offsets.x);
        i <= high(c.a.x, c.b.x, offsets.x);
        i++
      ) {
        for (
          var j = low(c.a.z, c.b.z, offsets.z);
          j <= high(c.a.z, c.b.z, offsets.z);
          j++
        ) {
          (_grid[(i, j)] ??= []).add(c);
          registered.add(((i, j), c));
          affected.add((i, j));
        }
      }
      yield null;
    }
    for (final (i, j) in affected) {
      refresh(i, j);
    }
    if (!m.empty) {
      tile.node.add(
        Node(name: 'Shop forecourts', mesh: Mesh(m.mesh(), material))
          ..shadowCastingMode = ShadowCastingMode.off,
      );
    }
  }

  void drop(Object key) {
    _pending.remove(key);
    final entries = _active.remove(key);
    if (entries == null) return;
    for (final (bucket, c) in entries) {
      final row = _grid[bucket]!..remove(c);
      if (row.isEmpty) _grid.remove(bucket);
    }
  }
}
