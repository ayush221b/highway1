import 'dart:math' as math;

import '../core/contracts.dart';
import '../core/drive_surface.dart';
import '../core/features.dart';
import '../core/road_line.dart';
import '../core/solids.dart';
import '../sim/autopilot.dart';
import '../sim/car/car.dart';
import '../sim/car/damage.dart';
import '../sim/traffic/traffic_system.dart';
import '../world/roadside/placement.dart';
import '../world/roadside/fixtures.dart';

/// A wall beside the road, as seen from the line: where its near face is and
/// how thick it is, both in metres outwards.
class _Wall {
  const _Wall(this.kind, this.face, this.thick);
  final Solid kind;
  final double face, thick;
}

/// One carriageway and what stands along it.
class _Side {
  _Side(this.road, this.features, this.streamed);
  final bool streamed;
  final RoadLine road;
  final RoadFeatures features;
  double? hint;

  /// Upright things near the car, listed again every [_stretch] metres.
  final posts = <Post>[];
  double _listed = double.nan;
  static const _stretch = 40.0;

  _Wall? wall(RoadPoint p, int side) {
    final edge = side < 0 ? -Pavement.of(p).left : Pavement.of(p).right;
    final s = p.s;
    if (p.kind == RoadKind.tunnel) return _Wall(Solid.tunnel, edge + .8, 2);
    if (p.kind == RoadKind.bridge || features.bridges.contains(s)) {
      return _Wall(Solid.bridge, edge + .02, .42);
    }
    if (p.divided && side == p.medianSide) {
      if (features.mediansFor(road).contains(s)) {
        return _Wall(Solid.divider, edge, .655);
      }
    }
    for (final r in features.railsFor(road).within(s - .01, s + .01)) {
      if (r.side == side) return _Wall(Solid.rail, edge, .3);
    }
    return null;
  }

  void list(double s) {
    if ((s - _listed).abs() < _stretch) return;
    _listed = s;
    posts.clear();
    final a = math.max(0.0, s - _stretch * 2);
    final b = math.min(road.length, s + _stretch * 2);
    void post(V3 at, double radius, double tall, Solid kind) =>
        posts.add(Post(at.x, at.z, radius, at.y - 2.5, at.y + tall, kind));
    if (!streamed) posts.addAll(Fixtures(road, features, a, b).posts);
    // The blunt ends of rails and dividers.
    for (final side in const [-1, 1]) {
      var had = wall(road.at(a), side);
      for (var at = a + 1; at <= b; at += 1) {
        final p = road.at(at), now = wall(p, side);
        if ((now == null) != (had == null)) {
          final w = (now ?? had)!;
          post(
            p.atOffset(side * (w.face + w.thick / 2)),
            w.thick / 2,
            .9,
            w.kind,
          );
        }
        had = now;
      }
    }
  }
}

/// Upright posts (signals, lamps, signs, hydrants) by place, added and
/// dropped with the street tile they stand on.
class PostMap {
  static const _cell = 64.0;
  final _cells = <(int, int), List<Post>>{};
  final _owned = <Object, List<Post>>{};

  int get length => _owned.values.fold(0, (n, l) => n + l.length);

  void add(Object owner, Post p) {
    (_owned[owner] ??= []).add(p);
    final key = ((p.x / _cell).floor(), (p.z / _cell).floor());
    (_cells[key] ??= []).add(p);
  }

  void addAll(Object owner, Iterable<Post> posts) {
    for (final p in posts) {
      add(owner, p);
    }
  }

  void drop(Object owner) {
    for (final p in _owned.remove(owner) ?? const <Post>[]) {
      final key = ((p.x / _cell).floor(), (p.z / _cell).floor());
      final cell = _cells[key];
      cell?.remove(p);
      if (cell != null && cell.isEmpty) _cells.remove(key);
    }
  }

  Iterable<Post> near(double x, double z, double reach) sync* {
    for (
      var i = ((x - reach) / _cell).floor();
      i <= ((x + reach) / _cell).floor();
      i++
    ) {
      for (
        var j = ((z - reach) / _cell).floor();
        j <= ((z + reach) / _cell).floor();
        j++
      ) {
        final list = _cells[(i, j)];
        if (list == null) continue;
        for (final p in list) {
          final dx = p.x - x, dz = p.z - z;
          if (dx * dx + dz * dz <= (reach + p.radius) * (reach + p.radius)) {
            yield p;
          }
        }
      }
    }
  }
}

