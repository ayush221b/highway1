/// Lightweight cross-street traffic near the player. Cars drive along loaded
/// side streets, obey red traffic signals and stop signs, and yield to the
/// player and other cross-traffic vehicles.
library;

import 'dart:math' as math;

import '../../core/contracts.dart';
import 'signal_controller.dart';
import 'street_graph.dart';

class _CrossCar extends TrafficCar {
  _CrossCar(super.id, super.model, super.color, super.length);

  StreetSegment? segment;
  bool forward = true;
  double along = 0;
  double stopHold = 0;

  /// The streets it will take next. Known well before the highway, since a
  /// car may only start across if there is somewhere to go on the far side.
  final route = <(StreetSegment, bool)>[];
  (StreetSegment, bool)? get turn => route.firstOrNull;

  /// Metres still to go until the tail has left the highway. Above zero the
  /// car has started across and does not stop for anyone.
  double crossing = 0;
  double targetPace = 9.0;
}

/// Space reserved by one through vehicle. Project the whole path onto
/// the approaching street, including the distance travelled between frames.
class PriorityPath {
  const PriorityPath(this.start, this.end, this.radius);
  final V3 start, end;
  final double radius;

  static List<PriorityPath> through(
    CarState player,
    V3 anchor, {
    Iterable<TrafficCar> highway = const [],
    Iterable<V3> playerRoute = const [],
  }) {
    final pPos = player.position;
    final paths = [PriorityPath(pPos, pPos + player.velocity * 3, 2.6)];
    var prev = pPos;
    for (final p in playerRoute) {
      paths.add(PriorityPath(prev, p, 2.6));
      prev = p;
    }
    for (final car in highway) {
      if (xzDist(car.position, anchor) > 440) continue;
      final dir = V3(math.sin(car.heading), 0, -math.cos(car.heading));
      paths.add(
        PriorityPath(
          car.position,
          car.position + (dir * car.speed + car.drift) * 3,
          car.length * .5 + .4,
        ),
      );
    }
    return paths;
  }

  /// Travel remaining before the nose reaches the swept path. Keep moving
  /// out of the crossing if the closest point is already behind us.
  double room(V3 centre, V3 dir, double halfLength) {
    final a = start - centre, b = end - centre;
    final side = xzRight(dir);
    final x = a.dot(side), dx = (b - a).dot(side);
    final width = radius + 1.25;
    var lo = 0.0, hi = 1.0;
    if (dx.abs() < .0001) {
      if (x.abs() > width) return double.infinity;
    } else {
      final u = (-width - x) / dx, v = (width - x) / dx;
      lo = math.max(0, math.min(u, v));
      hi = math.min(1, math.max(u, v));
      if (lo > hi) return double.infinity;
    }
    final front = a.dot(dir), step = (b - a).dot(dir);
    final first = front + step * lo, last = front + step * hi;
    if (math.max(first, last) < 0) return double.infinity;
    final dy = a.y + (b.y - a.y) * ((lo + hi) * .5);
    if (dy.abs() > 4) return double.infinity;
    return math.min(first, last) - radius - halfLength - .65;
  }

  bool covers(V3 p, double reach) {
    final d = end - start;
    final t = ((p - start).dot(d) / math.max(.001, d.dot(d))).clamp(0.0, 1.0);
    final nearest = start + d * t;
    return (nearest.y - p.y).abs() < 4 && xzDist(nearest, p) < radius + reach;
  }
}

/// Seconds until someone on the highway could be at [at].
double highwayGap(V3 at, Iterable<TrafficCar> highway, CarState player) {
  var least = double.infinity;
  void someone(V3 p, V3 v, double half, double extra) {
    final to = at - p, d = xzDist(p, at), speed = v.length;
    if (d > 420 || (p.y - at.y).abs() > 12 && d < 40) return;
    if (d < half + 5) {
      least = 0;
    } else if (speed > 1 && to.dot(v) > 0) {
      least = math.min(least, (d - half - 3) / (speed + extra));
    }
  }

  for (final car in highway) {
    final dir = V3(math.sin(car.heading), 0, -math.cos(car.heading));
    someone(car.position, dir * car.speed + car.drift, car.length * .5, 1);
  }
  // People speed up without warning.
  someone(player.position, player.velocity, 2.3, 4);
  return least;
}

