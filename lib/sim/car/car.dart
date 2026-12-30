import 'dart:math' as math;

import '../../core/contracts.dart';
import 'damage.dart';

part 'body.dart';
part 'powertrain.dart';
part 'water.dart';
part 'wheel.dart';

const _dt = 1 / 240;
const _g = 9.81;

/// Rear-drive sports coupe. All distances in metres, times in seconds.
/// [state] and its four wheels are live objects owned by the car.
class Car {
  Car(this.surface, {V3 position = V3.zero, double heading = 0}) {
    for (var i = 0; i < 4; i++) {
      _wheels.add(_Wheel(state.wheels[i], i < 2, i.isEven));
    }
    reset(position, heading);
  }

  static const mass = 1540.0, wheelbase = 2.70, track = 1.60;
  static const comHeight = 0.48, radius = 0.37;
  static const maxSteer = 0.55;

  /// Extra wheel angle a steady bend needs at speed, rad per m/s2, times the
  /// wheelbase over its length. Measured on level asphalt.
  static const understeer = .0012;

  /// Suspension travel below ride height, which is where [WheelState]
  /// compression is counted from.
  static const droop = 0.105, bump = .14;

  final DrivableSurface surface;
  late final CarState state = _LiveState(_body);
  final _body = _Body();
  final _wheels = <_Wheel>[];
  final _engine = _Powertrain();
  final _hull = _Hull();

  /// The sea and still water, where there is any.
  WaterBody? water;

  /// Water stopped the engine. Only [reset] dries it out.
  bool get drowned => _hull.choke >= 1;

  /// The engine still runs, but the water is nearly too deep for it.
  bool get coughing => _hull.coughing;

  /// What to tell [DriverAssist] about the ground: how much of a full press
  /// the tyres can answer. Loose ground gives a little more than it seems to,
  /// because the car may slide on it.
  double get steerable => math.min(1, footing * 1.22);

  /// How much sideways force the ground gives, against a dry road.
  double get footing {
    var sum = 0.0;
    for (final w in _wheels) {
      sum += w.loose;
    }
    return sum / 4;
  }

  CarDamage damage = CarDamage();
  bool mechanicalDamage = true;
  bool absEnabled = true, stabilityControl = true, automatic = true;
  double _wetness = 0;

  /// Selects reverse at a standstill, with the automatic gearbox.
  set reverse(bool value) => _engine.backing = value;

  final _drawn = CarState();

  /// The car right now, for drawing and for the camera. The simulation moves
  /// in whole ticks while screens refresh in between, which would show as a
  /// tremble; this carries it on by the part of a tick still to come.
  CarState get drawn {
    final late = _ticks.clamp(0.0, 1.0) * _dt, b = _body;
    final o = b.omega, half = late / 2;
    final a = o.x * half, c = o.y * half, d = o.z * half;
    // World-frame rates multiply the attitude from the left.
    var x = b.x + a * b.w + c * b.z - d * b.y;
    var y = b.y + c * b.w + d * b.x - a * b.z;
    var z = b.z + d * b.w + a * b.y - c * b.x;
    var w = b.w - a * b.x - c * b.y - d * b.z;
    final n = 1 / math.sqrt(x * x + y * y + z * z + w * w);
    _drawn
      ..position = state.position + state.velocity * late
      ..velocity = state.velocity
      ..angularVelocity = state.angularVelocity
      ..acceleration = state.acceleration
      ..qx = x * n
      ..qy = y * n
      ..qz = z * n
      ..qw = w * n
      ..rpm = state.rpm
      ..throttle = state.throttle
      ..brake = state.brake
      ..steer = state.steer
      ..gear = state.gear
      ..speed = state.speed
      ..wade = state.wade
      ..flooded = state.flooded
      ..impact = state.impact;
    for (var i = 0; i < 4; i++) {
      final from = state.wheels[i];
      _drawn.wheels[i]
        ..steerAngle = from.steerAngle
        ..spin = from.spin + from.spinRate * late
        ..spinRate = from.spinRate
        ..compression = from.compression
        ..slipRatio = from.slipRatio
        ..slipAngle = from.slipAngle
        ..load = from.load
        ..grounded = from.grounded
        ..surface = from.surface;
    }
    return _drawn;
  }

  double get wetness => _wetness;
  set wetness(double value) => _wetness = value.clamp(0.0, 1.0);

  double _ticks = 0, _aim = 0, _alive = 1;
  bool _up = false, _down = false;
  int _request = 0;

  /// How far the air brake is up, 0 to 1.
  double _flaps = 0;
  final _flapArm = _Vec();

  /// Place the centre of mass at [position], raised to ride height and
  /// aligned with the surface if on the ground. Heading is clockwise from
  /// north in radians. Optional initial speed is signed and in m/s.
  void reset(V3 position, double heading, {double speed = 0}) {
    final hit = surface.sample(position.x, position.z, position.y);
    _body.reset(position, heading, hit, speed);
    _engine.reset(speed);
    _hull.reset();
    _ticks = _aim = _flaps = 0;
    _alive = 1;
    _up = _down = false;
    _request = 0;
    state.steer = state.brake = state.throttle = 0;
    for (final wheel in _wheels) {
      wheel.reset(speed);
    }
    _sample(0);
    _publish();
  }

