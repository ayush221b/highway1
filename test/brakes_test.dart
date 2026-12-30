import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/car/driver_assist.dart';

const _mph = .44704, _g = 9.81, _dt = 1 / 60, _feet = 3.281;
const _pedal = DriveInput(brake: 1);

/// Straight and even for ever. The right wheels may run on something else.
class _Road implements DrivableSurface {
  _Road({this.kind = SurfaceKind.asphalt, this.grade = 0, this.beside})
    : _normal = V3(0, 1, grade).unit;
  final SurfaceKind kind;
  final SurfaceKind? beside;
  final double grade;
  final V3 _normal;

  @override
  SurfaceHit sample(double x, double z, double nearY) =>
      SurfaceHit(-z * grade, _normal, x > 0 ? beside ?? kind : kind);
}

double _degrees(double sine) =>
    math.asin(sine.clamp(-1.0, 1.0)) * 180 / math.pi;
double _pitch(CarState s) => _degrees(-2 * (s.qy * s.qz - s.qx * s.qw));

/// Where the nose points, degrees clockwise from north.
double _nose(CarState s) =>
    math.atan2(
      -2 * (s.qx * s.qz + s.qy * s.qw),
      1 - 2 * (s.qx * s.qx + s.qy * s.qy),
    ) *
    180 /
    math.pi;

/// Angle between where the nose points and where the car goes, degrees.
double _slide(CarState s) {
  final course = math.atan2(s.velocity.x, -s.velocity.z) * 180 / math.pi;
  return ((_nose(s) - course + 540) % 360 - 180).abs();
}

/// Holds the brake key from [mph] to a standstill, pedal ramp and all.
class _Stop {
  _Stop(Car car, double mph) {
    car.reset(V3.zero, 0, speed: mph * _mph);
    final a = DriverAssist(), s = car.state, from = s.position;
    var last = s.speed, before = 0.0;
    while (s.speed > .3 && time < 30) {
      car.step(_dt, a.update(_dt, _pedal, s));
      time += _dt;
      final now = (last - s.speed) / _dt / _g;
      last = s.speed;
      if (now >= .9) bite = math.min(bite, time);
      if (time > .6 && s.speed > 2) {
        jump = math.max(jump, (now - before).abs());
        least = math.min(least, now);
      }
      before = now;
      dive = math.min(dive, _pitch(s));
      turned = math.max(turned, _nose(s).abs());
      aside = math.max(aside, s.position.x.abs());
      slide = math.max(slide, s.speed > 3 ? _slide(s) : 0);
    }
    feet = (s.position - from).length * _feet;
  }

  /// [bite] is when the car first slows by .9 g, [jump] the largest change of
  /// that from one frame to the next, and [least] the weakest it gets.
  double feet = 0, time = 0, bite = 99, jump = 0, least = 99;
  double dive = 0, turned = 0, aside = 0, slide = 0;
}