/// Seconds to cover [metres] from a [speed], pulling away gently to [pace].
double crossingTime(double metres, double speed, double pace) {
  const push = 2.2;
  final run = (pace * pace - speed * speed) / (2 * push);
  if (metres <= run) {
    return (math.sqrt(speed * speed + 2 * push * metres) - speed) / push;
  }
  return (pace - speed) / push + (metres - run) / pace;
}

/// Manages a pool of cross-street cars within ~260 m of the player/camera.
class CrossTraffic {
  CrossTraffic({int maxCars = 18, int seed = 19}) : _rng = math.Random(seed) {
    const lengths = [4.76, 4.10, 4.86, 5.48, 5.67, 4.68, 4.52];
    for (var i = 0; i < maxCars; i++) {
      final m = _rng.nextInt(lengths.length);
      _pool.add(_CrossCar(50000 + i, m, _rng.nextInt(14), lengths[m]));
    }
  }

  final math.Random _rng;
  final _pool = <_CrossCar>[];
  final _active = <_CrossCar>[];
  final _segments = <StreetSegment>[];
  final _arterials = <StreetSegment>[];
  final _byNode = <int, List<StreetSegment>>{};
  final _nets = <List<StreetSegment>>[];
  final _stopNodes = <int>{};
  final _live = <StreetSegment>{};

  double density = 0.85;

  /// Whether a circle of this radius is clear of the highway's lanes.
  bool Function(V3 p, double radius)? highwayClear;

  /// Where each street runs over the highway, in metres along the way driven.
  /// Map lines often end in the middle of a lane, and not every meeting of
  /// two roads has a junction, so this looks at the lanes themselves.
  final _lanes = <(StreetSegment, bool), List<(double, double)>>{};

  List<(double, double)> _highwayOn(
    StreetSegment seg,
    bool fwd,
    SurfaceHit Function(double x, double z) surfaceAt,
  ) => _lanes.putIfAbsent((seg, fwd), () {
    final clear = highwayClear;
    if (clear == null) return const [];
    final found = <(double, double)>[];
    double? from;
    final steps = seg.length.ceil();
    for (var i = 0; i <= steps; i++) {
      final u = seg.length * i / steps;
      final p = seg.pointAt(fwd ? u : seg.length - u, _laneOffset(seg, fwd));
      final free = clear(V3(p.x, surfaceAt(p.x, p.z).height, p.z), 1.15);
      if (!free) from ??= u;
      if ((free || i == steps) && from != null) {
        found.add((math.max(0, from - 1), free ? u : double.infinity));
        from = null;
      }
    }
    return found;
  });

