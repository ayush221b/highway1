import 'dart:math' as math;

import '../core/contracts.dart';
import '../core/road_line.dart';
import '../sim/traffic/traffic_system.dart';

/// Traffic measures lanes from the median. On a divided road the stored
/// line runs down the centre of each carriageway instead.
class TrafficRoad implements RoadModel {
  TrafficRoad(this.road, {this.northbound = false});
  final bool northbound;
  final RoadLine road;

  @override
  double get length => road.length;

  @override
  double project(double x, double z, {double? hint}) =>
      road.project(x, z, hint: hint);

  @override
  RoadPoint at(double s) {
    final p = road.at(s), wide = p.lanesSouth * p.laneWidth;
    if (!northbound && !p.divided) return p;
    final offset = northbound ? wide / 2 : p.rightLanes - wide;
    final at = p.position + p.right * offset;
    return RoadPoint(
      s: p.s,
      position: V3(at.x, at.y - offset * math.tan(p.bank), at.z),
      heading: p.heading,
      grade: p.grade,
      curvature: p.curvature,
      bank: p.bank,
      lanesSouth: northbound ? 0 : p.lanesSouth,
      lanesNorth: northbound ? p.lanesSouth : 0,
      laneWidth: p.laneWidth,
      shoulder: p.shoulder,
      speedLimit: p.speedLimit,
      kind: p.kind,
      divided: !northbound,
      northbound: northbound,
    );
  }
}

/// The way of everyone coming from Hearst Castle, as one road. Where both
/// directions share the pavement it is that road, and where the highway is
/// divided it is the other carriageway.
///
/// The stored line of a carriageway ends in the middle of the shared road.
/// Cars that followed it to the end stood in the southbound lane, facing
/// south. Here the line eases over to the shared one instead.
///
/// Distances run south, like those of the road itself. Lanes are measured
/// from the median.
class NorthRoute implements RoadModel {
  NorthRoute(this.south, List<RoadLine> norths) {
    final sides = [
      for (final r in norths)
        (
          r,
          _shared(south.project(r.at(0).position.x, r.at(0).position.z), -1),
          _shared(
            south.project(r.at(r.length).position.x, r.at(r.length).position.z),
            1,
          ),
        ),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    var from = 0.0, u = 0.0;
    void add(RoadLine? other, double a, double b) {
      final long = other?.length ?? b - a;
      if (long <= 0) return;
      _parts.add((other: other, from: a, to: b, u: u, length: long));
      u += long;
    }

    for (final (r, a, b) in sides) {
      if (b <= from) continue;
      add(null, from, a);
      add(r, a, b);
      from = b;
      _bends.addAll([_bend(a), _bend(b)]);
    }
    add(null, from, south.length);
    length = u;
  }

  final RoadLine south;
  final _parts =
      <({RoadLine? other, double from, double to, double u, double length})>[];
  static const _ease = 120.0;

  @override
  late final double length;

  /// The nearest place, going [way], where both directions share the road.
  double _shared(double s, int way) {
    while (s > 0 && s < south.length && south.at(s).divided) {
      s += way * south.step;
    }
    return s.clamp(0.0, south.length);
  }

  ({RoadLine? other, double from, double to, double u, double length}) _part(
    double u,
  ) {
    var lo = 0, hi = _parts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_parts[mid].u <= u) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return _parts[lo];
  }

  /// Whether both directions use the pavement at [u].
  bool shared(double u) => _part(u).other == null;

  /// Left edge of the southbound lanes. The paint and the lane count each
  /// change at their own place where the road splits, so take the nearer one.
  static double _innerEdge(RoadPoint p) => p.divided
      ? math.min(
          0,
          math.max(p.leftLanes, p.rightLanes - p.lanesSouth * p.laneWidth),
        )
      : 0;

  static const _reach = 280, _width = 48;
  final _bends = <(double, List<double>)>[];

  /// The inner edge near a split, moved over gradually. It takes the leftmost
  /// edge within some metres and then the average of those, so the line is
  /// smooth and never on our side of the real edge.
  (double, List<double>) _bend(double s) {
    final from = s - _reach, n = _reach ~/ 2 + 1, half = _width ~/ 4;
    final edges = [
      for (var i = 0; i < n; i++)
        _innerEdge(south.at((from + i * 4).clamp(0, south.length))),
    ];
    List<double> each(double Function(Iterable<double>) f) => [
      for (var i = 0; i < n; i++)
        f(edges.getRange(math.max(0, i - half), math.min(n, i + half + 1))),
    ];
    final least = each((w) => w.reduce(math.min));
    edges.setAll(0, least);
    return (from, each((w) => w.reduce((a, b) => a + b) / w.length));
  }

