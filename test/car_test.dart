import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/sim/car/driver_assist.dart';

const _full = DriveInput(throttle: 1);
const _brake = DriveInput(brake: 1);
const _coast = DriveInput();
const _sixty = 60 * 0.44704;
const _g = 9.81;
const _tick = 1 / 240;

class _Road implements DrivableSurface {
  _Road({this.kind = SurfaceKind.asphalt, this.grade = 0, this.bank = 0})
    : normal = V3(bank, 1, grade).unit;
  final SurfaceKind kind;
  final double grade, bank;
  final V3 normal;

  @override
  SurfaceHit sample(double x, double z, double nearY) =>
      SurfaceHit(-z * grade - x * bank, normal, kind);
}

Car _rolling(double speed) => Car(_Road())..reset(V3.zero, 0, speed: speed);

void main() {
  test('a press asks for the same firm bend at any speed, and winds on', () {
    const right = DriveInput(steer: 1, throttle: 1, shiftUp: true);
    CarState at(double speed) => CarState()
      ..speed = speed
      ..velocity = V3(0, 0, -speed);
    double pull(double steer, double v) =>
        v *
        v *
        math.tan(steer * Car.maxSteer) /
        (Car.wheelbase + Car.understeer * v * v);
    for (final v in [15.0, 25.0, 40.0]) {
      final assist = DriverAssist();
      // Eight frames at 100 a second.
      var tap = const DriveInput();
      for (var i = 0; i < 8; i++) {
        tap = assist.update(.01, right, at(v));
      }
      // How far this moves the car is measured in handling_test.dart.
      expect(pull(tap.steer, v), inInclusiveRange(.3, 2), reason: '$v');
      expect(tap.throttle, inInclusiveRange(.1, .4));
      expect(tap.shiftUp, isTrue);
      final held = assist.update(1.5, right, at(v));
      expect(pull(held.steer, v), closeTo(DriverAssist.full, .1));
      expect(held.throttle, 1);
      expect(
        assist.update(.35, const DriveInput(), at(v)).steer,
        0,
        reason: 'lets go quickly',
      );
    }
    final parked = DriverAssist();
    expect(parked.update(2, right, at(0)).steer, closeTo(1, 1e-6));
    expect(
      parked.update(2, const DriveInput(steer: -1), at(0)).steer,
      closeTo(-1, 1e-6),
    );
    // Even in the wet it never asks the tyres for more than they have.
    final wet = DriverAssist()..update(2, right, at(30), grip: .7);
    expect(
      pull(wet.update(.1, right, at(30), grip: .7).steer, 30),
      lessThan(DriverAssist.most * .7),
    );
  });

  test('what is drawn moves evenly on a 100 Hz screen', () {
    final car = _rolling(30);
    double? last;
    var least = double.infinity, most = 0.0;
    for (var i = 0; i < 200; i++) {
      car.step(1 / 100, _coast);
      final z = car.drawn.position.z;
      if (last != null && i > 5) {
        least = math.min(least, last - z);
        most = math.max(most, last - z);
      }
      last = z;
    }
    // Whole ticks alone would jump by 12 cm; only the slowing is left.
    expect(most - least, lessThan(.02));
    expect(least, greaterThan(.28));
  });

  test('launch transfers load to the driven axle and reaches 60 mph', () {
    final car = Car(_Road());
    final s = car.state;
    final front = s.wheels.first.load;
    expect(2 * front / (Car.mass * _g), closeTo(0.48, 1e-10));
    car.step(1, _full);
    expect(s.wheels[0].load, lessThan(front));
    expect(s.wheels[2].load, greaterThan(0.3 * Car.mass * _g));
    expect(s.wheels[2].slipRatio, inInclusiveRange(0.05, 0.15));
    var ticks = 240;
    while (ticks < 240 * 6 && s.speed < _sixty) {
      car.step(_tick, _full);
      ticks++;
    }
    expect(ticks * _tick, inInclusiveRange(4.6, 5.6));
    expect(s.gear, 2);
    expect(s.velocity.z, closeTo(-_sixty, 0.1));
  });

  test('terminal speed in seventh on a long level straight', () {
    final car = Car(_Road());
    final gears = <int>{};
    for (var i = 0; i < 100; i++) {
      gears.add(car.step(1, _full).gear);
    }
    final before = car.state.speed;
    final s = car.step(15, _full);
    expect(gears, {1, 2, 3, 4, 5, 6, 7});
    expect(s.speed, closeTo(before, 0.35));
    expect(s.speed * 3.6, inInclusiveRange(250, 300));
    expect(s.gear, 7);
  });

  test('60–0 mph dry, wet and with the wheels locked', () {
    double brakingDistance({double wetness = 0, bool abs = true}) {
      final car = _rolling(_sixty)
        ..wetness = wetness
        ..absEnabled = abs;
      final s = car.step(0.5, _brake);
      expect(s.wheels.first.load, greaterThan(s.wheels.last.load));
      for (final wheel in s.wheels) {
        expect(wheel.spinRate, abs ? greaterThan(0) : equals(0));
      }
      car.step(4, _brake);
      expect(s.velocity.length, lessThan(0.002));
      return -s.position.z;
    }

    final dry = brakingDistance();
    // The whole pedal at once, with no ramp: brakes_test.dart has the rest.
    expect(dry, inInclusiveRange(25, 29));
    expect(brakingDistance(wetness: 1) / dry, inInclusiveRange(1.25, 1.60));
    expect(brakingDistance(abs: false), greaterThan(dry * 1.1));
  });

  test('sustained skidpad limit across a sweep of steering angles', () {
    var best = 0.0;
    for (final lock in [0.10, 0.15, 0.20, 0.25, 0.30, 0.35]) {
      final car = _rolling(20);
      final s = car.state;
      var sum = 0.0;
      for (var i = 0; i < 600; i++) {
        // Regulate speed, wind on lock over two seconds, settle for four,
        // then average the final four seconds of the circle.
        car.step(
          1 / 60,
          DriveInput(
            throttle: (0.12 + 0.7 * (20 - s.speed)).clamp(0.0, 1.0),
            steer: lock * math.min(1.0, i / 120),
          ),
        );
        if (i >= 360) sum -= s.speed * s.angularVelocity.y / _g;
      }
      final g = sum / 240;
      expect(s.speed, closeTo(20, 0.5));
      expect(s.acceleration.length / _g, closeTo(g, 0.02));
      expect(s.wheels[0].load, greaterThan(s.wheels[1].load));
      best = math.max(best, g);
    }
    expect(best, inInclusiveRange(0.92, 1.05));
  });

  test('all nine surfaces affect traction and rolling drag', () {
    final speeds = <SurfaceKind, double>{};
    final coast = <SurfaceKind, double>{};
    for (final kind in SurfaceKind.values) {
      final car = Car(_Road(kind: kind));
      speeds[kind] = car.step(5, _full).speed;
      expect(car.state.wheels.every((w) => w.surface == kind), isTrue);
      car.reset(V3.zero, 0, speed: 20);
      coast[kind] = car.step(2, _coast).speed;
      car.reset(V3.zero, 0);
      car.wetness = 1;
      expect(car.step(5, _full).speed, lessThan(speeds[kind]!));
    }
    for (final kind in [SurfaceKind.dirt, SurfaceKind.grass]) {
      expect(speeds[kind]!, lessThan(0.65 * speeds[SurfaceKind.asphalt]!));
      expect(coast[kind]!, lessThan(coast[SurfaceKind.asphalt]! - 0.5));
    }
  });

  test('brake holds uphill and downhill on a 10% grade for ten seconds', () {
    for (final grade in [0.1, -0.1]) {
      final car = Car(_Road(grade: grade));
      final start = car.state.position;
      var drift = 0.0;
      for (var i = 0; i < 2400; i++) {
        final s = car.step(_tick, _brake);
        drift = math.max(drift, (s.position - start).length);
      }
      expect(drift, lessThan(0.01));
      expect(car.step(2, _coast).speed * grade, lessThan(-0.1));
    }
  });

  test('steady light throttle on a long climb does not hunt', () {
    final car = Car(_Road(grade: 0.1));
    var last = 1;
    for (var i = 0; i < 120 * 10; i++) {
      final gear = car.step(0.1, const DriveInput(throttle: 0.3)).gear;
      if (gear == last) continue;
      expect(gear, last + 1);
      last = gear;
    }
    expect(last, greaterThan(1));
    expect(car.state.speed, greaterThan(15));
  });

  test(
    'paddles latch once, temporarily override auto and select reverse at rest',
    () {
      const up = DriveInput(shiftUp: true);
      const down = DriveInput(shiftDown: true);
      final car = Car(_Road());
      expect(car.step(1, up).gear, 2);
      expect(car.step(4, _coast).gear, 2);
      expect(car.step(2, _coast).gear, 1);
      car.step(_tick / 2, down);
      expect(car.step(_tick / 2, _coast).gear, 0);
      expect(car.step(_tick, down).gear, -1);
      expect(car.step(1, _full).speed, lessThan(-2));
      car.reset(V3.zero, 0);
      car.automatic = false;
      expect(car.step(5, _full).gear, 1);
      expect(car.step(0.5, down).gear, 1);
      expect(car.step(0.5, up).gear, 2);
    },
  );

  test('engine braking slows the car more in a lower gear', () {
    final low = _rolling(15)..automatic = false;
    final high = _rolling(15)..automatic = false;
    high.step(0.4, const DriveInput(shiftUp: true));
    low.step(0.4, _coast);
    final lowStart = low.state.speed;
    final highStart = high.state.speed;
    expect(
      lowStart - low.step(2, _coast).speed,
      greaterThan(highStart - high.step(2, _coast).speed),
    );
  });

  test('a key tap at 110 km/h gives a gentle drift', () {
    final car = _rolling(110 / 3.6);
    final assist = DriverAssist();
    final s = car.state;
    var peak = 0.0;
    for (var i = 0; i < 180; i++) {
      final raw = i < 5 ? const DriveInput(steer: 1) : _coast;
      car.step(1 / 60, assist.update(1 / 60, raw, s));
      peak = math.max(peak, s.acceleration.x.abs() / _g);
    }
    expect(peak, lessThan(0.2));
    expect(s.position.x, inInclusiveRange(0.1, 1));
    expect(s.angularVelocity.y.abs(), lessThan(0.001));
    expect(s.steer, 0);
  });

  test('assisted lane change at 100 km/h recovers without a spin', () {
    final car = _rolling(100 / 3.6);
    final s = car.state;
    final assist = DriverAssist();
    var yaw = 0.0;
    for (var i = 0; i < 240; i++) {
      final raw = DriveInput(
        steer: i < 96 ? math.sin(2 * math.pi * i / 96) : 0,
        throttle: 0.12,
      );
      car.step(1 / 60, assist.update(1 / 60, raw, s));
      yaw = math.max(yaw, s.angularVelocity.y.abs());
    }
    expect(s.position.x, inInclusiveRange(3.2, 4.2));
    expect(yaw, lessThan(0.55));
    expect(s.velocity.x.abs(), lessThan(0.5));
    expect(s.angularVelocity.y.abs(), lessThan(0.001));
    expect(s.speed, greaterThan(24));
  });

  test('switching off stability control permits rear wheelspin', () {
    final car = Car(_Road())
      ..stabilityControl = false
      ..wetness = 1;
    final s = car.step(1, _full);
    expect(s.wheels[2].slipRatio, greaterThan(1));
    expect(s.wheels[0].slipRatio.abs(), lessThan(0.01));
  });

  test('drop, offset wall strike, roof contact and reset', () {
    final car = Car(_Road(), position: const V3(0, 5, 0));
    final s = car.state;
    expect(s.wheels.every((w) => !w.grounded && w.load == 0), isTrue);
    car.step(4, _coast);
    expect(s.position.y, closeTo(Car.comHeight, 0.001));
    expect(s.velocity.length, lessThan(0.01));

    // A sideways slide trips the right wheels against a low barrier.
    car.reset(V3.zero, 0);
    s.velocity = const V3(15, 0, 0);
    car.collideWith(const V3(0.87, 0.10, 0), const V3(-1, 0, 0), 0.08);
    expect(s.position.x, closeTo(-0.08, 1e-8));
    expect(s.impact, closeTo(15, 1e-8));
    expect(s.angularVelocity.length, greaterThan(1));
    var minHeight = 1.0, peakSpeed = 0.0;
    for (var i = 0; i < 2400; i++) {
      car.step(_tick, _coast);
      minHeight = math.min(s.position.y, minHeight);
      peakSpeed = math.max(peakSpeed, s.velocity.length);
    }
    expect(peakSpeed, lessThan(15));
    expect(minHeight, greaterThan(0.3));
    expect(1 - 2 * (s.qx * s.qx + s.qz * s.qz), lessThan(-0.99));
    expect(s.position.y, closeTo(0.86, 0.01));
    expect(s.velocity.length, lessThan(0.1));
    expect(s.angularVelocity.length, lessThan(0.1));
    expect(s.impact, lessThan(0.01));
    car.reset(const V3(35000, 0, -150000), math.pi / 2);
    expect(s.position.y, Car.comHeight);
    expect(s.velocity.length + s.angularVelocity.length + s.impact, 0);
    expect(s.wheels.every((w) => w.grounded && w.spinRate == 0), isTrue);
    car.step(1, _full);
    expect(s.position.x, greaterThan(35002));
    expect(s.position.z, closeTo(-150000, 1e-8));
  });

  test(
    'rapid compound rotation stays bounded during a long fall and landing',
    () {
      final car = Car(_Road())..reset(const V3(0, 150, 0), 0, speed: 40);
      final s = car.state;
      s.angularVelocity = const V3(2, 5, 40);
      var maxRate = 0.0, minHeight = 150.0;
      for (var i = 0; i < 240 * 12; i++) {
        car.step(_tick, _coast);
        _checkFinite(s);
        maxRate = math.max(maxRate, s.angularVelocity.length);
        minHeight = math.min(minHeight, s.position.y);
      }
      expect(maxRate, lessThan(45));
      expect(minHeight, greaterThan(0.3));
      expect(s.position.y, lessThan(1));
      expect(s.angularVelocity.length, lessThan(0.1));
    },
  );

  test('a separating overlap corrects position without adding speed', () {
    final car = _rolling(20);
    final s = car.state;
    car.collideWith(const V3(0, 0, 0), const V3(0, 0, -2), 0.25);
    expect(s.speed, 20);
    expect(s.position.z, -0.25);
    expect(s.impact, 0);
  });

  test('fractional ticks carry over, including at more than 240 fps', () {
    final single = Car(_Road());
    final split = Car(_Road());
    for (var second = 0; second < 12; second++) {
      final input = DriveInput(
        throttle: 0.7,
        steer: second.isEven ? 0.05 : -0.05,
      );
      single.step(1, input);
      for (var i = 0; i < 59; i++) {
        split.step(1 / 1000, input);
        split.step(1 / 59 - 1 / 1000, input);
      }
      _expectMatch(single.state, split.state);
    }
  });

  test('60 s random controls replay identically at 1 and 240 fps', () {
    final slow = _rolling(40), fast = _rolling(40);
    final random = math.Random(3791);
    for (var second = 0; second < 60; second++) {
      final input = _randomInput(random, true);
      slow.step(1, input);
      for (var i = 0; i < 240; i++) {
        fast.step(_tick, input);
      }
      _expectMatch(slow.state, fast.state);
    }
  });

  for (final hz in [1, 240]) {
    for (final powered in [false, true]) {
      test(
        '60 s at $hz fps, finite state and energy balance, throttle $powered',
        () {
          final car = _rolling(50);
          final s = car.state;
          final random = math.Random(231);
          final initial = _energy(s);
          var previous = initial;
          for (var second = 0; second < 60; second++) {
            var available = 0.0;
            for (var i = 0; i < hz; i++) {
              final input = _randomInput(random, powered);
              car.step(1 / hz, input);
              available += 350000 * input.throttle / hz;
              _checkFinite(s);
            }
            // Sample over whole seconds so exchanges with tyre deflection
            // and transient suspension motion have time to settle.
            final energy = _energy(s);
            expect(
              energy,
              lessThanOrEqualTo(previous + available + 1),
              reason: 'mechanical energy at t=${second + 1} s, joules',
            );
            previous = energy;
          }
          if (!powered) expect(previous.abs(), lessThan(1));
          expect(previous, lessThan(initial));
        },
      );
    }
  }

  test('benchmark four 60 Hz frames average below one millisecond', () {
    final car = _rolling(24);
    const input = DriveInput(throttle: 0.3, steer: 0.045);
    const batches = 2000;
    for (var i = 0; i < 500; i++) {
      car.step(1 / 60, input);
    }
    final timer = Stopwatch()..start();
    for (var i = 0; i < batches; i++) {
      for (var j = 0; j < 4; j++) {
        car.step(1 / 60, input);
      }
    }
    timer.stop();
    final ms = timer.elapsedMicroseconds / (1000 * batches);
    // ignore: avoid_print
    print('Mean for four 60 Hz frames (${batches * 16} physics steps): $ms ms');
    expect(ms, lessThan(1));
  });
}