  /// The next stretch of highway on the way of [c]: metres from its nose to
  /// the near edge, metres across, and a point in the middle. There is no way
  /// across when the road ends there. Two carriageways without room for a car
  /// between them count as one stretch.
  (double near, double? across, V3 middle)? _highwayAhead(
    _CrossCar c,
    SurfaceHit Function(double x, double z) surfaceAt,
  ) {
    var (seg, fwd) = (c.segment!, c.forward);
    final nose = (fwd ? c.along : seg.length - c.along) + c.length * .5;
    final room = c.length + 2;
    double? from, to; // Along the way, from the start of this street.
    V3? middle;
    var before = 0.0;
    for (var i = 0; ; i++) {
      for (final (a, b) in _highwayOn(seg, fwd, surfaceAt)) {
        final near = before + a, far = before + math.min(b, seg.length);
        if (from == null || to == null) {
          if (far < nose) continue;
          from = near;
          final u = (a + math.min(b, seg.length)) / 2;
          middle = seg.pointAt(fwd ? u : seg.length - u, 0);
        } else if (near - to > room) {
          return (from - nose, to - from, middle!);
        }
        to = far;
      }
      before += seg.length;
      if (from == null || to == null) {
        if (before - nose > 45) return null;
      } else {
        if (from - nose > 45) return null;
        if (before - to > room) return (from - nose, to - from, middle!);
      }
      if (i == c.route.length) {
        final next = i == 5
            ? null
            : _pickNext(
                seg,
                fwd ? seg.end : seg.start,
                fwd ? seg.forward : seg.forward * -1,
              );
        if (next == null) {
          return from == null ? null : (from - nose, null, middle!);
        }
        c.route.add(next);
      }
      (seg, fwd) = c.route[i];
    }
  }

  List<TrafficCar> get cars => _active;

  void rebuild(Iterable<StreetGraph> graphs) {
    _segments.clear();
    _arterials.clear();
    _byNode.clear();
    _stopNodes.clear();
    _live.clear();
    for (final g in graphs) {
      for (final seg in g.segments) {
        if (seg.street.isHighway || seg.street.roadClass < 2) continue;
        _live.add(seg);
        // Short links, such as the one between two carriageways, are driven
        // over. Cars only appear on longer streets.
        if (seg.length >= 18.0) {
          _segments.add(seg);
          if (seg.street.roadClass >= 3) _arterials.add(seg);
        }
        final keyA = _nodeKey(seg.start);
        final keyB = _nodeKey(seg.end);
        (_byNode[keyA] ??= []).add(seg);
        (_byNode[keyB] ??= []).add(seg);
      }
      for (final j in g.junctions) {
        if (j.hasStop && !j.hasSignal) _stopNodes.add(_nodeKey(j.center));
      }
    }
    _nets
      ..clear()
      ..addAll(_small(_live.toList(), _byNode));
    // Retire any active car whose segment was unloaded.
    _active.removeWhere((c) => c.segment == null || !_live.contains(c.segment));
    _lanes.removeWhere((key, _) => !_live.contains(key.$1));
    for (final c in _active) {
      final known = c.route.indexWhere((r) => !_live.contains(r.$1));
      if (known >= 0) c.route.length = known;
    }
  }

  /// Nameless lanes that meet no street, less than 250 m in all.
  static List<List<StreetSegment>> _small(
    List<StreetSegment> all,
    Map<int, List<StreetSegment>> at,
  ) {
    final seen = <StreetSegment>{}, small = <List<StreetSegment>>[];
    for (final first in all) {
      if (!seen.add(first)) continue;
      final net = [first];
      var length = 0.0, street = false;
      for (var i = 0; i < net.length; i++) {
        final seg = net[i];
        length += seg.length;
        street |= seg.street.roadClass > 2 || seg.street.name.isNotEmpty;
        for (final end in [seg.start, seg.end]) {
          net.addAll(at[_nodeKey(end)]!.where(seen.add));
        }
      }
      if (!street && length < 250) small.add(net);
    }
    return small;
  }

  /// Leaves out turning places and yards: small nets that never lead away from
  /// the roadside, like the one on the cliff at the Devil's Slide tunnel.
  /// Nobody drives round in those.
  void _dropYards(SurfaceHit Function(double x, double z) surfaceAt) {
    final clear = highwayClear;
    if (clear == null) return;
    bool beside(V3 p) => !clear(V3(p.x, surfaceAt(p.x, p.z).height, p.z), 28);
    for (final net in _nets) {
      if (!net.every((s) => beside(s.start) && beside(s.end))) continue;
      _segments.removeWhere(net.contains);
      for (final seg in net) {
        _byNode.remove(_nodeKey(seg.start));
        _byNode.remove(_nodeKey(seg.end));
      }
    }
    _nets.clear();
  }