  double _keepOut(double s) {
    for (final (from, edge) in _bends) {
      final i = (s - from) / 4;
      if (i < 0 || i >= edge.length - 1) continue;
      final k = i.floor();
      return edge[k] + (edge[k + 1] - edge[k]) * (i - k);
    }
    return 0;
  }

  /// Where the median is, beside which these cars drive, and how much of that
  /// place is taken from the shared road (0 to 1).
  (V3, double) _median(double u) {
    final part = _part(u), t = (u - part.u).clamp(0.0, part.length);
    final other = part.other;
    if (other == null) {
      final p = south.at(part.from + t);
      return (p.position + p.right * _keepOut(p.s), 1);
    }
    final p = other.at(t), offset = p.lanesSouth * p.laneWidth / 2;
    final across = p.position + p.right * offset;
    final own = V3(across.x, across.y - offset * math.tan(p.bank), across.z);
    final reach = math.min(_ease, part.length / 2);
    final left = part.length - t, near = math.min(t, left);
    if (near >= reach) return (own, 0);
    final q = south.at(t < left ? part.from + t : part.to - left);
    final joint = q.position + q.right * _keepOut(q.s);
    final k = 1 - near / reach, w = k * k * (3 - 2 * k);
    var at = own + (joint - own) * w;
    // Never over the edge of the southbound lanes on the way there.
    final over = (at - joint).dot(q.right);
    if (over > 0) at = at - q.right * over;
    return (at, w);
  }

  @override
  RoadPoint at(double s) {
    final u = s.clamp(0.0, length), part = _part(u);
    final other = part.other;
    final p = other == null
        ? south.at(part.from + u - part.u)
        : other.at((u - part.u).clamp(0.0, part.length));
    final (at, joined) = _median(u);
    var heading = p.heading;
    if (other != null && joined > 0) {
      final a = _median(math.max(0, u - 8)).$1;
      final d = _median(math.min(length, u + 8)).$1 - a;
      heading = math.atan2(d.x, -d.z);
    }
    return RoadPoint(
      s: u,
      position: at,
      heading: heading,
      grade: p.grade,
      curvature: p.curvature,
      bank: p.bank,
      lanesSouth: 0,
      lanesNorth: other == null ? p.lanesNorth : p.lanesSouth,
      laneWidth: p.laneWidth,
      shoulder: p.shoulder,
      speedLimit: p.speedLimit,
      kind: p.kind,
      divided: false,
      northbound: other != null,
      infill: other == null ? p.infill : 0,
      leftLanes: other == null ? p.leftLanes : null,
      rightLanes: other == null ? p.rightLanes : null,
    );
  }

  /// The place beside [s] on the southbound line.
  double beside(double s, double x, double z) {
    for (final part in _parts) {
      if (s > part.to && !identical(part, _parts.last)) continue;
      final other = part.other;
      if (other == null) return part.u + (s - part.from).clamp(0, part.length);
      final along = (s - part.from) / math.max(1, part.to - part.from);
      return part.u +
          other.project(x, z, hint: along.clamp(0.0, 1.0) * part.length);
    }
    return length;
  }

  @override
  double project(double x, double z, {double? hint}) =>
      beside(south.project(x, z), x, z);
}

/// Everyone coming the other way.
class OncomingTraffic {
  OncomingTraffic(RoadLine south, List<RoadLine> norths)
    : this._(NorthRoute(south, norths));
  OncomingTraffic._(this.road)
    : traffic = TrafficSystem(
        road,
        southbound: false,
        share: (u) => road.shared(u) ? .5 : 1,
      );
  final NorthRoute road;
  final TrafficSystem traffic;
  double? _u;

  List<TrafficCar> get cars => traffic.cars;

  /// Clears the space around the player's next place.
  void restart() => _u = null;

  /// [s] is the player's place on the southbound line.
  void update(double dt, CarState player, double s) {
    final at = player.position, u = road.beside(s, at.x, at.z);
    if (_u == null || (u - _u!).abs() > 400) traffic.teleport(u);
    _u = u;
    traffic.update(dt, player, u);
  }
}
