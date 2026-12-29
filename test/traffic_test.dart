import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/sim/traffic/traffic_system.dart';

// Each kilometre contains an S bend made of three tangent circular arcs.
// The centre line returns to the original heading and x after each bend.
class _Route implements RoadModel {
  static const radius = 80.0;
  static final _dx = radius * (math.cos(50 / radius) - 1);
  static final _dz = radius * math.sin(50 / radius);
  static final _period = 800 + 4 * _dz;

  @override
  double get length => 30000;

  @override
  RoadPoint at(double s) {
    if (s < 0 || s > length) throw RangeError.value(s);
    final d = s % 1000;
    var z = (s ~/ 1000) * _period;
    var x = 0.0, angle = 0.0, k = 0.0;
    if (d < 400) {
      z += d;
    } else if (d < 450) {
      k = 1 / radius;
      angle = (d - 400) * k;
      x = radius * (math.cos(angle) - 1);
      z += 400 + radius * math.sin(angle);
    } else if (d < 550) {
      k = -1 / radius;
      angle = (d - 500) * k;
      x = 2 * _dx - radius * (math.cos(angle) - 1);
      z += 400 + 2 * _dz - radius * math.sin(angle);
    } else if (d < 600) {
      k = 1 / radius;
      angle = (d - 600) * k;
      x = radius * (math.cos(angle) - 1);
      z += 400 + 4 * _dz + radius * math.sin(angle);
    } else {
      z += d - 200 + 4 * _dz;
    }
    final town = (s >= 4000 && s < 8500) || (s >= 14400 && s < 18600);
    final lanes = (s >= 8000 && s < 17600) ? 2 : 1;
    final split = s >= 12600 && s < 15500;
    return RoadPoint(
      s: s,
      position: V3(x, 6 * math.sin(s * 0.01), z),
      heading: math.pi + angle,
      grade: 0.06 * math.cos(s * 0.01),
      curvature: k,
      bank: k * 2,
      lanesSouth: lanes,
      lanesNorth: split ? 0 : lanes,
      laneWidth: 3.6,
      shoulder: 2.4,
      speedLimit: town ? 16 : 25,
      kind: town ? RoadKind.town : RoadKind.open,
      divided: split,
    );
  }

  @override
  double project(double x, double z, {double? hint}) {
    var s = hint ?? z * 1000 / _period;
    for (var i = 0; i < 6; i++) {
      final p = at(s.clamp(0.0, length));
      final delta = V3(x - p.position.x, 0, z - p.position.z);
      final step =
          delta.dot(p.forward) / (1 - p.curvature * delta.dot(p.right));
      s = p.s + step;
      if (step.abs() < 1e-7) break;
    }
    return s.clamp(0.0, length);
  }
}

final _route = _Route();

void _move(CarState player, double s, double speed, {double side = 1}) {
  final p = _route.at(s);
  player.position = p.position + p.right * (side * p.laneWidth / 2);
  player.velocity = p.forward * speed;
  player.speed = speed;
}

double _offset(TrafficCar car, RoadPoint p) =>
    (car.position - p.position).dot(p.right);

// Separating axis test for two oriented car footprints of width 2 m.
bool _overlap(TrafficCar a, TrafficCar b) {
  final dx = a.position.x - b.position.x;
  final dz = a.position.z - b.position.z;
  if (dx * dx + dz * dz > 36) return false;
  final sin = math.sin(a.heading - b.heading).abs();
  final cos = math.cos(a.heading - b.heading).abs();
  bool separated(TrafficCar c, TrafficCar other) {
    final x = math.sin(c.heading);
    final z = -math.cos(c.heading);
    return (dx * x + dz * z).abs() >=
            (c.length + other.length * cos) / 2 + sin ||
        (dz * x - dx * z).abs() >= 1 + cos + other.length * sin / 2;
  }

  return !separated(a, b) && !separated(b, a);
}

bool _same(TrafficCar a, TrafficCar b) =>
    a.id == b.id &&
    a.model == b.model &&
    a.color == b.color &&
    a.length == b.length &&
    a.southbound == b.southbound &&
    a.position.x == b.position.x &&
    a.position.y == b.position.y &&
    a.position.z == b.position.z &&
    a.speed == b.speed &&
    a.heading == b.heading &&
    a.pitch == b.pitch &&
    a.steer == b.steer &&
    a.braking == b.braking;

