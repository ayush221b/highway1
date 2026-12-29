import 'dart:math' as math;

import '../core/contracts.dart';
import '../core/features.dart';
import '../core/road_line.dart';
import '../core/solids.dart';
import 'street/street_graph.dart';
import 'roadside/house_plan.dart';

typedef GroundHeight = double Function(double x, double z);

/// The footprint used to place a mesh. A tree has a trunk at tyre height
/// and a separate crown to check against the edge of an elevated deck.
class Footprint {
  const Footprint(this.base, this.radius, this.height, {this.crown = 0})
    : block = null;
  Footprint.polygon(Block b)
    : base = V3((b.left + b.right) * .5, b.low, (b.top + b.bottom) * .5),
      radius = 0,
      crown = 0,
      height = b.high - b.low,
      block = b;

  final V3 base;
  final double radius, height, crown;
  final Block? block;
  double get reach {
    final b = block;
    return b != null
        ? math.max(b.right - b.left, b.bottom - b.top) * .5
        : math.max(radius, crown > 0 ? crown + 2 : 0);
  }

  Footprint at(V3 p) {
    final b = block;
    if (b == null) return Footprint(p, radius, height, crown: crown);
    final d = p - base;
    return Footprint.polygon(
      Block([for (final v in b.ring) v + d], p.y, p.y + height),
    );
  }
}

Block boxAt(
  V3 center,
  V3 right,
  double halfW,
  double halfL,
  double low,
  double high,
) {
  final x = right * halfW, z = xzRight(right) * halfL;
  return Block(
    [center - x - z, center + x - z, center + x + z, center - x + z],
    low,
    high,
  );
}

/// Squared distance to the boundary, also testing containment. Works for
/// concave junctions and building lots.
bool _near(Block b, V3 p, double pad) {
  if (!b.near(p.x, p.z, pad + .001)) return false;
  var inside = false;
  var a = b.ring.last;
  for (final v in b.ring) {
    if ((a.z > p.z) != (v.z > p.z) &&
        p.x < (v.x - a.x) * (p.z - a.z) / (v.z - a.z) + a.x) {
      inside = !inside;
    }
    final dx = v.x - a.x, dz = v.z - a.z;
    final t =
        (((p.x - a.x) * dx + (p.z - a.z) * dz) /
                math.max(1e-10, dx * dx + dz * dz))
            .clamp(0.0, 1.0);
    final x = a.x + t * dx - p.x, z = a.z + t * dz - p.z;
    if (x * x + z * z <= pad * pad) return true;
    a = v;
  }
  return inside;
}

bool _overlap(Block a, Block b, double pad) {
  if (a.left > b.right + pad ||
      b.left > a.right + pad ||
      a.top > b.bottom + pad ||
      b.top > a.bottom + pad) {
    return false;
  }
  for (final v in a.ring) {
    if (_near(b, v, pad)) return true;
  }
  for (final v in b.ring) {
    if (_near(a, v, pad)) return true;
  }
  // A long fence can cross a lane with all four ends on dry ground.
  double turn(V3 i, V3 j, V3 k) =>
      (j.x - i.x) * (k.z - i.z) - (j.z - i.z) * (k.x - i.x);
  var p = a.ring.last;
  for (final q in a.ring) {
    var r = b.ring.last;
    for (final s in b.ring) {
      if (turn(p, q, r) * turn(p, q, s) < 0 &&
          turn(r, s, p) * turn(r, s, q) < 0) {
        return true;
      }
      r = s;
    }
    p = q;
  }
  return false;
}

class _Lane {
  _Lane(this.area, {this.deck = false, this.highway = false});
  final Block area;
  final bool deck, highway;
}

