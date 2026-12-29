@Tags(['route'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/beaches.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/core/road_line.dart';
import 'package:highway1/core/solids.dart';
import 'package:highway1/game/collisions.dart';
import 'package:highway1/sim/autopilot.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/car/driver_assist.dart';

import 'ground_fit_test.dart' show loadRoads;
import 'support/beach_ground.dart';

/// Someone with arrow keys leaves the highway, drives along the sand and comes
/// back up, at every beach; and then drives into the sea.
void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  final skip = File('$dir/beaches.json').existsSync()
      ? false
      : 'needs route_data with beaches.json';
  late RoadLine south;
  late List<RoadLine> norths, roads;
  late RoadFeatures features;
  late Beaches beaches;
  setUpAll(() {
    if (skip != false) return;
    (south, norths) = loadRoads(dir);
    roads = [south, ...norths];
    features = RoadFeatures.fromJson(
      jsonDecode(File('$dir/features.json').readAsStringSync())
          as Map<String, dynamic>,
      road: south,
    )..neighbours = norths;
    beaches = loadBeaches(dir);
  });

  _Trip trip(BeachGround ground) =>
      _Trip(south, norths, roads, features, ground);

  test('there are beaches all along the coast', () {
    expect(beaches.all.length, greaterThanOrEqualTo(9));
    expect(beaches.all.every((b) => b.length > 250), isTrue);
    for (final b in beaches.all) {
      final p = south.at(b.s);
      expect(p.kind, isNot(RoadKind.bridge), reason: b.name);
      expect(
        features.railsFor(south).within(b.s - 12, b.s + 12),
        isEmpty,
        reason: '${b.name}: a rail stands across the track',
      );
    }
  }, skip: skip);

  test(
    'keys are enough to drive down, along the sand and back up',
    () {
      final report = <String>[], wrong = <String>[];
      for (final b in beaches.all) {
        final t = trip(BeachGround(dir, roads));
        final p = south.at(b.s - 90);
        t.car.reset(
          p.position + p.right * Autopilot.laneCentre(p),
          p.heading,
          speed: 14,
        );
        final lead = [
          for (var s = b.s - 80; s < b.s - 14; s += 6)
            () {
              final q = south.at(s);
              return q.position + q.right * Autopilot.laneCentre(q);
            }(),
        ];
        final down = t.follow([...lead, ...b.track], 8.5, 60);
        // Join the sand where the track ends and go to the far end of it.
        final end = b.track.last;
        final near = b.line.indexed
            .reduce((a, c) => (a.$2 - end).length < (c.$2 - end).length ? a : c)
            .$1;
        final one = b.line.sublist(near);
        final two = b.line.sublist(0, near + 1).reversed.toList();
        // The way that needs less of a turn, if there is enough of it.
        final into = end - b.track[b.track.length - 3];
        double turnTo(List<V3> l) => l.length < 26
            ? l.length / 26 - 9
            : (l[3] - l.first).unit.dot(into.unit);
        final sand = turnTo(one) > turnTo(two) ? one : two;
        final along = t.follow(sand, 17, 200, stop: true);
        // There is room to turn round, and someone who has done so comes back.
        final tip = sand.last, way = (tip - sand[sand.length - 3]).unit;
        final wide = _room(t.ground, tip);
        if (wide < 18) wrong.add('${b.name}: only $wide m to turn round in');
        t.put(tip, math.atan2(-way.x, way.z));
        final back = t.follow(sand.reversed.skip(1).toList(), 17, 200);
        final up = t.follow(
          [
            ...b.track.reversed,
            for (final off in const [1.5, 1.0])
              south.at(b.s + 6 / off).position +
                  south.at(b.s + 6 / off).right *
                      Autopilot.laneCentre(south.at(b.s)) *
                      off,
          ],
          9,
          90,
        );
        final on = t.contacts.roadUnder(t.car.state) != null;
        report.add(
          '${b.name.padRight(26)} down ${down.time} s, ${(along.far).round()} m of sand '
          'at ${along.pace.toStringAsFixed(0)} m/s, back ${back.time} s, up ${up.time} s, '
          'room ${wide.round()} m, deepest ${t.deepest.toStringAsFixed(2)} m, backed up ${t.stuck} times, hit ${t.hits.map((h) => h.name).toSet().join(' ')}',
        );
        for (final (what, leg) in [
          ('down', down),
          ('along', along),
          ('back', back),
          ('up', up),
        ]) {
          if (!leg.done)
            wrong.add(
              '${b.name}: did not get $what, ${leg.left.round()} m short at ${t.car.state.position}',
            );
        }
        if (!on) wrong.add('${b.name}: not on the highway at the end');
        if (t.car.drowned) wrong.add('${b.name}: drowned on the way');
      }
      // ignore: avoid_print
      print(report.join('\n'));
      expect(wrong, isEmpty, reason: wrong.join('\n'));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'every beach lets the car down into deep water',
    () {
      final report = <String>[];
      for (final b in beaches.all) {
        final ground = BeachGround(dir, roads), t = trip(ground);
        final i = b.line.length ~/ 2, at = b.line[i];
        final d = (b.line[i + 1] - at).unit;
        // The sea is on the side where the ground falls away.
        var out = V3(-d.z, 0, d.x);
        double depth(V3 o) =>
            ground.height(at.x + o.x * 60, at.z + o.z * 60) ?? 0;
        if (depth(out) > depth(out * -1)) out = out * -1;
        t.car.reset(
          V3(at.x, ground.height(at.x, at.z)!, at.z),
          math.atan2(out.x, -out.z),
          speed: 6,
        );
        double? wet, stopped, under;
        for (var i = 0; i < 100 * 45 && under == null; i++) {
          t.step(const DriveInput(throttle: 1));
          final s = t.car.state, now = i / 100;
          if (s.wade > .1) wet ??= now;
          if (t.car.drowned) stopped ??= now;
          final p = s.position;
          if (stopped != null && p.y + .5 < (ground.waterAt(p.x, p.z) ?? 9))
            under = now;
        }
        report.add(
          '${b.name.padRight(26)} wet at $wet s, engine stops $stopped s, roof under $under s, '
          'depth ${t.car.state.wade.toStringAsFixed(1)} m',
        );
        expect(stopped, isNotNull, reason: report.join('\n'));
        expect(stopped! - wet!, greaterThan(2.5), reason: report.last);
        expect(under, isNotNull, reason: report.join('\n'));
      }
      // ignore: avoid_print
      print(report.join('\n'));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

/// Metres of ground beside the water that a car can turn on.
double _room(BeachGround ground, V3 at) {
  var best = 0.0;
  for (var a = 0.0; a < math.pi; a += math.pi / 12) {
    var wide = 0.0;
    for (final way in const [1, -1]) {
      for (var d = 1.0; d < 40; d += 1) {
        final x = at.x + math.cos(a) * d * way,
            z = at.z + math.sin(a) * d * way;
        final h = ground.height(x, z) ?? -9;
        if (h < .15 || ground.normal(x, z).y < .955) break;
        wide += 1;
      }
    }
    best = best == 0 ? wide : math.min(best, wide);
  }
  return best;
}

class _Trip {
  _Trip(
    RoadLine south,
    List<RoadLine> norths,
    List<RoadLine> roads,
    RoadFeatures features,
    this.ground,
  ) : road = south,
      car = Car(DriveSurface(roads, ground))..water = ground,
      contacts = Collisions(
        south,
        features,
        [],
        others: [
          for (final n in norths) (n, RoadFeatures()..neighbours = roads),
        ],
      );

  final RoadLine road;
  final BeachGround ground;
  final Car car;
  final Collisions contacts;
  final assist = DriverAssist();
  final hits = <Solid>[];
  double deepest = 0, _s = -1;
  int stuck = 0;

  static const dt = 1 / 100;

  void put(V3 at, double heading) {
    car.reset(V3(at.x, ground.height(at.x, at.z)!, at.z), heading);
    assist.reset();
  }

  void step(DriveInput keys) {
    ground.time += dt;
    final p = car.state.position;
    _s = road.project(p.x, p.z, hint: _s < 0 ? null : _s);
    final input = assist.update(
      dt,
      keys,
      car.state,
      road: contacts.roadUnder(car.state),
      grip: car.steerable,
    );
    contacts.step(car, _s, dt, input);
    if (contacts.hit case final h? when h != Solid.marker) hits.add(h);
    deepest = math.max(deepest, car.state.wade);
  }

  /// Steers with whole key presses, decided ten times a second.
  ({bool done, int time, double far, double pace, double left}) follow(
    List<V3> path,
    double pace,
    double limit, {
    bool stop = false,
  }) {
    var next = 0, far = 0.0, i = 0;
    var steer = 0.0, gas = 0.0, brake = 0.0, still = 0.0, since = 0;
    var backing = false;
    double gap(V3 p) {
      final d = p - car.state.position;
      return math.sqrt(d.x * d.x + d.z * d.z);
    }

    for (; i < limit * 100; i++) {
      final s = car.state;
      while (next < path.length && gap(path[next]) < 5 + s.speed.abs() * .55) {
        next++;
      }
      if (next >= path.length) break;
      if (i % 10 == 0) {
        final to = path[next] - s.position, nose = Autopilot.forwardOf(s);
        var off = math.atan2(to.x, -to.z) - math.atan2(nose.x, -nose.z);
        off -= (off / (2 * math.pi)).round() * 2 * math.pi;
        steer = off.abs() < .045 ? 0 : off.sign;
        final slow = off.abs() > .6 || stop && path.length - next < 6;
        // Anyone can see a corner coming.
        final on = path[math.min(next + 2, path.length - 1)] - s.position;
        var bend = math.atan2(on.x, -on.z) - math.atan2(nose.x, -nose.z);
        bend -= (bend / (2 * math.pi)).round() * 2 * math.pi;
        final want = slow
            ? math.min(pace, 5.5)
            : bend.abs() > .45
            ? math.min(pace, 9.0)
            : pace;
        gas = s.speed < want ? 1 : 0;
        brake = s.speed > want + 2.5 ? 1 : 0;
        // Stuck: back up with the wheel the other way, as people do.
        still = s.speed.abs() < .4 && !backing ? still + .1 : 0;
        if (still > 1.2) {
          backing = true;
          since = i;
          stuck++;
        }
        if (backing && i - since > 260) backing = false;
        car.reverse = backing;
        if (backing) {
          steer = -steer;
          gas = s.speed > -4 ? .6 : 0;
          brake = 0;
        }
      }
      final before = s.position;
      step(DriveInput(steer: steer, throttle: gas, brake: brake));
      far += (car.state.position - before).length;
    }
    car.reverse = false;
    return (
      done: next >= path.length,
      time: i ~/ 100,
      far: far,
      pace: far / math.max(1, i / 100),
      left: next < path.length ? gap(path[next]) : 0,
    );
  }
}