void main() {
  test(
    '20 minutes of traffic across hills, bends, towns and lane transitions',
    () {
      const hz = 20;
      const dt = 1 / hz;
      final player = CarState();
      var playerS = 2000.0;
      TrafficSystem drive() => TrafficSystem(_route, seed: 123)
        ..density = 1
        ..teleport(playerS);
      final traffic = drive(), replay = drive();
      final pool = <TrafficCar>{};
      final last = <int, V3>{};
      final offsets = <int, double>{};
      final changes = <int, ({int tick, int from})>{};
      var appearances = 0, completed = 0, divided = 0, queued = 0;
      var maxG = 0.0;
      for (var tick = 0; tick < 20 * 60 * hz; tick++) {
        final time = tick / hz;
        final speed = time >= 200 && time < 290 ? 0.0 : 18.0;
        playerS += speed * dt;
        _move(player, playerS, speed);
        traffic.update(dt, player, playerS);
        replay.update(dt, player, playerS);
        final cars = traffic.cars;
        if (cars.length > 48 || cars.length != replay.cars.length) {
          fail('Invalid or non-deterministic population at $time');
        }
        final current = <int, V3>{};
        for (var i = 0; i < cars.length; i++) {
          final car = cars[i];
          final id = car.id;
          if (!_same(car, replay.cars[i])) {
            fail('Replay diverged at $time, car $id');
          }
          pool.add(car);
          if (current.containsKey(id)) fail('Duplicate car $id');
          current[id] = car.position;

          // An id can be recycled in one frame. Treat jumps as both a removal
          // and a new arrival and check the visibility of both endpoints.
          final before = last.remove(id);
          if (before == null || (before - car.position).length > 3) {
            if (tick > 0) {
              if ((car.position - player.position).length < 700 ||
                  (before != null && (before - player.position).length < 700)) {
                fail('Visible spawn or replacement at $time, car $id');
              }
              appearances++;
            }
            changes.remove(id);
            offsets.remove(id);
          }

          final s = _route.project(car.position.x, car.position.z);
          final p = _route.at(s);
          final offset = _offset(car, p) * (car.southbound ? 1 : -1);
          final lanes = car.southbound ? p.lanesSouth : p.lanesNorth;
          if ((s - playerS).abs() > 1600.01 ||
              !s.isFinite ||
              !car.speed.isFinite) {
            fail('Invalid location or speed at $time, car $id on $s');
          }
          if (p.divided) divided++;
          if (lanes == 0 ||
              offset < p.laneWidth / 2 - 0.5 ||
              offset > (lanes - 0.5) * p.laneWidth + 0.5) {
            fail('Wrong carriageway at $time, car $id on $s, offset $offset');
          }
          final old = offsets[id];
          if (old != null && (offset - old).abs() > 0.12) {
            fail('Lateral jump at $time, car $id from $old to $offset');
          }
          offsets[id] = offset;
          final lane = (offset / p.laneWidth).floor();
          final error = (offset - (lane + 0.5) * p.laneWidth).abs();
          if (error > 0.5) {
            if (old == null) fail('Car $id appeared between lanes');
            final start = changes.putIfAbsent(
              id,
              () => (tick: tick, from: lane),
            );
            if (lanes < 2 || tick - start.tick > 4 * hz) {
              fail('Left lane outside a lane change at $time, car $id');
            }
          } else {
            final change = changes.remove(id);
            if (change != null) {
              if (lane == change.from) fail('Car $id wandered out of its lane');
              completed++;
            }
          }
          final g = car.speed * car.speed * p.curvature.abs() / 9.81;
          if (g >= 0.35) fail('Excessive lateral acceleration $g at $s');
          maxG = math.max(g, maxG);
          final pitch = math.atan(p.grade) * (car.southbound ? 1 : -1);
          final height = p.divided || p.northbound
              ? p.position.y - _offset(car, p) * math.tan(p.bank)
              : DriveSurface.heightAcross(p, _offset(car, p));
          if ((car.pitch - pitch).abs() > 1e-6 ||
              (car.position.y - height).abs() > 1e-6) {
            fail('Car $id off the road surface at $s');
          }
          if (time >= 210 &&
              time < 290 &&
              car.southbound &&
              s < playerS &&
              playerS - s < 12 &&
              car.speed < 0.05 &&
              car.braking) {
            queued++;
          }
          for (var j = 0; j < i; j++) {
            if (_overlap(car, cars[j])) {
              fail('Overlap at $time, $s: cars $id and ${cars[j].id}');
            }
          }
        }
        for (final gone in last.values) {
          if ((gone - player.position).length < 700) {
            fail('Visible removal at $time');
          }
        }
        last
          ..clear()
          ..addAll(current);
      }
      expect(pool, hasLength(48));
      expect(appearances, greaterThan(100));
      expect(divided, greaterThan(0));
      expect(completed, greaterThan(10));
      expect(queued, greaterThan(30 * hz));
      expect(maxG, greaterThan(0.2));
      debugPrint(
        '20 min: $appearances arrivals, $completed changes, '
        '${maxG.toStringAsFixed(3)} peak lateral g',
      );
    },
  );

  for (final south in [true, false]) {
    test(
      'a stopped player holds the ${south ? 'south' : 'north'}bound queue',
      () {
        const s = 6000.0;
        final direction = south ? 1.0 : -1.0;
        final player = CarState();
        _move(player, s, 0, side: direction);
        final traffic = TrafficSystem(_route, seed: 14)
          ..density = 1
          ..teleport(s);
        double gap(TrafficCar c) =>
            (s - _route.project(c.position.x, c.position.z)) * direction;
        final followers =
            traffic.cars
                .where((c) => c.southbound == south && gap(c) > 0)
                .toList()
              ..sort((a, b) => gap(a).compareTo(gap(b)));
        expect(followers.length, greaterThan(2));
        final first = followers.first;
        var braked = false;
        for (var i = 0; i < 1200; i++) {
          traffic.update(0.1, player, s);
          if (first.braking && first.speed > 1) braked = true;
          for (final c in followers) {
            if (gap(c) <= (c.length + 5) / 2) {
              fail('Car ${c.id} hit the player');
            }
          }
        }
        expect(braked, isTrue);
        expect(gap(first), lessThan(10));
        for (final c in followers.take(3)) {
          expect(c.speed, lessThan(0.01));
          expect(c.braking, isTrue);
        }
      },
    );
  }

  test('a hit car pulls over, brakes and remains stopped', () {
    final player = CarState();
    _move(player, 6000, 0);
    final traffic = TrafficSystem(_route)
      ..density = 1
      ..teleport(6000);
    final car = traffic.cars.firstWhere((c) => c.southbound);
    double offset() =>
        _offset(car, _route.at(_route.project(car.position.x, car.position.z)));
    final start = offset();
    traffic.hit(car.id, const V3(1800, 0, -4000));
    traffic.update(1, player, 6000);
    expect(car.braking, isTrue);
    expect(offset(), inExclusiveRange(start, 3.6));
    traffic.update(8, player, 6000);
    expect(offset(), closeTo(4.8, 0.1));
    expect(car.speed, 0);
    final stoppedAt = car.position;
    traffic.update(5, player, 6000);
    expect((car.position - stoppedAt).length, lessThan(1e-6));
  });

  test('an inner-lane hit before a lane drop still reaches the shoulder', () {
    final player = CarState();
    _move(player, 17000, 0);
    final traffic = TrafficSystem(_route, seed: 14)
      ..density = 1
      ..teleport(17000);
    RoadPoint point(TrafficCar c) =>
        _route.at(_route.project(c.position.x, c.position.z));
    final car = traffic.cars.firstWhere((c) {
      final p = point(c);
      return c.southbound && p.s > 17450 && p.s < 17580 && _offset(c, p) < 3.6;
    });
    traffic.hit(car.id, const V3(-900, 0, -4000));
    for (var i = 0; i < 200; i++) {
      traffic.update(0.1, player, 17000);
      for (final other in traffic.cars) {
        if (other != car && _overlap(car, other)) {
          fail('Hit car drifted into car ${other.id}');
        }
      }
    }
    final p = point(car);
    expect(car.speed, 0);
    expect(
      _offset(car, p),
      closeTo(p.lanesSouth * p.laneWidth + p.shoulder / 2, 0.01),
    );
  });

  test('density, instant teleport, endpoints and divided carriageways', () {
    final traffic = TrafficSystem(_route)
      ..density = 3
      ..teleport(6000);
    expect(traffic.density, 1);
    expect(traffic.cars, hasLength(48));
    traffic.teleport(2000);
    expect(traffic.cars, hasLength(24));
    traffic.teleport(14000);
    for (final car in traffic.cars) {
      final s = _route.project(car.position.x, car.position.z);
      expect((s - 14000).abs(), inInclusiveRange(45, 1600));
      if (_route.at(s).divided) expect(car.southbound, isTrue);
    }
    for (final s in [0.0, _route.length]) {
      traffic.teleport(s);
      expect(traffic.cars, isNotEmpty);
    }
    traffic
      ..density = -1
      ..teleport(6000);
    expect(traffic.cars, isEmpty);
  });

  test('update averages under 0.3 ms with the full pool at 60 Hz', () {
    var s = 5250.0;
    final player = CarState();
    final traffic = TrafficSystem(_route, seed: 102)
      ..density = 1
      ..teleport(s);
    const frames = 7200;
    const warmup = 300;
    final timer = Stopwatch();
    for (var i = -warmup; i < frames; i++) {
      s += 15 / 60;
      _move(player, s, 15);
      if (traffic.cars.length != 48) fail('Pool not full on frame $i');
      if (i >= 0) timer.start();
      traffic.update(1 / 60, player, s);
      timer.stop();
    }
    final ms = timer.elapsedMicroseconds / (frames * 1000);
    debugPrint('48 cars, $frames updates: ${ms.toStringAsFixed(4)} ms/update');
    expect(ms, lessThan(0.3));
  });
}