/// Stops the car at everything solid: rails, dividers, bridge and tunnel
/// walls, poles, signs, trees, buildings, street hardware and other cars.
/// Positions come from the same functions that draw them.
class Collisions {
  Collisions(
    RoadLine road,
    RoadFeatures features,
    this.traffic, {
    List<(RoadLine, RoadFeatures)> others = const [],
    BlockMap? buildings,
    PostMap? extraPosts,
    bool streamed = false,
    this.extraCars,
    this.dynamicBlocks,
    this.trunks,
  }) : _sides = [
         _Side(road, features, streamed),
         for (final (r, f) in others) _Side(r, f, streamed),
       ],
       buildings = buildings ?? BlockMap(),
       extraPosts = extraPosts ?? PostMap();

  final List<_Side> _sides;
  final List<TrafficSystem> traffic;
  final BlockMap buildings;
  final PostMap extraPosts;

  /// Additional moving vehicles (such as cross-street traffic).
  final Iterable<TrafficCar> Function()? extraCars;

  /// Moving solid blocks (such as an animated Muni tram).
  final Iterable<Block> Function()? dynamicBlocks;

  /// Trunk extents stop at the tree top, even beneath a viaduct.
  final Iterable<Post> Function(double x, double z, double reach)? trunks;

  /// Keep all contact points on loaded tiles through the next step. A missing
  /// height below a single corner acts like a floor at the car's centre.
  static bool groundLoaded(CarState state, OpenGround ground, double dt) {
    const radius = 2.5; // Half diagonal of the car, including a small margin.
    final p = state.position, v = state.velocity;
    final left = p.x - radius + math.min(0.0, v.x * dt);
    final right = p.x + radius + math.max(0.0, v.x * dt);
    final near = p.z - radius + math.min(0.0, v.z * dt);
    final far = p.z + radius + math.max(0.0, v.z * dt);
    return ground.height(left, near) != null &&
        ground.height(right, near) != null &&
        ground.height(left, far) != null &&
        ground.height(right, far) != null;
  }

  /// The car from above, metres from its centre of mass.
  static const halfWide = .95, front = 2.25, back = 2.15;
  static const _corners = [
    V3(-.95, 0, -2.25), V3(.95, 0, -2.25), V3(-.95, 0, 2.15), //
    V3(.95, 0, 2.15), V3(-.96, 0, 0), V3(.96, 0, 0),
  ];

  static const _theirMass = 1600.0;

  /// Ids of the cars touched this frame.
  final touched = <int>{};

  /// Every knock of this frame, for damage.
  final blows = <Blow>[];

  void _knock(CarState c, V3 at, V3 push, double speed, Solid into) {
    if (speed < .8) return;
    // The opposite of the car's attitude brings a world direction home.
    V3 home(V3 v) {
      final q = V3(-c.qx, -c.qy, -c.qz), t = q.cross(v) * 2;
      return v + t * c.qw + q.cross(t);
    }

    blows.add(Blow(home(at - c.position), home(push).unit, speed, into));
  }

  /// Where bodywork scrapes along a wall this frame: the place, the way out of
  /// the wall, and what it is.
  final rubs = <(V3, V3, Solid)>[];

  /// What was hit hardest this frame, and how fast the car was going before.
  Solid? hit;
  double speedBefore = 0;
  double _hardest = 0;
  final _brushed = <Post>[];

  void _struck(Solid what, [double how = 1]) {
    if (hit == null || how > _hardest) {
      hit = what;
      _hardest = how;
    }
  }

  /// The road under the car, whichever carriageway that is.
  RoadPoint? roadUnder(CarState state) {
    for (final side in _sides) {
      final s = side.hint;
      if (s == null) continue;
      final p = side.road.at(s), d = state.position - p.position;
      final off = d.dot(p.right), pave = Pavement.of(p);
      if (off < pave.left - 1 || off > pave.right + 1) continue;
      if (d.y.abs() < 3 && d.dot(p.forward).abs() < 6) return p;
    }
    return null;
  }

  void resolve(Car car, double s) => step(car, s, 0, const DriveInput());