  /// Hold [input] over this interval. Fractional ticks and button taps
  /// shorter than a tick carry through to the next call.
  CarState step(double dt, DriveInput input) {
    if (dt <= 0 || !dt.isFinite) return state;
    _ticks += dt * 240;
    if (input.shiftUp && !_up) _request = 1;
    if (input.shiftDown && !_down) _request = -1;
    _up = input.shiftUp;
    _down = input.shiftDown;
    if (_ticks < 1 - 1e-10) return state;
    state.steer = input.steer.clamp(-1.0, 1.0);
    // A finished engine does not answer, and does not creep either.
    final dead = drowned || mechanicalDamage && damage.wrecked;
    state.throttle = dead ? 0 : input.throttle.clamp(0.0, 1.0);
    _alive = dead ? math.max(0, _alive - dt / .9) : 1;
    state.brake = input.brake.clamp(0.0, 1.0);
    _hull.look(water, _body);
    while (_ticks >= 1 - 1e-10) {
      _tick(input.handbrake.clamp(0.0, 1.0));
      _request = 0;
      _ticks -= 1;
    }
    _publish();
    return state;
  }

  /// Resolve a world-space contact with a barrier or another car. [normal]
  /// points out of the obstacle, [depth] is penetration in metres. An
  /// obstacle that can be pushed has an [otherMass] in kg.
  void collideWith(
    V3 point,
    V3 normal,
    double depth, {
    double friction = 0.35,
    double otherMass = double.infinity,
  }) {
    _body.collideWith(point, normal, depth, friction, 1 / otherMass);
    _publish();
  }

  /// A stunt driver's push: metres a second forward, up and to the right, and
  /// radians a second of turning to the right. For filming only.
  void push({
    double forward = 0,
    double up = 0,
    double right = 0,
    double turn = 0,
  }) {
    final b = _body;
    b.velocity.set(
      b.velocity.x - b.back.x * forward + b.right.x * right,
      b.velocity.y - b.back.y * forward + b.right.y * right + up,
      b.velocity.z - b.back.z * forward + b.right.z * right,
    );
    b.rates.y -= turn;
    _publish();
  }

  /// Clip something light that gives way, such as a plastic marker post.
  void brush(double knock) {
    if (_body.velocity.length < 2) return;
    _body.velocity.set(
      _body.velocity.x * .985,
      _body.velocity.y,
      _body.velocity.z * .985,
    );
    _body.impact = math.max(_body.impact, knock);
    _publish();
  }

  void _publish() {
    state
      ..speed = -_body.velocity.dot(_body.back)
      ..qx = _body.x
      ..qy = _body.y
      ..qz = _body.z
      ..qw = _body.w
      ..gear = _engine.gear
      ..rpm = _engine.rpm * _alive
      ..wade = _hull.wade
      ..flooded = _hull.flooded
      ..impact = _body.impact;
  }

  void _sample(double steer, [double toe = 0]) {
    for (var i = 0; i < 4; ++i) {
      _wheels[i].sample(_body, surface, steer + (i.isEven ? -toe : toe));
    }
    for (var i = 0; i < 4; ++i) {
      _wheels[i].forces(_wheels[i ^ 1], _wetness);
    }
  }

  // Positive correction brakes a right wheel. Compare yaw rate with a
  // bicycle model limited by road grip, then damp body sideslip.
  // The handbrake asks for a slide, so then it only stops a spin.
  double _stability(double speed, double angle, double handbrake) {
    if (!stabilityControl || speed < 6) return _aim = 0;
    final limit = _g * (1 - 0.27 * _wetness) * footing / speed;
    final target = (angle * speed / (wheelbase + understeer * speed * speed))
        .clamp(-limit, limit);
    final side = _body.velocity.dot(_body.right) / speed;
    // A car takes a moment to answer its wheels. Without this every quick
    // flick looked like a slide, and cost a brake and most of the engine.
    _aim += (target - _aim) * (_dt / (.12 + _dt));
    if (handbrake > .3 && side.abs() < .22) return 0;
    final error = _aim + _body.rates.y + 1.8 * side;
    final fast = ((speed - 6) / 6).clamp(0.0, 1.0);
    return error.sign * fast * ((error.abs() - 0.13) * 1.9).clamp(0.0, 0.8);
  }