void main() {
  test('the brakes bite at once and hardest at high speed', () {
    for (final (mph, short, long) in [
      (30.0, 24, 30),
      (60.0, 88, 98),
      (100.0, 205, 240),
      (140.0, 350, 410),
    ]) {
      final r = _Stop(Car(_Road()), mph), why = '$mph mph';
      // ignore: avoid_print
      print(
        '${mph.round()} mph: ${r.feet.round()} ft, ${r.time.toStringAsFixed(1)} s, '
        '.9 g after ${r.bite.toStringAsFixed(2)} s, nose down ${(-r.dive).toStringAsFixed(1)} deg',
      );
      expect(r.feet, inInclusiveRange(short, long), reason: why);
      if (mph >= 60) expect(r.bite, lessThan(.1), reason: why);
      expect(r.jump, lessThan(.02), reason: why);
      expect(r.least, greaterThan(1), reason: why);
      expect(r.turned, lessThan(.5), reason: why);
      expect(r.aside, lessThan(.3), reason: why);
      expect(r.dive, inInclusiveRange(-4, -2.5), reason: why);
    }
  });

  test('worse ground and a wreck still cost about what they always did', () {
    for (final mph in [60.0, 100.0, 140.0]) {
      final dry = _Stop(Car(_Road()), mph).feet;
      // How much longer each stop was before the car had an air brake.
      for (final (name, car, was) in [
        ('wet', Car(_Road())..wetness = 1, 1.316),
        ('sand', Car(_Road(kind: SurfaceKind.sand)), 1.632),
        ('6% downhill', Car(_Road(grade: -.06)), 1.056),
        ('wrecked', Car(_Road())..damage.rear = 1, 1.191),
      ]) {
        final longer = _Stop(car, mph).feet / dry;
        expect(longer, greaterThan(1.02), reason: '$name at $mph');
        expect(longer, closeTo(was, .06), reason: '$name at $mph');
      }
    }
  });

  test('braking hard in a bend neither spins the car nor runs it wide', () {
    // Metres outside the bend it was in, before the car had an air brake.
    for (final (mph, was, wasWet) in [
      (50.0, .32, .48),
      (80.0, 1.04, 1.47),
      (110.0, 2.30, 3.23),
    ]) {
      for (final wet in [false, true]) {
        final car = Car(_Road())
          ..wetness = wet ? 1 : 0
          ..reset(V3.zero, 0, speed: mph * _mph);
        final a = DriverAssist(), s = car.state, grip = wet ? .73 : 1.0;
        for (var i = 0; i < 180; i++) {
          final gas = ((mph * _mph - s.speed) * .5).clamp(0.0, 1.0);
          final raw = DriveInput(steer: 1, throttle: gas);
          car.step(_dt, a.update(_dt, raw, s, grip: grip));
        }
        final radius = -s.speed / s.angularVelocity.y, v = s.velocity.unit;
        final centre = s.position + V3(-v.z, 0, v.x) * radius;
        var wide = 0.0, slide = 0.0, fast = 0.0;
        while (s.speed > 3) {
          const raw = DriveInput(steer: 1, brake: 1);
          car.step(_dt, a.update(_dt, raw, s, grip: grip));
          wide = math.max(wide, (s.position - centre).length - radius);
          slide = math.max(slide, _slide(s));
          if (s.speed > 12) fast = math.max(fast, _slide(s));
        }
        final why = '$mph mph, wet $wet';
        expect(wide, lessThan(wet ? wasWet : was), reason: why);
        // The tail steps out a little at the end, at walking pace.
        expect(slide, lessThan(18), reason: why);
        expect(fast, lessThan(5), reason: why);
      }
    }
  });

  test('two wheels on the gravel do not turn the car round', () {
    for (final mph in [50.0, 80.0, 110.0, 140.0]) {
      final r = _Stop(Car(_Road(beside: SurfaceKind.gravel)), mph);
      expect(r.slide, lessThan(8), reason: '$mph mph');
    }
  });

  test('without a hard brake the car is the one it was', () {
    Matcher same(double was) => closeTo(was, was * .01);
    Car at(double speed) => Car(_Road())..reset(V3.zero, 0, speed: speed);
    var car = at(0), time = 0.0;
    while (car.state.speed < 60 * _mph) {
      car.step(1 / 240, const DriveInput(throttle: 1));
      time += 1 / 240;
    }
    expect(time, same(4.658), reason: '0-60 mph, s');
    car = at(60);
    expect(car.step(60, const DriveInput(throttle: 1)).speed, same(77.78));
    for (final (mph, metres) in [(60, 152.1), (100, 252.6), (140, 349.6)]) {
      final s = at(mph * _mph).step(6, const DriveInput());
      expect(-s.position.z, same(metres), reason: 'coasting from $mph');
    }
    // Most of the pedal is plain brakes, and all that the autopilot uses.
    for (final (pedal, feet) in [(.3, 1004.1), (.5, 641.2), (.8, 558.2)]) {
      car = at(140 * _mph);
      while (car.state.speed > .3) {
        car.step(_dt, DriveInput(brake: pedal));
      }
      expect(-car.state.position.z * _feet, same(feet), reason: '$pedal');
    }
    car = at(25);
    final a = DriverAssist(), s = car.state;
    var pull = 0.0;
    for (var i = 0; i < 360; i++) {
      final gas = ((25 - s.speed) * .5).clamp(0.0, 1.0);
      car.step(_dt, a.update(_dt, DriveInput(steer: 1, throttle: gas), s));
      if (i >= 180) pull -= s.speed * s.angularVelocity.y / _g / 180;
    }
    expect(pull, same(.7289), reason: 'bend, g');
    car.reset(V3.zero, 0, speed: 18);
    a.reset();
    var slide = 0.0;
    for (var i = 0; i < 330; i++) {
      final raw = i < 30
          ? const DriveInput(steer: 1)
          : i < 80
          ? const DriveInput(steer: 1, handbrake: 1)
          : const DriveInput(throttle: .3);
      car.step(.01, a.update(.01, raw, s));
      slide = math.max(slide, _slide(s));
    }
    expect(slide, same(43.07), reason: 'handbrake, degrees');
  });
}