DriveInput _randomInput(math.Random random, bool powered) => DriveInput(
  throttle: powered ? random.nextDouble() : 0,
  brake: random.nextDouble() * 0.3,
  steer: random.nextDouble() * 2 - 1,
  handbrake: random.nextDouble() < 0.05 ? 1 : 0,
);

void _checkFinite(CarState s) {
  final q2 = s.qx * s.qx + s.qy * s.qy + s.qz * s.qz + s.qw * s.qw;
  var sum =
      s.position.length +
      s.velocity.length +
      s.acceleration.length +
      s.angularVelocity.length +
      s.speed +
      s.impact +
      s.rpm +
      q2;
  for (final w in s.wheels) {
    sum +=
        w.steerAngle +
        w.spin +
        w.spinRate +
        w.compression +
        w.slipRatio +
        w.slipAngle +
        w.load;
  }
  if (!sum.isFinite || (q2 - 1).abs() > 1e-10) {
    fail('Nonfinite state or non-unit attitude');
  }
}

void _expectMatch(CarState a, CarState b) {
  expect((a.position - b.position).length, 0);
  expect((a.velocity - b.velocity).length, 0);
  expect((a.acceleration - b.acceleration).length, 0);
  expect((a.angularVelocity - b.angularVelocity).length, 0);
  expect(
    [a.qx, a.qy, a.qz, a.qw, a.rpm, a.speed, a.gear],
    [b.qx, b.qy, b.qz, b.qw, b.rpm, b.speed, b.gear],
  );
  for (var i = 0; i < 4; i++) {
    final u = a.wheels[i], v = b.wheels[i];
    expect(
      [u.spin, u.spinRate, u.load, u.slipAngle, u.slipRatio],
      [v.spin, v.spinRate, v.load, v.slipAngle, v.slipRatio],
    );
  }
}