  /// The air brake: flaps that stand up over the last fifth of the pedal, which
  /// the autopilot never uses. The wind in them slows the car a little and
  /// presses the tyres onto the road a lot, straight through the hubs, so the
  /// springs do not sag. Far stronger than real flaps, because a stop from high
  /// speed has to feel sure.
  void _airBrake(double speed) {
    final pedal = ((state.brake - .8) / .2).clamp(0.0, 1.0);
    _flaps += (pedal - _flaps) * (_dt / (.1 + _dt));
    // The faster the wind, the more it folds them back.
    final wind = speed > 0 ? speed * speed / (1 + speed * speed / 1200) : 0.0;
    for (final wheel in _wheels) {
      // Twice as hard on the tail, which braking makes light. Shared equally,
      // the car turned round in a very fast bend without stability control.
      wheel.press = (wheel.front ? 2.6 : 5.2) * wind * _flaps;
    }
    _flapArm.set(0, 0, 0);
    _flapArm.add(_body.up, .5);
    _flapArm.add(_body.back, 1.6);
    _body.apply(_flapArm, _body.back, 2 * wind * _flaps);
  }

  void _tick(double handbrake) {
    final speed = -_body.velocity.dot(_body.back);
    var steer = state.steer * maxSteer, toe = 0.0, brakeDemand = state.brake;
    _engine.power = 1;
    if (mechanicalDamage && damage.total > .35) {
      double bent(double side) => math.max(0, (side - .35) / .65);
      _engine.power = damage.wrecked ? 0 : 1 - .55 * bent(damage.front);
      // Fade out at parking speeds and limit lateral acceleration at speed.
      final k = math.min(1.0, speed.abs() / 6) / (1 + speed * speed / 500);
      final left = bent(damage.left), right = bent(damage.right);
      if (left + right > 0) {
        final wobble = math.sin(state.wheels[0].spin);
        steer += k * ((right - left) * .0018 + (left + right) * .0012 * wobble);
        toe = k * math.max(left, right) * (.003 + .001 * wobble);
      }
      brakeDemand *= 1 - .51 * math.max(0, (damage.total - .7) / .3);
    }
    _engine.power *= _hull.breath;
    _airBrake(speed);
    _sample(steer, toe);
    final grade = -_body.back.y;
    var roadLoad = 0.0;
    if (grade > 0.025) {
      roadLoad = mass * _g * grade + _Body.drag * speed * speed;
      for (var i = 0; i < 4; ++i) {
        roadLoad += _wheels[i]._drag;
      }
    }
    _engine.select(
      speed,
      state.throttle,
      automatic,
      state.brake > 0,
      _request,
      roadLoad,
    );
    final left = _wheels[2], right = _wheels[3];
    final a = left.state.spinRate, b = right.state.spinRate;
    final correction = _stability(speed, steer, handbrake);
    final direction = _engine.gear < 0 ? -1.0 : 1.0;
    // On sand, grass and dirt the front wheels help the car to get going, or
    // every dune would be a trap. On a road this stays a rear-drive car.
    // Wheels that pull cannot also steer, so they pull less as they turn.
    final pull =
        ((.9 - footing) / .25).clamp(0.0, 1.0) *
        .6 *
        ((10 - speed.abs()) / 6).clamp(0.0, 1.0) *
        (1 - .85 * math.min(1, (steer / maxSteer).abs() * 2.2));
    final behind =
        left.tractionLimit(direction) + right.tractionLimit(direction);
    final ahead = pull == 0
        ? 0.0
        : pull *
              (_wheels[0].tractionLimit(direction) +
                  _wheels[1].tractionLimit(direction));
    final capacity = stabilityControl || pull > 0
        ? behind + ahead
        : double.infinity;
    final drive = _engine.drive(
      (a + b) * 0.5,
      state.throttle * (1 - correction.abs()),
      capacity,
      state.brake > 0 || handbrake > 0 ? 0 : (left._fx + right._fx) * radius,
    );
    // Viscous limited slip. Transfer torque from the faster half-shaft,
    // bounded by preload plus a fraction of the transmitted torque.
    final limit = 65 + drive.abs() * 0.25;
    final transfer = ((a - b) * 55).clamp(-limit, limit);
    final front = ahead <= 0 ? 0.0 : ahead / math.max(1, ahead + behind);

    var hold =
        state.brake > 0 &&
        state.throttle == 0 &&
        _body.velocity.length < 0.07 &&
        _body.rates.length < 0.15;
    for (var i = 0; hold && i < 4; ++i) {
      hold = _wheels[i].canHold(state.brake);
    }
    if (hold) {
      _body.velocity.x = _body.velocity.z = 0;
      for (var i = 0; i < 4; ++i) {
        _wheels[i].hold(_body);
      }
    } else {
      final oversteer = correction * _body.rates.y > 0;
      final brakeWheel = (oversteer ? 0 : 2) + (correction > 0 ? 1 : 0);
      for (var i = 0; i < 4; ++i) {
        final torque = i < 2
            ? drive * front * .5
            : drive * (1 - front) * .5 + (i == 2 ? -transfer : transfer);
        final brake = i == brakeWheel
            ? math.max(brakeDemand, correction.abs())
            : brakeDemand;
        _wheels[i].apply(_body, torque, brake, handbrake, absEnabled);
      }
    }
    _hull.push(water, _body, _wheels);
    _body.integrate();
    _body.groundContacts(surface);
  }
}