  /// Keep each move far shorter than the car or any wall is thick, including
  /// after a slow frame. Car.step still integrates at its usual fixed rate.
  void step(Car car, double s, double dt, DriveInput input) {
    touched.clear();
    blows.clear();
    rubs.clear();
    hit = null;
    _hardest = 0;
    final state = car.state;
    speedBefore = state.velocity.length;
    _sides.first.hint = s;
    for (final side in _sides) {
      _find(side, state);
    }
    final count = (speedBefore * dt / .3).ceil().clamp(1, 40);
    for (var i = 0; i < count; i++) {
      car.step(dt / count, input);
      final p = state.position;
      for (final side in _sides) {
        if (side.hint == null) continue;
        side.hint = side.road.project(p.x, p.z, hint: side.hint);
        _walls(car, state, side);
        for (final post in side.posts) {
          _post(car, state, post);
        }
      }
      if (trunks case final near?) {
        for (final trunk in near(p.x, p.z, 4)) {
          _post(car, state, trunk);
        }
      }
      for (final post in extraPosts.near(p.x, p.z, 4)) {
        _post(car, state, post);
      }
      for (final b in buildings.near(p.x, p.z, 2.6)) {
        _block(car, state, b);
      }
      if (dynamicBlocks case final dyn?) {
        for (final b in dyn()) {
          if (b.near(p.x, p.z, 2.6)) _block(car, state, b);
        }
      }
      _cars(car, state);
    }
  }

  void _find(_Side side, CarState state) {
    final p = state.position;
    if (side.hint == null && !side.road.passesNear(p.x, p.z)) return;
    final s = side.road.project(p.x, p.z, hint: side.hint);
    final at = side.road.at(s).position;
    final dx = at.x - p.x, dz = at.z - p.z;
    side.hint = dx * dx + dz * dz < 3600 ? s : null;
    if (side.hint != null) side.list(s);
  }

  void _walls(Car car, CarState state, _Side side) {
    final road = side.road, here = road.at(side.hint!);
    final up = state.position.y - here.position.y;
    // Over the top, or on another road below.
    if (up > 1.9 && here.kind != RoadKind.tunnel || up < -3) return;
    final to = state.position - here.position;
    if (to.dot(here.forward).abs() > 6) return;
    final centre = to.dot(here.right);
    if (centre.abs() > 40) return;
    for (final hand in const [-1, 1]) {
      for (final c in _corners) {
        final at = state.position + Autopilot.rotate(state, c);
        final flat = at - here.position;
        final p = road.at(side.hint! + flat.dot(here.forward));
        final w = side.wall(p, hand);
        if (w == null) continue;
        final right = p.right, off = (at - p.position).dot(right) * hand;
        final double depth;
        final V3 normal;
        // The side the middle of the car is on is the side it stays on.
        if (centre * hand < w.face + w.thick / 2) {
          depth = off - w.face;
          normal = right * -hand.toDouble();
        } else {
          depth = w.face + w.thick - off;
          normal = right * hand.toDouble();
        }
        if (depth <= 0 || depth > 1.6) continue;
        final closing = -state.velocity.dot(normal);
        _struck(w.kind, closing);
        if (rubs.length < 12) rubs.add((at + normal * depth, normal, w.kind));
        // A rubbing sill distributes pressure along the wall. A succession
        // of corner impulses would steer the car away at every new joint.
        final sliding =
            closing.abs() <= state.velocity.length * .14 &&
            Autopilot.forwardOf(state).dot(normal).abs() < .18;
        if (sliding) {
          car.collideWith(state.position, normal, depth, friction: .06);
        } else {
          _knock(state, at, normal, closing, w.kind);
          car.collideWith(at, normal, depth, friction: .2);
        }
      }
    }
  }

  void _post(Car car, CarState state, Post post) {
    final p = state.position, dx = post.x - p.x, dz = post.z - p.z;
    if (dx * dx + dz * dz > 12) return;
    if (p.y - .45 > post.high || p.y + .8 < post.low) return;
    final f = Autopilot.forwardOf(state), l = math.sqrt(f.x * f.x + f.z * f.z);
    if (l < 1e-6) return;
    final fx = f.x / l, fz = f.z / l;
    // Right and forward of the car.
    final x = -dx * fz + dz * fx, y = dx * fx + dz * fz;
    final cx = x.clamp(-halfWide, halfWide), cy = y.clamp(-back, front);
    var nx = cx - x, ny = cy - y, gap = math.sqrt(nx * nx + ny * ny);
    double depth;
    var px = cx, py = cy;
    if (gap > 1e-6) {
      depth = post.radius - gap;
      if (depth <= 0) return;
      nx /= gap;
      ny /= gap;
    } else {
      // Already inside the bodywork: leave by the nearest side.
      final side = halfWide - x.abs();
      final end = y > 0 ? front - y : back + y;
      if (side < end) {
        nx = x > 0 ? -1 : 1;
        ny = 0;
        px = x > 0 ? halfWide : -halfWide;
        depth = side + post.radius;
      } else {
        nx = 0;
        ny = y > 0 ? -1 : 1;
        py = y > 0 ? front : -back;
        depth = end + post.radius;
      }
    }
    if (post.kind == Solid.marker) {
      // Plastic markers bend over and spring back.
      if (_brushed.contains(post)) return;
      _brushed.add(post);
      if (_brushed.length > 6) _brushed.removeAt(0);
      _struck(Solid.marker);
      car.brush(1.4);
      return;
    }
    V3 world(double a, double b) => V3(-fz * a + fx * b, 0, fx * a + fz * b);
    final normal = world(nx, ny);
    _struck(post.kind, -state.velocity.dot(normal));
    final at = p + world(px, py);
    _knock(state, at, normal, -state.velocity.dot(normal), post.kind);
    car.collideWith(at, normal, math.min(depth, .6));
  }

