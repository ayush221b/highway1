import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/car/driver_assist.dart';

/// Level and straight, due north, for ever.
class _Flat implements DrivableSurface {
  @override
  SurfaceHit sample(double x, double z, double nearY) =>
      const SurfaceHit(0, V3(0, 1, 0), SurfaceKind.asphalt);
}

const _dt = 1 / 100, _g = 9.81;
const _off = DriveInput();

Car _rolling(double speed) => Car(_Flat())..reset(V3.zero, 0, speed: speed);

RoadPoint _straight(CarState s) => RoadPoint(
  s: -s.position.z,
  position: V3(0, 0, s.position.z),
  heading: 0,
  grade: 0,
  curvature: 0,
  bank: 0,
  lanesSouth: 1,
  lanesNorth: 1,
  laneWidth: 3.6,
  shoulder: 1,
  speedLimit: 25,
  kind: RoadKind.values.first,
  divided: false,
);

/// Body lean and nose-down angle, degrees.
double _roll(CarState s) =>
    math.asin((2 * (s.qx * s.qy + s.qz * s.qw)).clamp(-1.0, 1.0)) *
    180 /
    math.pi;
double _pitch(CarState s) =>
    math.asin((-2 * (s.qy * s.qz - s.qx * s.qw)).clamp(-1.0, 1.0)) *
    180 /
    math.pi;

/// Angle between where the car goes and the road, degrees.
double _course(CarState s) =>
    math.atan2(s.velocity.x, -s.velocity.z) * 180 / math.pi;

/// Angle between where the nose points and where the car goes, degrees.
double _slide(CarState s) {
  final nose = math.atan2(
    -2 * (s.qx * s.qz + s.qy * s.qw),
    1 - 2 * (s.qx * s.qx + s.qy * s.qy),
  );
  var d = nose * 180 / math.pi - _course(s);
  while (d > 180) {
    d -= 360;
  }
  while (d < -180) {
    d += 360;
  }
  return d;
}

/// Holds the right arrow key from a straight run at [v] with the help on.
({
  double half,
  double roll,
  double aside,
  double course1,
  double course3,
  double pull,
})
_hold(double v) {
  final car = _rolling(v), a = DriverAssist(), s = car.state;
  double? half;
  var roll = 0.0, aside = 0.0, course1 = 0.0, pull = 0.0;
  for (var i = 1; i <= 300; i++) {
    final gas = ((v - s.speed) * .5).clamp(0.0, 1.0);
    final raw = DriveInput(steer: 1, throttle: gas);
    car.step(_dt, a.update(_dt, raw, s, road: _straight(s)));
    final now = -s.speed * s.angularVelocity.y;
    pull = math.max(pull, now / _g);
    if (now > 3.1) half ??= i * _dt;
    roll = math.max(roll, _roll(s).abs());
    if (i == 50) aside = s.position.x;
    if (i == 100) course1 = _course(s);
  }
  return (
    half: half ?? 9,
    roll: roll,
    aside: aside,
    course1: course1,
    course3: _course(s),
    pull: pull,
  );
}

void main() {
  test('a held key turns the car at once, and as far as you like', () {
    for (final v in [15.0, 25.0, 35.0]) {
      final r = _hold(v);
      // ignore: avoid_print
      print(
        '${(v * 2.237).round()} mph: 0.32 g after ${r.half.toStringAsFixed(2)} s, most ${r.pull.toStringAsFixed(2)} g, '
        '${r.aside.toStringAsFixed(2)} m aside in 0.5 s, turned ${r.course1.toStringAsFixed(1)} deg in 1 s and ${r.course3.toStringAsFixed(1)} in 3 s, lean ${r.roll.toStringAsFixed(1)} deg',
      );
      expect(r.half, lessThan(.25), reason: '$v');
      expect(r.pull, inInclusiveRange(.68, .92), reason: '$v');
      // The help used to stop at 9 degrees, which felt like rails.
      expect(r.course3, greaterThan(28), reason: '$v');
      expect(r.roll, inInclusiveRange(2.3, 3.6), reason: '$v');
    }
  });

  test('a tap is still a nudge', () {
    for (final v in [15.0, 25.0, 35.0]) {
      final car = _rolling(v), a = DriverAssist(), s = car.state;
      for (var i = 0; i < 200; i++) {
        final raw = i < 9 ? const DriveInput(steer: 1) : _off;
        car.step(_dt, a.update(_dt, raw, s, road: _straight(s)));
      }
      expect(s.position.x, inInclusiveRange(.03, .35), reason: '$v');
      expect(_course(s).abs(), lessThan(.5), reason: '$v');
    }
  });

  test('the nose dips under braking and lifts pulling away', () {
    final car = _rolling(30), a = DriverAssist(), s = car.state;
    var dive = 0.0, squat = 0.0;
    for (var i = 0; i < 200; i++) {
      car.step(_dt, a.update(_dt, const DriveInput(brake: 1), s));
      if (s.speed > 3) dive = math.min(dive, _pitch(s));
    }
    final other = _rolling(6), t = other.state;
    a.reset();
    for (var i = 0; i < 200; i++) {
      other.step(_dt, a.update(_dt, const DriveInput(throttle: 1), t));
      squat = math.max(squat, _pitch(t));
    }
    expect(dive, inInclusiveRange(-3.5, -2.0));
    expect(squat, inInclusiveRange(1.0, 2.5));
  });

  test('the handbrake slides the car, and letting go catches it', () {
    for (final (v, hold) in [(12.0, 30), (12.0, 70), (18.0, 30), (18.0, 50)]) {
      final car = _rolling(v), a = DriverAssist(), s = car.state;
      var slide = 0.0;
      for (var i = 0; i < 330; i++) {
        final raw = i < 30
            ? const DriveInput(steer: 1)
            : i < 30 + hold
            ? const DriveInput(steer: 1, handbrake: 1)
            : const DriveInput(throttle: .3);
        car.step(_dt, a.update(_dt, raw, s));
        slide = math.max(slide, _slide(s).abs());
      }
      final why = '$v m/s for ${hold / 100} s';
      expect(slide, inInclusiveRange(14, 60), reason: why);
      expect(_slide(s).abs(), lessThan(3), reason: why);
      expect(s.speed, greaterThan(3), reason: why);
    }
  });

  test('quick steering does not cost speed', () {
    // The stability control took flicks for slides: a wheel braked, the engine
    // cut, and the car crawled at full throttle.
    double after(bool weave) {
      final car = _rolling(8), a = DriverAssist(), s = car.state;
      for (var i = 0; i < 400; i++) {
        final steer = weave
            ? (i ~/ 30).isEven
                  ? 1.0
                  : -1.0
            : 0.0;
        final raw = DriveInput(steer: steer, throttle: 1);
        car.step(_dt, a.update(_dt, raw, s, road: _straight(s)));
      }
      return s.speed;
    }

    final straight = after(false), weaving = after(true);
    // ignore: avoid_print
    print('after 4 s: $straight m/s straight, $weaving weaving');
    expect(weaving, greaterThan(straight * .85));
  });
}
