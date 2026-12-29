import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/core/road_line.dart';
import 'package:highway1/core/solids.dart';
import 'package:highway1/game/collisions.dart';
import 'package:highway1/game/oncoming.dart';
import 'package:highway1/sim/autopilot.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/traffic/traffic_system.dart';
import 'package:highway1/world/roadside/placement.dart';

import 'core_test.dart' show Flat, straight;

class _Edge implements OpenGround {
  @override
  double? height(double x, double z) => x >= 0 ? 0 : null;
  @override
  V3 normal(double x, double z) => const V3(0, 1, 0);
  @override
  SurfaceKind kind(double x, double z) => SurfaceKind.grass;
}

void main() {
  knocks();
  test('a tyre crossing an unloaded tile cannot launch the car', () {
    final ground = _Edge();
    final car = Car(DriveSurface([], ground))
      ..reset(const V3(3, 0, 0), -math.pi / 2, speed: 12);
    for (var i = 0; i < 5; i++) {
      if (!Collisions.groundLoaded(car.state, ground, .1)) break;
      car.step(.1, const DriveInput());
    }
    expect(car.state.position.y, lessThan(1));
    expect(car.state.position.x, greaterThan(2.2));
  });

  final road = straight(count: 2000);
  final surface = DriveSurface([road], Flat());
  const s = 3500.0;
  final spot = road.at(s).position;
  for (final kind in [RoadKind.open, RoadKind.bridge, RoadKind.tunnel]) {
    test('a 100 ms frame at 70 m/s cannot skip the ${kind.name} barrier', () {
      final line = straight(count: 2000);
      line.kind.fillRange(0, line.count, kind.index.toDouble());
      final contacts = Collisions(
        line,
        RoadFeatures(guardRails: [GuardRail(s - 20, s + 20, 1)]),
        [],
      );
      final car = Car(DriveSurface([line], Flat()))
        ..reset(spot + const V3(-1.75, 0, 0), -math.pi / 2, speed: 70);
      contacts.step(car, s, .1, const DriveInput());
      expect(car.state.position.x, greaterThan(spot.x - 5.3));
      expect(car.state.impact, greaterThan(5));
    });
  }

  test('sparks start on the face of the rail, not behind it', () {
    final contacts = Collisions(
      road,
      RoadFeatures(guardRails: [GuardRail(s - 60, s + 60, 1)]),
      [],
    );
    final car = Car(surface)
      ..reset(spot + const V3(-3, 0, 0), -math.pi / 2 + .15, speed: 35);
    final right = road.at(s).right;
    final face = Pavement.of(road.at(s)).right;
    var seen = 0;
    var at = s;
    for (var i = 0; i < 30; i++) {
      contacts.step(car, at, 1 / 60, const DriveInput());
      at = road.project(car.state.position.x, car.state.position.z, hint: at);
      for (final (place, out, what) in contacts.rubs) {
        seen++;
        expect(what, Solid.rail);
        expect(out.dot(right), lessThan(-.99));
        expect((place - spot).dot(right), closeTo(face, .02));
      }
    }
    expect(seen, greaterThan(0));
  });

  for (final north in [false, true]) {
    test(
      'square bumper contact slows a ${north ? "north" : "south"}bound car',
      () {
        final traffic = TrafficSystem(road)..teleport(s);
        final heading = north ? 0.0 : math.pi;
        final car = Car(surface)..reset(spot, heading, speed: 32);
        final other = traffic.cars.first;
        other
          ..position =
              spot + Autopilot.forwardOf(car.state) * (other.length / 2 + 1.9)
          ..heading = heading
          ..speed = 0;
        final contacts = Collisions(road, RoadFeatures(), [traffic]);
        contacts.resolve(car, s);
        expect(contacts.touched, contains(other.id));
        expect(car.state.speed, lessThan(20));
        expect(other.braking, isTrue);
      },
    );
  }

  test(
    'a fast wrong-way driver meets braking traffic without passing through',
    () {
      final traffic = TrafficSystem(road)
        ..density = 1
        ..teleport(s);
      final car = Car(surface)
        ..reset(spot + const V3(-1.75, 0, 0), 0, speed: 40);
      final contacts = Collisions(road, RoadFeatures(), [traffic]);
      final approaching =
          traffic.cars.where((t) => t.southbound && t.position.z < s).toList()
            ..sort((a, b) => b.position.z.compareTo(a.position.z));
      final lead = approaching.first;
      var braked = false;
      for (var i = 0; i < 200; i++) {
        final playerS = road.project(
          car.state.position.x,
          car.state.position.z,
        );
        traffic.update(.1, car.state, playerS);
        braked |= lead.braking;
        contacts.step(car, playerS, .1, const DriveInput());
        if (contacts.touched.contains(lead.id)) break;
      }
      expect(braked, isTrue);
      expect(contacts.touched, contains(lead.id));
      expect(car.state.position.z, greaterThan(lead.position.z));
      expect(car.state.speed, lessThan(20));
    },
  );

  test('traffic on a separate deck does not hit the player below', () {
    final traffic = TrafficSystem(road)..teleport(s);
    final car = Car(surface)..reset(spot, math.pi);
    traffic.cars.first
      ..heading = math.pi
      ..position = spot + const V3(0, 9, 4);
    final contacts = Collisions(road, RoadFeatures(), [traffic]);
    contacts.resolve(car, s);
    expect(contacts.touched, isEmpty);
  });

  test('divided traffic uses the full width of the southbound deck', () {
    final divided = straight(count: 2000, south: (_) => 3);
    divided.divided.fillRange(0, divided.count, 1);
    divided.left.fillRange(0, divided.count, -5.25);
    divided.right.fillRange(0, divided.count, 5.25);
    final traffic = TrafficSystem(TrafficRoad(divided))
      ..density = 1
      ..teleport(s);
    for (final car in traffic.cars) {
      expect((car.position.x - spot.x).abs(), lessThan(3.7));
    }
  });

  test('cars coming the other way start clear of the player after a jump', () {
    final north = OncomingTraffic(road, const []);
    final player = CarState()..position = spot;
    north.update(.1, player, s);
    expect(north.cars, isNotEmpty);
    for (final car in north.cars) {
      expect(car.southbound, isFalse);
      // This road runs towards +z, so the other side is at higher x.
      expect(car.position.x, greaterThan(spot.x));
      expect((car.position.z - spot.z).abs(), greaterThan(40));
    }
  });

  for (final (name, across, angle) in const [
    ('square', 0.0, 0.0),
    ('off centre', 1.1, 0.0),
    ('from the side', 0.0, .5),
  ]) {
    test('a $name hit shoves the other car and shares the speed', () {
      final traffic = TrafficSystem(road)..teleport(s);
      final other = traffic.cars.firstWhere((t) => t.southbound);
      final f = V3(math.sin(other.heading), 0, -math.cos(other.heading));
      final r = V3(-f.z, 0, f.x);
      other.speed = 0;
      final at = other.position;
      final way = V3(
        f.x * math.cos(angle) - f.z * math.sin(angle),
        0,
        f.z * math.cos(angle) + f.x * math.sin(angle),
      );
      final heading = other.heading + angle;
      final car = Car(surface)
        ..reset(at - way * 6 + r * across, heading, speed: 25);
      final contacts = Collisions(road, RoadFeatures(), [traffic]);
      final first = other.heading;
      for (var i = 0; i < 30; i++) {
        final c = car.state.position, p = road.project(c.x, c.z);
        contacts.step(car, p, 1 / 60, const DriveInput());
        traffic.update(1 / 60, car.state, p);
        if (contacts.touched.contains(other.id)) break;
      }
      expect(contacts.touched, contains(other.id));
      final theirs = f * other.speed + other.drift;
      // Neither a brick wall nor a ghost: about half each, square on.
      expect(car.state.velocity.length, inInclusiveRange(9, 22));
      expect(theirs.length, inInclusiveRange(4, 16));
      for (var i = 0; i < 90; i++) {
        final p = road.project(car.state.position.x, car.state.position.z);
        contacts.step(car, p, 1 / 60, const DriveInput(brake: 1));
        traffic.update(1 / 60, car.state, p);
      }
      expect((other.position - at).length, greaterThan(2));
      if (across != 0) {
        expect((other.heading - first).abs(), greaterThan(.05));
      }
      expect((other.position - car.state.position).length, greaterThan(1.8));
      final p = road.at(road.project(other.position.x, other.position.z));
      final off = (other.position - p.position).dot(p.right);
      expect(off, inInclusiveRange(p.leftLanes - 1, p.rightLanes + 1));
    });
  }

  group('nothing solid lets the car through', () {
    // A divided road with a median barrier on its left, south from s = 0.
    RoadLine line(RoadKind kind, {bool divided = false}) {
      final r = straight(count: 2000);
      r.kind.fillRange(0, r.count, kind.index.toDouble());
      if (divided) r.divided.fillRange(0, r.count, 1);
      return r;
    }

    // Side of the road, what it should be, and the setup.
    final cases = <(String, Solid, int, RoadLine, RoadFeatures)>[
      (
        'guard rail on the right',
        Solid.rail,
        1,
        line(RoadKind.open),
        RoadFeatures(guardRails: [GuardRail(3000, 5000, 1)]),
      ),
      (
        'guard rail on the left',
        Solid.rail,
        -1,
        line(RoadKind.open),
        RoadFeatures(guardRails: [GuardRail(3000, 5000, -1)]),
      ),
      (
        'centre divider',
        Solid.divider,
        -1,
        line(RoadKind.open, divided: true),
        RoadFeatures(),
      ),
      ('bridge wall', Solid.bridge, 1, line(RoadKind.bridge), RoadFeatures()),
      ('tunnel wall', Solid.tunnel, -1, line(RoadKind.tunnel), RoadFeatures()),
    ];
    for (final (name, kind, side, r, features) in cases) {
      for (final speed in [8.0, 25.0, 60.0]) {
        for (final angle in [4.0, 20.0, 60.0, 90.0]) {
          test('$name at ${(speed * 2.237).round()} mph, $angle degrees', () {
            final contacts = Collisions(r, features, []);
            final p = r.at(s);
            final car = Car(DriveSurface([r], Flat()))
              ..reset(
                p.position,
                p.heading + side * angle * math.pi / 180,
                speed: speed,
              );
            final edge = side < 0 ? -Pavement.of(p).left : Pavement.of(p).right;
            var hit = false, out = 0.0, high = 0.0;
            for (var i = 0; i < 300; i++) {
              contacts.step(
                car,
                r.project(car.state.position.x, car.state.position.z),
                1 / 60,
                const DriveInput(throttle: .5),
              );
              contacts.blows.forEach(car.damage.take);
              hit |= contacts.hit == kind;
              final at = car.state.position - p.position;
              out = math.max(out, at.dot(p.right) * side);
              high = math.max(high, at.y);
            }
            expect(hit, isTrue);
            if (angle == 90 && speed == 25 && kind != Solid.rail) {
              expect(car.damage.front, greaterThan(.9));
              expect(car.damage.rear, 0);
            }
            expect(out, lessThan(edge + 1), reason: 'went through');
            expect(high, lessThan(1.6), reason: 'thrown into the air');
          });
        }
      }
    }

    test('a rail also stops a car coming from outside', () {
      final r = line(RoadKind.open);
      final contacts = Collisions(
        r,
        RoadFeatures(guardRails: [GuardRail(3000, 5000, 1)]),
        [],
      );
      final p = r.at(s), edge = Pavement.of(p).right;
      final car = Car(DriveSurface([r], Flat()))
        ..reset(
          p.position + p.right * (edge + 5) + const V3(0, -8, 0),
          p.heading - math.pi / 2,
          speed: 15,
        );
      // Level ground, so it meets the rail and not the bank.
      car.state.position = V3(
        car.state.position.x,
        p.position.y + Car.comHeight,
        car.state.position.z,
      );
      for (var i = 0; i < 60; i++) {
        contacts.step(car, s, 1 / 120, const DriveInput());
        final off = (car.state.position - p.position).dot(p.right);
        expect(off, greaterThan(edge + .3));
      }
    });

    Car toward(V3 target, {double speed = 25}) {
      final p = r0.at(s), from = p.position;
      final d = target - from;
      return Car(DriveSurface([r0], Level(p.position.y)))
        ..reset(from, math.atan2(d.x, -d.z), speed: speed);
    }

    void meet(Collisions contacts, Car car, V3 target, Solid kind) {
      final start = car.state.position,
          way = V3(target.x - start.x, 0, target.z - start.z);
      var hit = false, far = 0.0;
      for (var i = 0; i < 240; i++) {
        contacts.step(
          car,
          r0.project(car.state.position.x, car.state.position.z),
          1 / 60,
          const DriveInput(),
        );
        hit |= contacts.hit == kind;
        far = math.max(far, (car.state.position - start).dot(way.unit));
      }
      expect(hit, isTrue, reason: 'never touched $kind');
      expect(far, lessThan(way.length), reason: 'drove through $kind');
    }

    test('utility pole', () {
      final town = line(RoadKind.town);
      final at = polesIn(town, RoadFeatures(), s + 10, s + 60).first;
      final target = poleFoot(town.at(at));
      final car = toward(target);
      meet(Collisions(town, RoadFeatures(), []), car, target, Solid.pole);
    });

    test('sign post', () {
      final open = line(RoadKind.open);
      final sign = signsIn(open, RoadFeatures(), 0, 400).first;
      final p = open.at(sign.road.s - 20);
      final target = sign.base;
      final d = target - p.position;
      final car = Car(DriveSurface([open], Level(p.position.y)))
        ..reset(p.position, math.atan2(d.x, -d.z), speed: 20);
      final contacts = Collisions(open, RoadFeatures(), []);
      var hit = false;
      for (var i = 0; i < 120; i++) {
        contacts.step(
          car,
          open.project(car.state.position.x, car.state.position.z),
          1 / 60,
          const DriveInput(),
        );
        hit |= contacts.hit == Solid.sign;
      }
      expect(hit, isTrue);
    });

    test('tree', () {
      final p = r0.at(s), target = p.position + p.right * 14 + p.forward * 20;
      meet(
        Collisions(
          r0,
          RoadFeatures(),
          [],
          trunks: (x, z, reach) => [
            Post(
              target.x,
              target.z,
              .4,
              target.y - 1,
              target.y + 12,
              Solid.tree,
            ),
          ],
        ),
        toward(target),
        target,
        Solid.tree,
      );
    });

    test('building, whichever way round its corners run', () {
      final p = r0.at(s), c = p.position + p.right * 20;
      final ring = [
        for (final (x, z) in const [(-6, -9), (6, -9), (6, 9), (-6, 9)])
          V3(c.x + x, 0, c.z + z),
      ];
      for (final way in [ring, ring.reversed.toList()]) {
        final contacts = Collisions(r0, RoadFeatures(), []);
        contacts.buildings.add('tile', Block(way, 0, 30));
        meet(contacts, toward(c), c, Solid.building);
        contacts.buildings.drop('tile');
        expect(contacts.buildings.near(c.x, c.z, 30), isEmpty);
      }
    });

    test('a plastic marker bends and does not stop the car', () {
      final contacts = Collisions(r0, RoadFeatures(), []);
      final p = r0.at(24.384 * 143 + 7);
      final at = p.position + p.right * (Pavement.of(p).right + .448);
      final car = Car(DriveSurface([r0], Level(p.position.y)))
        ..reset(at - p.forward * 12, p.heading, speed: 25);
      final seen = <Solid?>{};
      for (var i = 0; i < 60; i++) {
        contacts.step(
          car,
          r0.project(car.state.position.x, car.state.position.z),
          1 / 60,
          const DriveInput(),
        );
        seen.add(contacts.hit);
      }
      expect(seen, contains(Solid.marker));
      expect(car.state.speed, greaterThan(20));
    });
  });
}