  static int _nodeKey(V3 p) =>
      (p.x / 1.5).round() * 1000003 + (p.z / 1.5).round();

  void update(
    double dt,
    CarState player,
    double time,
    SignalController signals,
    SurfaceHit Function(double x, double z) surfaceAt, {
    V3? focus,
    List<PriorityPath>? priority,
    Iterable<TrafficCar> highway = const [],
  }) {
    if (dt <= 0 || _segments.isEmpty) {
      _active.clear();
      return;
    }
    if (_nets.isNotEmpty) _dropYards(surfaceAt);
    if (_segments.isEmpty) return;
    final target = (_pool.length * density).round().clamp(0, _pool.length);
    final pPos = player.position;
    final anchor = focus ?? pPos;

    final paths = priority ?? PriorityPath.through(player, anchor);
    bool reserved(V3 pos, double length) =>
        paths.any((path) => path.covers(pos, length * .5 + .8));

    // Despawn cars too far away (> 290 m from viewer).
    _active.removeWhere((c) {
      final dx = c.position.x - anchor.x, dz = c.position.z - anchor.z;
      return dx * dx + dz * dz > 290 * 290;
    });

    // Spawn nearby cross-street cars biased toward arterial cross streets
    // (Judah St, Lincoln Way, Main St, SR-92) so town streets feel alive.
    if (_active.length < target) {
      var tries = 42;
      while (_active.length < target && tries-- > 0) {
        final pickPool = _arterials.isNotEmpty && _rng.nextDouble() < 0.72
            ? _arterials
            : _segments;
        final seg = pickPool[_rng.nextInt(pickPool.length)];
        final mid = seg.pointAt(seg.length * 0.5);
        final d = xzDist(mid, anchor);
        if (d < 22 || d > 235) continue;
        final free = _pool.where((c) => !_active.contains(c)).firstOrNull;
        if (free == null) break;
        final fwd = seg.street.oneWay ? true : _rng.nextBool();
        final inset = ((fwd ? seg.startSetback : seg.endSetback) + 5.0).clamp(
          2.0,
          seg.length * 0.6,
        );
        // Turning off the highway, it starts beyond the last lane.
        final lanes = _highwayOn(seg, fwd, surfaceAt);
        if (lanes.any((h) => h.$1 < 2 && h.$2 > 60)) continue;
        final first = lanes
            .where((h) => h.$1 < 2)
            .fold(inset, (u, h) => math.max(u, h.$2 + free.length * .5 + .5));
        if (lanes.any((h) => h.$1 >= 2 && h.$1 < first + free.length + 4)) {
          continue;
        }
        if (first > seg.length - 6) continue;
        // One car at a time waits where the road ends at the highway.
        if (lanes.any((h) => h.$2.isInfinite) &&
            _active.any((o) => identical(o.segment, seg))) {
          continue;
        }
        final startAlong = fwd ? first : seg.length - first;
        final pos = seg.pointAt(startAlong, _laneOffset(seg, fwd));
        if (xzDist(pos, pPos) < 22) continue;
        if (_active.any((o) => xzDist(o.position, pos) < 16)) continue;
        free
          ..segment = seg
          ..forward = fwd
          ..along = startAlong
          ..crossing = 0
          ..stopHold = 0
          ..targetPace = seg.street.roadClass >= 3 ? 11.5 : 8.5
          ..speed = 7.0
          ..drift = V3.zero
          ..braking = false
          ..route.clear();
        _place(free, surfaceAt);
        if (reserved(free.position, free.length)) continue;
        _active.add(free);
      }
    }

    // Step each active cross-street car.
    for (var i = _active.length - 1; i >= 0; i--) {
      final c = _active[i];
      final seg = c.segment;
      if (seg == null) {
        _active.removeAt(i);
        continue;
      }
      final dir = c.forward ? seg.forward : seg.forward * -1;
      final h = xzHeading(dir);

      var want = c.targetPace, limit = double.infinity;
      void stopBefore(double clear) {
        limit = math.min(limit, math.max(0, clear));
        want = math.min(want, limit < .2 ? 0.0 : math.sqrt(2 * 2.8 * limit));
      }

      // 1. Obey traffic signals ahead!
      final sigStop = signals.redStopDistance(
        c.position,
        h,
        time,
        speed: c.speed,
        lookAhead: 45.0,
      );
      if (sigStop != null && c.crossing <= 0) {
        final clear = math.max(0.0, sigStop - c.length * 0.5 - 1.2);
        stopBefore(clear);
      }

      // 2. Obey stop signs at the approaching end of the segment.
      final distToEnd = c.forward ? (seg.length - c.along) : c.along;
      final endPt = c.forward ? seg.end : seg.start;
      final isStopSign = _stopNodes.contains(_nodeKey(endPt));
      if (isStopSign && distToEnd < 32 && c.stopHold >= 0 && c.crossing <= 0) {
        final clear = distToEnd - seg.street.halfWidth - 4;
        stopBefore(clear);
        if (clear < .25 && c.speed < .3) {
          if (c.stopHold == 0) c.stopHold = 1.4;
          c.stopHold -= dt;
          if (c.stopHold <= 0) c.stopHold = -1;
        }
      }

      // Check the exit lane before entering the junction. The next offset
      // can be several metres to the side on a sharp turn.
      if (distToEnd < 38 && c.crossing <= 0) {
        if (c.route.isEmpty) {
          if (_pickNext(seg, endPt, dir) case final next?) c.route.add(next);
        }
        if (c.turn case (final next, final fwd)) {
          final exit = next.pointAt(
            fwd ? .5 : next.length - .5,
            _laneOffset(next, fwd),
          );
          final point = V3(exit.x, c.position.y, exit.z);
          final out = fwd ? next.forward : next.forward * -1;
          if (reserved(point, c.length) ||
              paths.any((path) => path.room(point, out, c.length * .5) < 8)) {
            stopBefore(distToEnd - seg.street.halfWidth - 4);
          }
        }
      }
      if (c.crossing <= 0) {
        for (final path in paths) {
          stopBefore(path.room(c.position, dir, c.length * .5));
        }
        // Wait at the edge of the highway until there is time to get all the
        // way over. Stopping half way leaves a car standing in a lane.
        if (_highwayAhead(c, surfaceAt) case (
          final near,
          final across,
          final middle,
        )) {
          final over = near + (across ?? 0) + c.length + .5;
          final need = crossingTime(over, c.speed, c.targetPace) + 1.2;
          final go =
              across != null &&
              near < 6 &&
              sigStop == null &&
              (!isStopSign || c.stopHold < 0) &&
              limit > near + .5 &&
              !_active.any((o) => _inTheWay(c, o, near + across)) &&
              signals.holdsHighway(middle, time, need) &&
              highwayGap(
                    V3(middle.x, c.position.y, middle.z),
                    highway,
                    player,
                  ) >
                  need;
          if (go) {
            c.crossing = over;
          } else {
            stopBefore(near - .3);
          }
        }
      }
      // 3. Yield to the player car & other cross-traffic cars ahead.
      void yieldTo(V3 otherPos, double pad) {
        final rel = otherPos - c.position;
        final ahead = rel.dot(dir);
        if (ahead <= 0 || ahead > 30) return;
        final lat = rel.dot(xzRight(dir)).abs();
        if (lat > 2.6) return;
        final clear = math.max(0.0, ahead - pad);
        stopBefore(clear);
      }

      for (final o in _active) {
        if (identical(o, c)) continue;
        yieldTo(o.position, (c.length + o.length) * 0.5 + 2.2);
      }

      final oldV = c.speed;
      c.speed = (c.speed + (want - c.speed).clamp(-4.8 * dt, 2.2 * dt)).clamp(
        0.0,
        c.targetPace,
      );
      if (c.speed * dt > limit) c.speed = limit / dt;
      c.braking = c.speed < 0.4 || c.speed < oldV - 0.5 * dt;

      c.along += c.speed * dt * (c.forward ? 1.0 : -1.0);
      if (c.crossing > 0) c.crossing -= c.speed * dt;

      // Transition onto next connected segment at intersection.
      if (c.along >= seg.length || c.along <= 0) {
        final nextNode = c.forward ? seg.end : seg.start;
        final next = c.turn ?? _pickNext(seg, nextNode, dir);
        if (next == null) {
          _active.removeAt(i);
          continue;
        }
        if (c.route.isNotEmpty) c.route.removeAt(0);
        c
          ..segment = next.$1
          ..forward = next.$2
          ..along = next.$2 ? 0.5 : next.$1.length - 0.5
          ..stopHold = 0;
      }
      _place(c, surfaceAt);
    }
  }

