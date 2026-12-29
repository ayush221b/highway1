import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/sim/autopilot.dart';
import 'package:highway1/sim/car/car.dart';

import 'collisions_test.dart' show Level, r0;

void main() {
  test('it stops behind a waiting car, and follows when that car goes', () {
    final start = r0.at(3000);
    final car = Car(DriveSurface([], Level(start.position.y)))
      ..reset(
        start.position + start.right * Autopilot.laneCentre(start),
        start.heading,
        speed: 24,
      );
    final waiting = TrafficCar(1, 0, 0, 4.6);
    final pilot = Autopilot(r0)..others = () => [waiting];
    var at = 3095.0;
    void place() {
      final p = r0.at(at);
      waiting
        ..position = p.position + p.right * Autopilot.laneCentre(p)
        ..heading = p.heading;
    }

    double room() => Autopilot.leader([waiting], car.state)!.$1;
    var least = 1e9;
    double s() => r0.project(car.state.position.x, car.state.position.z);
    place();
    for (var i = 0; i < 60 * 14; i++) {
      car.step(1 / 60, pilot.update(1 / 60, car.state, s()));
      least = room() < least ? room() : least;
    }
    expect(car.state.speed.abs(), lessThan(.6));
    expect(least, greaterThan(1));
    expect(room(), lessThan(9));

    waiting.speed = 11;
    for (var i = 0; i < 60 * 12; i++) {
      at += 11 / 60;
      place();
      car.step(1 / 60, pilot.update(1 / 60, car.state, s()));
      expect(room(), greaterThan(1));
    }
    expect(car.state.speed, closeTo(11, 2.5));
  });

  test('it sees a car standing across its lane, not one waiting beside it', () {
    // Someone from a side road at Pigeon Point stood with the nose in the
    // lane, and the car that drives itself ran into it.
    final car = CarState();
    TrafficCar across(double x) => TrafficCar(1, 0, 0, 5)
      ..position = car.position + V3(x, 0, -40)
      ..heading = -math.pi / 2
      ..speed = 3;
    final (room, pace) = Autopilot.leader([across(3)], car)!;
    expect(room, closeTo(35.25, .1));
    expect(pace, closeTo(0, 1e-9));
    expect(Autopilot.leader([across(6)], car), isNull);
  });

  test('where its lane ends it falls in behind the car beside it', () {
    // It moved over into a car in Half Moon Bay, where two lanes become one.
    final car = CarState();
    final beside = TrafficCar(1, 0, 0, 4.6)
      ..position = car.position + const V3(-3.4, 0, -12)
      ..speed = 15;
    expect(Autopilot.leader([beside], car), isNull);
    final (room, pace) = Autopilot.leader([beside], car, merging: true)!;
    expect(room, closeTo(7.45, .1));
    expect(pace, closeTo(15, .01));
  });

  test('cars in the next lane and coming the other way do not slow it', () {
    final car = CarState();
    TrafficCar at(double x, double z, {bool south = true}) =>
        TrafficCar(1, 0, 0, 4.6)
          ..position = car.position + V3(x, 0, z)
          ..southbound = south;
    expect(Autopilot.leader([at(3.5, -30)], car), isNull);
    expect(Autopilot.leader([at(0, 30)], car), isNull);
    expect(Autopilot.leader([at(0, -30, south: false)], car), isNull);
    expect(Autopilot.leader([at(0, -30)], car)!.$1, closeTo(25.45, .1));
  });
}