final r0 = straight(count: 2000);

/// Ground level with the road.
class Level implements OpenGround {
  Level(this.y);
  final double y;
  @override
  double? height(double x, double z) => y;
  @override
  V3 normal(double x, double z) => const V3(0, 1, 0);
  @override
  SurfaceKind kind(double x, double z) => SurfaceKind.dirt;
}

/// Where a knock lands on the car, whichever way it faces.
void knocks() {
  for (final heading in [0.0, 1.1, math.pi, 4.0]) {
    test('a tree ahead is a blow to the nose, heading $heading', () {
      final spot = r0.at(3500).position + const V3(0, 0, 0);
      final car = Car(DriveSurface([], Level(spot.y)))
        ..reset(spot, heading, speed: 15);
      final f = Autopilot.forwardOf(car.state), tree = spot + f * 6;
      final contacts = Collisions(
        r0,
        RoadFeatures(),
        [],
        trunks: (x, z, reach) => [
          Post(tree.x, tree.z, .3, tree.y - 1, tree.y + 12, Solid.tree),
        ],
      );
      for (var i = 0; i < 60 && contacts.blows.isEmpty; i++) {
        contacts.step(car, 3500, 1 / 60, const DriveInput());
      }
      final blow = contacts.blows.first;
      expect(blow.at.z, lessThan(-2));
      expect(blow.push.z, greaterThan(.9));
      expect(blow.speed, greaterThan(8));
      expect(blow.into, Solid.tree);
    });
  }
}
