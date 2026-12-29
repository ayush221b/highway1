import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/sea.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/car/driver_assist.dart';

/// A beach that slopes north into the sea as the real ones do.
class _Beach implements DrivableSurface, WaterBody {
  _Beach({this.floor, this.waves = false});
  final double? floor;
  final bool waves;
  double time = 0;

  double ground(double z) {
    if (floor case final f?) return f;
    final out = -z;
    return out < 0
        ? -out * .06
        : out < 27
        ? -out * .0252
        : -.68 - (out - 27) * .087;
  }

  @override
  SurfaceHit sample(double x, double z, double nearY) {
    final slope = (ground(z + 1) - ground(z - 1)) / 2;
    return SurfaceHit(
      ground(z),
      V3(0, 1, -slope).unit,
      ground(z) > .7 ? SurfaceKind.sand : SurfaceKind.wetSand,
    );
  }

  @override
  double? waterAt(double x, double z) =>
      waves ? Sea.height(x, z, time, math.exp(math.min(0, z) / 28)) : 0;
}

const _dt = 1 / 100;
double _nose(CarState s) =>
    math.asin((2 * (s.qy * s.qz - s.qx * s.qw)).clamp(-1.0, 1.0)) *
    180 /
    math.pi;

void main() {
  test('wading through a hand of water slows the car but does not stop it', () {
    final sea = _Beach(floor: -.22);
    final car = Car(sea)
      ..water = sea
      ..reset(V3.zero, 0, speed: 15);
    var seconds = 0.0;
    while (car.state.speed > 9 && seconds < 9) {
      car.step(_dt, const DriveInput());
      seconds += _dt;
    }
    expect(seconds, inInclusiveRange(.6, 3.5));
    for (var i = 0; i < 1500; i++) {
      car.step(_dt, const DriveInput(throttle: 1));
    }
    // ignore: avoid_print
    print(
      '.22 m deep: 15 to 9 m/s in ${seconds.toStringAsFixed(1)} s, '
      '${car.state.speed.toStringAsFixed(1)} m/s flat out',
    );
    expect(car.drowned, isFalse);
    expect(car.state.flooded, lessThan(.05));
    expect(car.state.speed, inInclusiveRange(6, 22));
  });

  test('how deep the car can stand', () {
    double? afloat, dead;
    for (var deep = .10; deep <= 1.2; deep += .05) {
      final sea = _Beach(floor: -deep);
      final car = Car(sea)
        ..water = sea
        ..reset(V3.zero, 0);
      for (var i = 0; i < 300; i++) {
        car.step(_dt, const DriveInput(brake: .3));
      }
      final load = car.state.wheels.fold(0.0, (a, w) => a + w.load);
      if (load < 200) afloat ??= deep;
      for (var i = 0; i < 3000; i++) {
        car.step(_dt, const DriveInput(brake: .3));
      }
      if (car.drowned) dead ??= deep;
    }
    // ignore: avoid_print
    print('afloat from $afloat m, engine stops from $dead m');
    expect(dead, inInclusiveRange(.5, .75));
  });

  test('driven straight into the sea it floats, fills and goes down', () {
    for (final waves in [false, true]) {
      final sea = _Beach(waves: waves);
      final car = Car(sea)
        ..water = sea
        ..reset(const V3(0, 0, 40), 0, speed: 14);
      double? wet, stopped, under;
      var worst = 0.0, fastest = 0.0, nose = 0.0;
      for (var i = 0; i < 3500; i++) {
        final t = sea.time = i * _dt;
        car.step(_dt, const DriveInput(throttle: 1));
        final s = car.state;
        if (s.wade > .05) wet ??= t;
        if (car.drowned) stopped ??= t;
        final top = sea.waterAt(s.position.x, s.position.z)!;
        if (s.position.y + .86 < top) under ??= t;
        if (wet != null) {
          worst = math.max(worst, s.angularVelocity.length);
          fastest = math.max(fastest, s.velocity.y.abs());
          if (under == null) nose = math.min(nose, -_nose(s).abs());
        }
        expect(s.position.y.isFinite, isTrue);
      }
      // ignore: avoid_print
      print(
        'waves $waves: in the water ${wet?.toStringAsFixed(1)} s, engine stops '
        '+${(stopped! - wet!).toStringAsFixed(1)} s, roof under '
        '+${((under ?? 99) - wet).toStringAsFixed(1)} s, '
        '${(-car.state.position.z).toStringAsFixed(0)} m out, turns at most '
        '${worst.toStringAsFixed(2)} rad/s, rises or falls '
        '${fastest.toStringAsFixed(1)} m/s, tilt ${nose.toStringAsFixed(0)}',
      );
      expect(stopped - wet, inInclusiveRange(3, 14));
      expect(under, isNotNull);
      expect(under! - wet, inInclusiveRange(6, 22));
      expect(worst, lessThan(2.2));
    }
  });

  test('backing out in time saves the car', () {
    final sea = _Beach();
    final car = Car(sea)
      ..water = sea
      ..reset(const V3(0, 0, 12), 0, speed: 7);
    var i = 0;
    while (!car.coughing && i++ < 3000) {
      car.step(_dt, const DriveInput(throttle: .8));
    }
    // The driver hears the engine cough, thinks for a moment and stops.
    for (var k = 0; k < 45; k++) {
      car.step(_dt, const DriveInput(throttle: .8));
    }
    while (car.state.speed > .3 && i++ < 3000) {
      car.step(_dt, const DriveInput(brake: 1));
    }
    final far = car.state.position.z;
    car.reverse = true;
    for (var k = 0; k < 2000; k++) {
      car.step(_dt, const DriveInput(throttle: .7));
    }
    // ignore: avoid_print
    print('turned back ${(-far).toStringAsFixed(0)} m out');
    expect(car.drowned, isFalse);
    expect(car.state.position.z, greaterThan(0));
    expect(car.state.flooded, 0);
  });

  test('falling from a bridge ends in the water, not through it', () {
    final sea = _Beach(floor: -30);
    final car = Car(sea)
      ..water = sea
      ..reset(const V3(0, 60, 0), 0, speed: 20);
    var low = 0.0;
    for (var i = 0; i < 1200; i++) {
      car.step(_dt, const DriveInput());
      low = math.min(low, car.state.position.y);
      expect(car.state.velocity.length, lessThan(45));
      if (i > 500) expect(car.state.angularVelocity.length, lessThan(4));
    }
    // ignore: avoid_print
    print('deepest in the first 12 s: ${low.toStringAsFixed(1)} m');
    expect(low, greaterThan(-12));
  });

  test('on dry land the sea changes nothing', () {
    final sea = _Beach(floor: 4);
    final a = Car(sea)..reset(V3.zero, 0, speed: 20);
    final b = Car(sea)
      ..water = sea
      ..reset(V3.zero, 0, speed: 20);
    for (var i = 0; i < 500; i++) {
      const go = DriveInput(throttle: .5, steer: .1);
      a.step(_dt, go);
      b.step(_dt, go);
    }
    expect((a.state.position - b.state.position).length, 0);
  });

  test('sand is quick enough to enjoy', () {
    for (final (name, z) in [('dry', 200.0), ('wet', 8.0)]) {
      final sea = _Beach();
      final car = Car(sea)..reset(V3(0, 0, z), math.pi / 2);
      var to15 = 0.0;
      while (car.state.speed < 15 && to15 < 30) {
        car.step(_dt, const DriveInput(throttle: 1));
        to15 += _dt;
      }
      // ignore: avoid_print
      print('$name sand: 0 to 34 mph in ${to15.toStringAsFixed(1)} s');
      expect(to15, lessThan(name == 'dry' ? 9 : 5.5));
    }
  });

  test('the car turns on sand', () {
    final sea = _Beach(floor: 3);
    for (final v in [5.0, 9.0, 15.0]) {
      final car = Car(sea)..reset(V3.zero, 0, speed: v);
      final help = DriverAssist();
      var turned = 0.0;
      for (var i = 0; i < 200; i++) {
        final gas = car.state.speed < v ? 1.0 : 0.0;
        car.step(
          _dt,
          help.update(
            _dt,
            DriveInput(steer: 1, throttle: gas),
            car.state,
            grip: car.steerable,
          ),
        );
        turned -= car.state.angularVelocity.y * _dt;
      }
      // ignore: avoid_print
      print('sand, $v m/s: ${(turned * 180 / math.pi).round()} degrees in 2 s');
      expect(
        turned * 180 / math.pi,
        greaterThan(
          v < 8
              ? 62
              : v < 12
              ? 50
              : 25,
        ),
      );
    }
  });
}
