part of 'car.dart';

class _Powertrain {
  // Overall ratios including the final drive. Index 0 = R, 1 = N.
  static const _ratios = [-11.6, 0.0, 12.8, 8.65, 6.66, 5.42, 4.55, 3.86, 3.33];
  static const _rpm = 30 / math.pi;
  static const _idle = 900 / _rpm;
  double power = 1;
  int gear = 1;
  double crank = _idle;
  double _shift = 0, _override = 0, _cooldown = 0;

  /// The driver wants to go backwards. Automatic gearbox only.
  bool backing = false;

  double get rpm => crank * _rpm;
  double get _ratio => _ratios[gear + 1];

  void reset(double speed) {
    gear = speed < 0 ? -1 : 1;
    while (gear > 0 && gear < 7 && _roadRpm(speed, gear) > 5300) {
      ++gear;
    }
    crank = math.max(_idle, _ratio * speed / Car.radius);
    _shift = _override = _cooldown = 0;
  }

  double _roadRpm(double speed, int g) =>
      speed * _ratios[g + 1] * _rpm / Car.radius;

  void _change(int next) {
    gear = next;
    _shift = 0.105;
    _cooldown = 0.65;
  }

  void select(
    double speed,
    double throttle,
    bool automatic,
    bool braking,
    int request,
    double roadLoad,
  ) {
    _override -= _dt;
    _cooldown -= _dt;
    _shift -= _dt;
    if (request != 0) {
      final next = gear + request;
      if (next >= -1 &&
          next <= 7 &&
          (next > 0 || speed.abs() < 1) &&
          _roadRpm(speed, next).abs() < 7450) {
        _change(next);
        _override = 6;
      }
      return;
    }
    if (automatic && speed.abs() < 1 && _cooldown <= 0) {
      if (backing && gear != -1) return _change(-1);
      if (!backing && gear < 1) return _change(1);
    }
    if (!automatic || gear <= 0 || _override > 0 || _cooldown > 0) return;
    // Use ground speed to ignore wheelspin. Check the RPM *after* a
    // downshift against the upshift threshold to leave a wide dead band.
    final upAt = 2450 + 4150 * throttle;
    if (!braking && gear < 7 && _roadRpm(speed, gear) > upAt) {
      // On a climb, hold this gear until the next ratio can actually
      // sustain the road load. RPM hysteresis alone still hunts on long hills.
      final next = _ratios[gear + 2];
      final pull =
          _engine(throttle, speed * next / Car.radius) *
          next *
          0.92 /
          Car.radius;
      if (roadLoad <= 0 || pull > roadLoad) _change(gear + 1);
    } else if (gear > 1 && _roadRpm(speed, gear - 1) < upAt * 0.74) {
      _change(gear - 1);
    }
  }

  // Net flywheel torque in Nm. Broad midrange plateau, constant-power
  // region above 6k and progressively cut fuel near the redline.
  double _engine(double throttle, double omega) {
    final revs = omega * _rpm;
    final torque = math.min(
      232000 / omega,
      (258 + 0.056 * revs).clamp(0.0, 415.0),
    );
    final fuel = throttle * ((7480 - revs) / 340).clamp(0.0, 1.0);
    return power * torque * fuel - (24 + 0.083 * omega) * (1 - fuel);
  }

  double drive(
    double wheelRate,
    double throttle,
    double capacity,
    double tyreTorque,
  ) {
    const inertia = 0.32;
    final ratio = _ratio;
    final shaft = ratio * wheelRate;
    var engine = _engine(throttle, crank);
    if (ratio == 0) {
      crank = (crank + engine * _dt / inertia).clamp(_idle, 8200 / _rpm);
      return 0;
    }
    // Solve for a common engine/axle speed at the end of this tick.
    // Limit the coupling torque during launch, shifts and traction control.
    final engagement =
        ((math.max(shaft, crank) - _idle) / 110 + 0.12 * throttle).clamp(
          0.0,
          1.0,
        );
    final shift = (1 - _shift / 0.105).clamp(0.0, 1.0);
    final limit = 680.0 * engagement * shift;
    const axleInertia = 2.0 * _Wheel._inertia;
    final mismatch =
        (crank - shaft) / _dt +
        engine / inertia +
        tyreTorque * ratio / axleInertia;
    final efficiency = mismatch > 0 ? 0.92 : 1 / 0.92;
    final lock =
        mismatch / (1 / inertia + ratio * ratio * efficiency / axleInertia);
    final clutch = lock
        .clamp(-limit, math.min(limit, capacity / (ratio.abs() * efficiency)))
        .toDouble();
    // A fuel cut prevents a flare when the rear tyres reach peak slip.
    if (clutch < lock && crank > _idle + 130 && capacity.isFinite) {
      engine = math.min(engine, clutch);
    }
    crank = (crank + (engine - clutch) * _dt / inertia).clamp(
      _idle,
      8200 / _rpm,
    );
    return clutch * ratio * efficiency;
  }
}