/// All carriageways share one spatial index. Keep every overlapping ribbon
/// (including a road looping over itself), not just its nearest station.
class Clearance {
  Clearance(List<RoadLine> roads, RoadFeatures features) {
    for (final road in roads) {
      final main = identical(road, roads.first);
      // Index short runs cheaply. Expand their tapered outlines only near
      // places where the game actually has something to put down.
      for (var i = 0; i < road.count - 1; i += 8) {
        final k = math.min(i + 4, road.count - 1);
        final x = road.x[k], z = road.z[k], pad = 4 * road.step + 34;
        final run = (road, i, main ? features : null);
        for (var a = _cell(x - pad); a <= _cell(x + pad); a++) {
          for (var b = _cell(z - pad); b <= _cell(z + pad); b++) {
            (_runs[(a, b)] ??= []).add(run);
          }
        }
      }
    }
  }
  static int _cell(double x) => (x / 32).floor();
  final _runs = <(int, int), List<(RoadLine, int, RoadFeatures?)>>{};
  final _lanes = <(int, int), List<_Lane>>{};
  final _streets = <Object, List<((int, int), _Lane)>>{};

  /// Near-model outlines, independent of which landmark meshes are visible.
  final landmarks = BlockMap();
  bool overlapsLandmark(Block b) {
    final footprint = Footprint.polygon(b);
    return landmarks
        .near(footprint.base.x, footprint.base.z, footprint.reach + .04)
        .any((other) => _overlap(other, b, .04));
  }

  int moved = 0, dropped = 0;
  void Function(String, Footprint, bool)? audit;
  void Function(String kind, bool moved)? onChange;
  void recordChange(String kind, {required bool moved}) {
    if (moved) {
      this.moved++;
    } else {
      dropped++;
    }
    onChange?.call(kind, moved);
  }

  void _insert(_Lane lane, [Object? owner]) {
    final b = lane.area;
    for (var i = _cell(b.left); i <= _cell(b.right); i++) {
      for (var j = _cell(b.top); j <= _cell(b.bottom); j++) {
        final key = (i, j);
        (_lanes[key] ??= []).add(lane);
        if (owner != null) (_streets[owner] ??= []).add((key, lane));
      }
    }
  }

  void addStreets(StreetGraph graph, {GroundHeight? ground}) {
    Block lane(List<V3> ring) {
      if (ground == null) {
        return Block(ring, double.negativeInfinity, double.infinity);
      }
      var lo = double.infinity, hi = -double.infinity;
      for (final v in ring) {
        final y = ground(v.x, v.z);
        lo = math.min(lo, y - 1);
        hi = math.max(hi, y + 4.5);
      }
      return Block(ring, lo, hi);
    }

    for (final seg in graph.segments) {
      final street = seg.street;
      if (street.isHighway) continue;
      final (l, r) = seg.laneEdges;
      _insert(
        _Lane(
          lane([
            seg.pointAt(0, l),
            seg.pointAt(0, r),
            seg.pointAt(seg.length, r),
            seg.pointAt(seg.length, l),
          ]),
        ),
        graph,
      );
    }
    for (final j in graph.junctions) {
      if (j.polygon.length >= 3 &&
          j.arms.any((a) => !a.segment.street.isHighway)) {
        _insert(_Lane(lane(j.polygon)), graph);
      }
    }
  }