  void _block(Car car, CarState state, Block b) {
    final y = state.position.y;
    if (y - .4 > b.high || y + .8 < b.low) return;
    for (final c in _corners) {
      final at = state.position + Autopilot.rotate(state, c);
      if (b.out(at.x, at.z) case (final normal, final depth)?) {
        _struck(Solid.building, -state.velocity.dot(normal));
        _knock(state, at, normal, -state.velocity.dot(normal), Solid.building);
        car.collideWith(at, normal, math.min(depth, .6));
      }
    }
    // A corner of the building between two corners of the car.
    for (final v in b.ring) {
      _post(car, state, Post(v.x, v.z, .05, b.low, b.high, Solid.building));
    }
  }

  void _cars(Car car, CarState state) {
    for (final system in traffic) {
      _againstList(system.cars, car, state, system: system);
    }
    if (extraCars case final more?) {
      _againstList(more(), car, state);
    }
  }

  void _againstList(
    Iterable<TrafficCar> cars,
    Car car,
    CarState state, {
    TrafficSystem? system,
  }) {
    for (final t in cars) {
      final gap = t.position - state.position;
      // Traffic positions are at tyre height, ours at the centre of mass.
      if ((gap.y + Car.comHeight).abs() > 1.8 ||
          gap.x * gap.x + gap.z * gap.z > 90) {
        continue;
      }
      final f = V3(math.sin(t.heading), 0, -math.cos(t.heading));
      final r = V3(math.cos(t.heading), 0, math.sin(t.heading));
      final halfL = t.length / 2, halfW = t.length > 6 ? 1.2 : .95;
      // Test both cars' forward and side axes. Corner depth alone makes
      // two aligned bumpers push sideways, even in a head-on crash.
      final forward = Autopilot.forwardOf(state);
      final mf = V3(forward.x, 0, forward.z).unit;
      final mr = V3(-mf.z, 0, mf.x);
      double ours(V3 axis) =>
          2.2 * mf.dot(axis).abs() + .95 * mr.dot(axis).abs();
      double other(V3 axis) =>
          halfL * f.dot(axis).abs() + halfW * r.dot(axis).abs();
      var depth = double.infinity;
      var normal = V3.zero;
      for (final axis in [f, r, mf, mr]) {
        final offset = gap.dot(axis);
        final overlap = ours(axis) + other(axis) - offset.abs();
        if (overlap < depth) {
          depth = overlap;
          normal = offset > 0 ? axis * -1 : axis;
        }
      }
      if (depth <= 0) continue;
      // Apply the impulse in the middle of the overlapping faces.
      final tangent = V3(-normal.z, 0, normal.x);
      final side = gap.dot(tangent), a = ours(tangent), b = other(tangent);
      final arm = (math.max(-a, side - b) + math.min(a, side + b)) / 2;
      final point = state.position - normal * ours(normal) + tangent * arm;
      final theirs = f * t.speed + t.drift;
      touched.add(t.id);
      final closing = -(state.velocity - theirs).dot(normal);
      _struck(Solid.car, 2 + closing);
      _knock(state, point, normal, closing * .55, Solid.car);
      // Resolve in their frame, then give them exactly what we lost.
      state.velocity -= theirs;
      final before = state.velocity;
      car.collideWith(
        point,
        normal,
        math.min(depth, .5),
        otherMass: _theirMass,
      );
      final lost = before - state.velocity;
      state.velocity += theirs;
      if (lost.length > .05 && system != null) {
        system.hit(
          t.id,
          V3(lost.x, 0, lost.z) * Car.mass,
          arm: point - t.position,
        );
      }
      state.speed = state.velocity.dot(forward);
    }
  }
}