double _sq(double x) => x * x;

// Mechanical energy relative to level, stationary ride height and idle.
// Include wheel and crank inertia, body rotation in its principal frame,
// gravitational potential, spring preload and anti-roll bars.
double _energy(CarState s) {
  final q = V3(s.qx, s.qy, s.qz);
  final omega = s.angularVelocity;
  final rates = omega + q.cross(q.cross(omega) - omega * s.qw) * 2;
  var joules =
      Car.mass *
          (s.velocity.dot(s.velocity) / 2 +
              _g * (s.position.y - Car.comHeight)) +
      0.5 * (2250 * _sq(rates.x) + 2470 * _sq(rates.y) + 590 * _sq(rates.z)) +
      0.16 * (_sq(s.rpm) - _sq(900)) * _sq(math.pi / 30);
  for (var i = 0; i < 4; i++) {
    final w = s.wheels[i];
    final travel = w.compression - 0.105;
    joules +=
        0.825 * _sq(w.spinRate) +
        Car.mass * _g * (i < 2 ? 0.24 : 0.26) * travel +
        0.5 * (i < 2 ? 38000 : 41000) * _sq(travel);
    if (i.isEven) {
      joules +=
          0.5 *
          (i < 2 ? 16500 : 11500) *
          _sq(w.compression - s.wheels[i + 1].compression);
    }
  }
  return joules;
}