  /// Keeps a way down to a beach free, at any height.
  void addTrack(List<V3> points, double wide) {
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final along = (b - a).unit, side = V3(-along.z, 0, along.x) * wide;
      _insert(
        _Lane(
          Block(
            [a - side, a + side, b + side, b - side],
            double.negativeInfinity,
            double.infinity,
          ),
        ),
      );
    }
  }

  void dropStreets(StreetGraph graph) {
    for (final (key, lane) in _streets.remove(graph) ?? const []) {
      final cell = _lanes[key]!..remove(lane);
      if (cell.isEmpty) _lanes.remove(key);
    }
  }

  final _expanded = <(RoadLine, int)>{};
  void _expand((int, int) key) {
    final runs = _runs.remove(key);
    if (runs == null) return;
    for (final (r, i, features) in runs) {
      if (!_expanded.add((r, i))) continue;
      var p = r.at(i * r.step);
      for (var k = i + 1; k <= i + 8 && k < r.count; k++) {
        final q = r.at(k * r.step);
        final a = Pavement.of(p), b = Pavement.of(q);
        final deck =
            p.kind == RoadKind.bridge ||
            q.kind == RoadKind.bridge ||
            (features?.bridges.contains((p.s + q.s) * .5) ?? false);
        final lo = math.min(p.position.y, q.position.y) - 1;
        final hi = math.max(p.position.y, q.position.y) + 4.5;
        _insert(
          _Lane(
            Block(
              [
                p.position + p.right * a.left,
                p.position + p.right * a.right,
                q.position + q.right * b.right,
                q.position + q.right * b.left,
              ],
              lo,
              hi,
            ),
            deck: deck,
            highway: true,
          ),
        );
        p = q;
      }
    }
  }

  /// Small, non-solid ground cover. Scanned trees include crowns and roots
  /// and use the same placement rule through TreePlanting.
  bool plant(V3 base, double radius, double height) =>
      place('plant', Footprint(base, radius, height), solid: false) != null;

  bool building(HousePlan lot) =>
      place(
        'building',
        Footprint.polygon(
          Block(lot.ring, lot.base - 1, lot.base + lot.wall + lot.rise),
        ),
      ) !=
      null;

  /// Adjacent slabs share exact edges with the asphalt. Test the interior
  /// of the raised face, allowing the common seam but no overhang.
  bool canPave(V3 a, V3 b, V3 c, V3 d) {
    final centre = (a + b + c + d) * .25;
    final ring = [
      for (final v in [a, b, c, d]) v + (centre - v) * .0001,
    ];
    final low = math.min(math.min(a.y, b.y), math.min(c.y, d.y));
    final high = math.max(math.max(a.y, b.y), math.max(c.y, d.y));
    return canStand(
      Footprint.polygon(Block(ring, low - .75, high + .1)),
      paving: true,
    );
  }

  bool canStand(
    Footprint item, {
    bool paving = false,
    bool highwayOnly = false,
  }) {
    final p = item.base, reach = item.reach + .15;
    for (var i = _cell(p.x - reach); i <= _cell(p.x + reach); i++) {
      for (var j = _cell(p.z - reach); j <= _cell(p.z + reach); j++) {
        final key = (i, j);
        _expand(key);
        final lanes = _lanes[key];
        if (lanes == null) continue;
        for (final lane in lanes) {
          if (highwayOnly && !lane.highway) continue;
          final a = lane.area;
          if (p.y > a.high || p.y + item.height < a.low) continue;
          if (!a.near(p.x, p.z, reach)) continue;
          final pad = paving ? 0.0 : (lane.highway ? .14 : .04);
          final block = item.block;
          if (block != null) {
            if (_overlap(a, block, pad)) return false;
          } else {
            final radius = lane.deck && item.crown > 0
                ? math.max(item.radius, item.crown + 2)
                : item.radius;
            if (_near(a, p, radius + pad)) return false;
          }
        }
      }
    }
    return true;
  }

  /// Keep surveyed structures fixed. For movable street furniture, search
  /// outwards in quarter-metre steps, checking the whole footprint again
  /// at its new ground height. Never move anything over four metres.
  /// Open sand beside the sea, where nothing is planted, farmed or fenced.
  bool Function(double x, double z)? openSand;
  static const _notOnSand = {
    'tree', 'shrub', 'hedge', 'crop', 'fence', 'tractors', 'crates', //
  };

  Footprint? place(
    String kind,
    Footprint item, {
    GroundHeight? ground,
    bool Function(V3)? suitable,
    bool solid = true,
    bool highwayOnly = false,
  }) {
    if (_notOnSand.contains(kind) &&
        (openSand?.call(item.base.x, item.base.z) ?? false)) {
      return null;
    }
    if (canStand(item, highwayOnly: highwayOnly)) {
      audit?.call(kind, item, solid);
      return item;
    }
    if (ground != null) {
      for (var step = 1; step <= 16; step++) {
        final r = step * .25;
        for (var k = 0; k < 16; k++) {
          final a = k * math.pi / 8;
          final x = item.base.x + r * math.cos(a),
              z = item.base.z + r * math.sin(a);
          final p = V3(x, ground(x, z), z);
          if (suitable != null && !suitable(p)) continue;
          final next = item.at(p);
          if (!canStand(next, highwayOnly: highwayOnly)) continue;
          recordChange(kind, moved: true);
          audit?.call(kind, next, solid);
          return next;
        }
      }
    }
    recordChange(kind, moved: false);
    return null;
  }
}