  /// Whether [o] stands or creeps where [c] would leave the highway.
  bool _inTheWay(_CrossCar c, _CrossCar o, double far) {
    if (identical(o, c) || o.speed > 4) return false;
    final seg = c.segment!, dir = c.forward ? seg.forward : seg.forward * -1;
    final to = o.position - c.position, ahead = to.dot(dir);
    return ahead > 0 &&
        ahead < c.length * 1.5 + far + o.length * .5 + 3 &&
        to.dot(xzRight(dir)).abs() < 2.6;
  }

  (StreetSegment, bool)? _pickNext(
    StreetSegment current,
    V3 atNode,
    V3 currentDir,
  ) {
    final options = <(StreetSegment, bool, double)>[];
    for (final cand in _byNode[_nodeKey(atNode)] ?? const <StreetSegment>[]) {
      if (identical(cand, current)) continue;
      final atStart = (cand.start - atNode).length < 2.2;
      final atEnd = (cand.end - atNode).length < 2.2;
      if (!atStart && !atEnd) continue;
      if (!atStart && cand.street.oneWay) continue;
      final fwd = atStart;
      final dir = fwd ? cand.forward : cand.forward * -1;
      final align = dir.dot(currentDir);
      if (align < -0.5) continue; // no U-turns
      options.add((cand, fwd, align));
    }
    if (options.isEmpty) return null;
    // Prefer going straight through intersections.
    options.sort((a, b) => b.$3.compareTo(a.$3));
    final pick = options.length > 1 && _rng.nextDouble() < 0.25
        ? options[1]
        : options.first;
    return (pick.$1, pick.$2);
  }

  static double _laneOffset(StreetSegment seg, bool forward) {
    final (left, right) = seg.laneEdges;
    final centre = (left + right) * .5;
    if (seg.street.oneWay) return centre;
    return (centre + (forward ? right : left)) * .5;
  }

  static void _place(
    _CrossCar c,
    SurfaceHit Function(double x, double z) surfaceAt,
  ) {
    final seg = c.segment!;
    final p = seg.pointAt(c.along, _laneOffset(seg, c.forward));
    final hit = surfaceAt(p.x, p.z);
    final dir = c.forward ? seg.forward : seg.forward * -1;
    c.position = V3(p.x, hit.height, p.z);
    alignStreetCar(c, dir, hit.normal);
  }
}

/// Traffic meshes are rigid. Match the pitch and roll of the paving plane
/// under the car, using the same order as TrafficView's rotation.
void alignStreetCar(TrafficCar car, V3 dir, V3 normal) {
  car
    ..heading = xzHeading(dir)
    ..pitch = math.atan2(-normal.dot(dir), normal.y)
    ..roll = math.asin(normal.dot(xzRight(dir)).clamp(-1.0, 1.0))
    ..steer = 0;
}
