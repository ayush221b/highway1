import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/solids.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/car/damage.dart';

class _Flat implements DrivableSurface {
  @override
  SurfaceHit sample(double x, double z, double nearY) =>
      const SurfaceHit(0, V3(0, 1, 0), SurfaceKind.asphalt);
}

Blow _front(double speed, [Solid into = Solid.building]) =>
    Blow(const V3(-.95, 0, -2.25), const V3(0, 0, 1), speed, into);

void main() {
  test('bumper threshold, rail, wall and yielding obstacles', () {
    final d = CarDamage();
    for (var i = 0; i < 100; i++) {
      d
        ..take(_front(2.99))
        ..take(_front(40, Solid.marker));
    }
    expect(d.total, 0);
    expect(d.dents, isEmpty);
    d.take(_front(10, Solid.rail));
    expect(d.front, inInclusiveRange(.12, .25));
    expect(d.left, 0);
    d
      ..repair()
      ..take(_front(25));
    expect(d.total, inInclusiveRange(.95, 1));
    expect(
      _front(10, Solid.sign).energy,
      lessThan(_front(10, Solid.pole).energy),
    );
    expect(
      _front(10, Solid.car).energy,
      lessThan(_front(10, Solid.tree).energy),
    );
  });

  test(
    'scraping accumulates energy, preserves the hit and repairs cleanly',
    () {
      final d = CarDamage();
      for (var i = 0; i < 13; i++) {
        d.take(_front(4, Solid.rail));
      }
      expect(d.total, closeTo(_front(10, Solid.rail).energy, 1e-8));
      expect(d.dents.length, 1);
      d.take(const Blow(V3(.95, 0, 0), V3(-1, 0, 0), 14, Solid.tree));
      expect(d.total, greaterThan(d.right));
      final copy = CarDamage.load(d.save());
      expect(copy.total, d.total);
      expect(copy.save(), d.save());
      expect(copy.dents.last.hit.side, Side.right);
      expect(() => CarDamage.load('[[1]]'), throwsFormatException);
      copy.repair();
      expect(copy.total, 0);
      expect(copy.dents, isEmpty);
      expect(CarDamage.load(copy.save()).total, 0);
    },
  );

  test('many contacts stay bounded, even after one panel bottoms out', () {
    final d = CarDamage();
    for (var i = 0; i < 2000; i++) {
      final a = i * .15;
      final p = V3(math.sin(a), 0, math.cos(a) * 2.2);
      d.take(Blow(p, p.unit * -1, 18, Solid.divider));
    }
    expect([d.front, d.rear, d.left, d.right, d.total], everyElement(1));
    expect(d.dents.length, lessThanOrEqualTo(16));
    expect(d.dents.map((d) => d.energy), everyElement(lessThanOrEqualTo(1)));
  });

  Car car(double speed) => Car(_Flat())..reset(V3.zero, 0, speed: speed);
  test('cosmetic mode and light knocks leave handling alone', () {
    const gas = DriveInput(throttle: 1);
    final clean = car(10).step(4, gas).speed;
    final c = car(10)..mechanicalDamage = false;
    // Hard, but short of the end of the car.
    c.damage.take(_front(23));
    expect(c.damage.wrecked, isFalse);
    expect(c.step(4, gas).speed, clean);
    c
      ..mechanicalDamage = true
      ..reset(V3.zero, 0, speed: 10);
    expect(c.damage.total, greaterThan(.8));
    expect(c.step(4, gas).speed, inOpenClosedRange(15, clean - 1));
    c.damage
      ..repair()
      ..take(_front(10));
    c.reset(V3.zero, 0, speed: 10);
    expect(c.step(4, gas).speed, clean);
  });

  test('front hits reduce top speed, severe hits extend stopping distance', () {
    double top(double front) {
      final c = car(60);
      c.damage.front = front;
      return c.step(50, const DriveInput(throttle: 1)).speed;
    }

    double stop(double rear) {
      final c = car(25);
      c.damage.rear = rear;
      c.step(6, const DriveInput(brake: 1));
      expect(c.state.speed.abs(), lessThan(.1));
      return -c.state.position.z;
    }

    expect(top(.93), inOpenClosedRange(30, top(0) - 8));
    expect(stop(1), inOpenClosedRange(stop(0) + 2, 55));
  });

  test('toe and pull are limited and point toward the injured wheel', () {
    for (final side in [-1, 1]) {
      final c = car(36);
      if (side < 0) {
        c.damage.left = 1;
      } else {
        c.damage.right = 1;
      }
      c.step(4, const DriveInput());
      expect(
        c.state.wheels.first.steerAngle,
        lessThan(c.state.wheels[1].steerAngle),
      );
      expect(c.state.position.x * side, inOpenClosedRange(.1, 2));
      expect(c.state.angularVelocity.y.abs(), lessThan(.03));
    }
  });
}
