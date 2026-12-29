import 'dart:math' as math;

import '../../core/contracts.dart';
import 'car.dart';

/// Turns keys, sticks and touch into a steady hand on the wheel.
///
/// Steering asks for sideways force, not for a wheel angle: a full press means
/// the same firm, holdable bend at any speed, and a tap means a small nudge.
/// Call once per frame. Speeds are in m/s.
class DriverAssist {
  double _want = 0, _held = 0, _help = 0, _throttle = 0, _brake = 0;

  /// Sideways acceleration of a full press on a dry road, m/s2.
  static const full = 7.4;

  /// Tyres can give about this much, m/s2. Never ask for more: past it the
  /// front only slides.
  static const most = 8.4;

  /// Quickest drift across the road while the help is on, m/s. It only softens
  /// a short press. Someone who keeps the key down, or is going slowly enough
  /// to turn off, means it.
  static const _cross = 5.0;

  /// How much of a bend the help takes. The rest is the driver's to steer.
  static const share = .75;

  void reset() => _want = _held = _help = _throttle = _brake = 0;

  /// [road] is the road under the car, for [help] with bends; [sensitivity]
  /// is 1 for normal, [grip] 1 for dry.
  DriveInput update(
    double dt,
    DriveInput raw,
    CarState car, {
    RoadPoint? road,
    bool help = true,
    double sensitivity = 1,
    double grip = 1,
  }) {
    if (dt <= 0) return raw;
    final asked = raw.steer.clamp(-1.0, 1.0);
    final speed = car.speed, v = speed.abs();
    _wind(dt, asked, v, sensitivity, help ? 40 : 24);

    // Bend wanted, 1/m, positive to the right.
    final v2 = math.max(v * v, 1.0);
    final lock = math.tan(Car.maxSteer) / Car.wheelbase;
    final reach = math.min(lock, full * grip * math.sqrt(sensitivity) / v2);
    var bend = _want * reach;
    final slide = _slide(car, speed);
    // Turning further into a slide only spins the car.
    if (slide * _want < 0) {
      bend *= 1 - ((slide.abs() - .12) / .3).clamp(0.0, 1.0);
    }

    final guide = help && road != null ? _guide(road, car, speed) : null;
    _help += ((guide == null ? 0 : 1) - _help) * (1 - math.exp(-dt * 5));
    if (guide != null) {
      // The road's own bend always counts. Straightening up is only for hands
      // off the wheel, so it never fights the driver.
      final free = 1 - math.min(1, _want.abs() * 1.6);
      // Crossing the road faster than about [_cross] is a swerve nobody means
      // to make with a key. Ease off as the car gets there.
      final crossing = guide.across * v * _want.sign / _cross;
      final meant = math.max((_held - .45) / .5, (16 - v) / 6).clamp(0.0, 1.0);
      final ease =
          1 - (1 - meant) * (crossing * crossing.abs()).clamp(0.0, 1.0);
      bend =
          _help * (guide.bend * share + guide.back * free) +
          bend * (1 - _help + _help * ease);
    }
    final limit = math.min(lock, most * grip / v2);
    bend = bend.clamp(-limit, limit);

    // Bicycle model with the car's own understeer, as in its stability control.
    final angle =
        math.atan(bend * (Car.wheelbase + Car.understeer * v * v)) +
        // Hands let the wheels follow a slide, which is what stops one.
        slide.sign * math.max(0, slide.abs() - .06) * .8;
    return DriveInput(
      steer: (angle / Car.maxSteer).clamp(-1.0, 1.0),
      throttle: _throttle = _press(_throttle, raw.throttle, dt, 2.6, 7),
      brake: _brake = _press(_brake, raw.brake, dt, 4.5, 9),
      handbrake: raw.handbrake,
      shiftUp: raw.shiftUp,
      shiftDown: raw.shiftDown,
    );
  }

  /// Angle from where the nose points to where the car goes, clockwise from
  /// above.
  static double _slide(CarState car, double speed) {
    if (speed < 5) return 0;
    final v = car.velocity;
    final side =
        v.x * (1 - 2 * (car.qy * car.qy + car.qz * car.qz)) +
        v.y * 2 * (car.qx * car.qy + car.qz * car.qw) +
        v.z * 2 * (car.qx * car.qz - car.qy * car.qw);
    return math.atan2(side, speed);
  }

  void _wind(
    double dt,
    double asked,
    double v,
    double sensitivity,
    double eager,
  ) {
    // A stick is already smooth; a key is all or nothing.
    final key = asked == 0 || asked.abs() == 1;
    final turning = asked != 0;
    _held = turning ? _held + dt : 0;
    if (!key) {
      _want += (asked - _want) * (1 - math.exp(-dt * 14));
      return;
    }
    final back = _want * asked < 0 || _want.abs() > asked.abs();
    // A tap stays small, a held key is all there in a fifth of a second.
    // [eager] is less without the help, which leaves only the key to hold it.
    final on = (.6 + eager * math.min(_held, .2) + 14 / (4 + v)) * sensitivity;
    final off = 10 + 20 / (4 + v);
    var left = dt;
    if (back) {
      final to = _want * asked < 0 ? 0.0 : asked;
      final move = (to - _want).clamp(-off * left, off * left);
      _want += move;
      left -= move.abs() / off;
      if (_want.abs() < 1e-9) _want = 0;
    }
    if (left > 0 && _want.abs() <= asked.abs()) {
      _want += (asked - _want).clamp(-on * left, on * left);
    }
  }

  static double _press(
    double now,
    double to,
    double dt,
    double on,
    double off,
  ) => now + (to - now).clamp(-off * dt, on * dt);

  /// The road's bend and a gentle turn back to its direction, both 1/m in the
  /// car's frame, and the sine of the angle at which the car is crossing it.
  /// Null when not driving along the road.
  static ({double bend, double back, double across})? _guide(
    RoadPoint road,
    CarState car,
    double speed,
  ) {
    if (speed < 3) return null;
    final v = car.velocity, f = road.forward;
    final l = math.sqrt(v.x * v.x + v.z * v.z);
    if (l < 3) return null;
    final along = (v.x * f.x + v.z * f.z) / l;
    if (along.abs() < .86) return null;
    final way = along.sign;
    // Clockwise from above, from where the car is going to where the road is.
    final across = (v.x * road.right.x + v.z * road.right.z) / l * way;
    final turn = -across.clamp(-.25, .25);
    return (
      bend: road.curvature * way,
      back: turn * 1.2 / math.max(8, l * .8),
      across: across,
    );
  }
}
