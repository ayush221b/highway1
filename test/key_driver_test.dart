@Tags(['route'])
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/core/road_line.dart';
import 'package:highway1/sim/autopilot.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/car/damage.dart';
import 'package:highway1/sim/car/driver_assist.dart';

import 'ground_fit_test.dart' show RealGround, loadRoads;

/// Someone with only arrow keys: looks about a second ahead, reacts a fifth of
/// a second late, and can only press a key or let go of it.
class KeyDriver {
  KeyDriver(this.road, {this.pace = 1});
  final RoadLine road;
  final double pace;
  static const late = .2, glance = .1;
  void clear() {
    _seen.clear();
    _steer = 0;
    _gas = _brake = false;
  }

  final _seen = <(double, double, bool, bool)>[];
  double _since = 1, _steer = 0;
  bool _gas = false, _brake = false;

  DriveInput update(double dt, double time, CarState car, double s) {
    _since += dt;
    if (_since >= glance) {
      _since = 0;
      final v = math.max(3.0, car.speed), look = .9;
      final aim = road.at(math.min(s + v * look, road.length - 1));
      // People see that they are already turning, not only where they point.
      final turn = car.angularVelocity.y * -1, f = car.velocity;
      final sideways = V3(-f.z, 0, f.x) * turn;
      final next = car.position + f * look + sideways * (look * look / 2);
      final off =
          (next - aim.position).dot(aim.right) - Autopilot.laneCentre(aim);
      var limit = 40.0;
      for (var d = 0.0; d < 30 + v * 4; d += 8) {
        final p = road.at(math.min(s + d, road.length - 1));
        final bend = math.sqrt(3.2 * pace / math.max(p.curvature.abs(), 1e-5));
        final want = math.min(bend, p.speedLimit * pace);
        limit = math.min(limit, math.sqrt(want * want + 2 * 3 * d));
      }
      _seen.add((time, off, v < limit - .5, v > limit + 2));
    }
    while (_seen.isNotEmpty && _seen.first.$1 <= time - late) {
      final (_, off, gas, brake) = _seen.removeAt(0);
      _steer = off > .5
          ? -1
          : off < -.5
          ? 1
          : 0;
      _gas = gas;
      _brake = brake;
    }
    return DriveInput(
      steer: _steer,
      throttle: _gas && !_brake ? 1 : 0,
      brake: _brake ? 1 : 0,
    );
  }
}

typedef Assist = DriveInput Function(
  double dt,
  DriveInput raw,
  CarState car,
  RoadPoint at,
);

class Run {
  int left = 0, presses = 0;
  double time = 0, outside = 0, worst = 0, jerk = 0, km = 0;
  final lost = <String>[];
  double get wide => 100 * outside / time;
  @override
  String toString() =>
      'left the road $left times ${lost.take(5)}, over the lane line ${wide.toStringAsFixed(1)}%, worst ${worst.toStringAsFixed(1)} m, ${(presses / km).round()} presses/km, jerk ${(jerk / time).toStringAsFixed(1)}, ${(km * 1000 / time * 2.237).round()} mph average';
}

Run drive(
  RoadLine road,
  List<RoadLine> roads,
  RealGround ground,
  double from,
  double length,
  double pace,
  Assist assist, {
  CarDamage? damage,
}) {
  final surface = DriveSurface(roads, ground), car = Car(surface), run = Run();
  if (damage != null) car.damage = damage;
  final keys = KeyDriver(road, pace: pace);
  var s = from, was = 0.0, last = 0.0;
  void place() {
    final p = road.at(s);
    surface.lost();
    car.reset(
      p.position + p.right * Autopilot.laneCentre(p),
      p.heading,
      speed: 12,
    );
    keys.clear();
  }

  place();
  const dt = 1 / 100;
  while (s < from + length && run.time < length / 6) {
    final raw = keys.update(dt, run.time, car.state, s);
    if (raw.steer != last && raw.steer != 0) run.presses++;
    last = raw.steer;
    car.step(dt, assist(dt, raw, car.state, road.at(s)));
    s = road.project(car.state.position.x, car.state.position.z, hint: s);
    run.time += dt;
    final p = road.at(s), pave = Pavement.of(p);
    final x = (car.state.position - p.position).dot(p.right);
    final miss = (x - Autopilot.laneCentre(p)).abs();
    run.worst = math.max(run.worst, miss);
    if (miss > p.laneWidth / 2 - .5) run.outside += dt;
    final pull = car.state.acceleration.dot(p.right);
    run.jerk += (pull - was).abs();
    was = pull;
    if (x < pave.left - 1 || x > pave.right + 1) {
      // Gone. Count it and carry on from here.
      run
        ..left += 1
        ..lost.add(
          '${(s / 1000).toStringAsFixed(2)} km at ${(car.state.speed * 2.237).round()} mph',
        );
      s += 5;
      place();
    }
  }
  run.km = (s - from) / 1000;
  return run;
}

void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  final skip = File('$dir/road.json').existsSync() ? false : 'needs route_data';
  for (final (place, offset) in [
    ('Rocky Creek Bridge', -956.0),
    ('McWay Falls', -8216.0),
    ('Gorda', 4580.0),
    ('Sharp Park', -1200.0),
  ]) {
    test(
      'keys only, $place',
      () {
        final (south, norths) = loadRoads(dir);
        final features = RoadFeatures.parse(
          File('$dir/features.json').readAsStringSync(),
          road: south,
        );
        final at = features.placeNamed(place).s + offset;
        final roads = [south, ...norths], ground = RealGround(dir, roads);
        final failures = <String>[];
        for (final pace in [1.0, 1.3]) {
          for (final help in [true, false]) {
            // Starting a few metres further on changes when every key is
            // pressed, and moves one run between 0 and 3% over the line. Judge
            // the average, not one lucky start.
            const starts = 8;
            var wide = 0.0;
            for (var i = 0; i < (help ? starts : 1); i++) {
              final a = DriverAssist();
              final r = drive(
                south,
                roads,
                ground,
                at + i * 5,
                4000,
                pace,
                (dt, raw, car, p) =>
                    a.update(dt, raw, car, road: p, help: help),
              );
              if (i == 0) {
                // ignore: avoid_print
                print(
                  '$place pace $pace ${help ? 'new' : 'new, help off'}: $r',
                );
              }
              if (r.left > 0) failures.add('pace $pace help $help start $i');
              wide += r.wide / starts;
            }
            if (help) {
              // ignore: avoid_print
              print(
                '$place pace $pace: over the lane line ${wide.toStringAsFixed(1)}% on average',
              );
              if (wide > 2) failures.add('pace $pace over the lane line');
            }
          }
        }
        for (final damage in [
          CarDamage()..front = .5,
          CarDamage()..rear = .5,
          CarDamage()..left = .5,
          CarDamage()..right = .5,
        ]) {
          final a = DriverAssist();
          final r = drive(
            south,
            roads,
            ground,
            at,
            4000,
            1,
            (dt, raw, car, p) => a.update(dt, raw, car, road: p, help: true),
            damage: damage,
          );
          if (r.left > 0 || r.km < 4) {
            failures.add(
              'front ${damage.front} rear ${damage.rear} left ${damage.left} right ${damage.right}: $r',
            );
          }
        }
        expect(failures, isEmpty);
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
