part of 'car.dart';

/// Dry grip multiplier, fraction lost when wet, rolling resistance coefficient.
enum _Compound {
  asphalt(1, 0.27, 0.014),
  concrete(0.97, 0.25, 0.016),
  paint(0.89, 0.46, 0.017),
  gravel(0.66, 0.22, 0.048),
  dirt(0.59, 0.34, 0.066),
  grass(0.48, 0.47, 0.080),
  sand(0.52, 0.10, 0.078),
  wetSand(0.64, 0.10, 0.034),
  rock(0.78, 0.33, 0.041),
  water(0.30, 0.0, 0.10);

  const _Compound(this.grip, this.loss, this.drag);
  final double grip, loss, drag;

  static _Compound forSurface(SurfaceKind kind) => switch (kind) {
    SurfaceKind.asphalt => asphalt,
    SurfaceKind.concrete => concrete,
    SurfaceKind.paint => paint,
    SurfaceKind.gravel => gravel,
    SurfaceKind.dirt => dirt,
    SurfaceKind.grass => grass,
    SurfaceKind.sand => sand,
    SurfaceKind.wetSand => wetSand,
    SurfaceKind.rock => rock,
    SurfaceKind.water => water,
  };
}

class _Wheel {
  _Wheel(this.state, this.front, bool left)
    : x = (left ? -0.5 : 0.5) * Car.track,
      z = Car.wheelbase * (front ? -0.52 : 0.48);

  static const _inertia = 1.65;
  static const _droop = Car.droop;
  final WheelState state;
  final bool front;
  final double x, z;
  final _arm = _Vec(), _normal = _Vec(), _speed = _Vec();
  final _forward = _Vec(), _right = _Vec();

  /// Grip of loose ground against a road's, 1 on anything hard.
  double loose = 1;
  double _travel = 0, _load = 0, _grip = 0, _drag = 0;
  double _long = 0, _side = 0, _fx = 0, _fy = 0;

  /// What the air brake pushes this hub down with, N.
  double press = 0;

  void reset(double speed) {
    state.spin = state.slipRatio = state.slipAngle = 0;
    state.spinRate = speed / Car.radius;
    _long = _side = press = 0;
  }

  void sample(_Body body, DrivableSurface surface, double steer) {
    // Ray from the nominal contact point along suspension travel. Project
    // vertical height error onto the local plane to handle banks and grades.
    body.world(_arm, x, -Car.comHeight, z);
    final p = body.position;
    final hit = surface.sample(p.x + _arm.x, p.z + _arm.z, p.y + _arm.y);
    _normal.read(hit.normal);
    final alignment = body.up.dot(_normal);
    final gap = (p.y + _arm.y - hit.height) * _normal.y;
    _travel = alignment > 0.35
        ? (-gap / alignment).clamp(-_droop, Car.bump)
        : -_droop;
    state
      ..surface = hit.kind
      ..steerAngle = front ? steer : 0
      ..compression = _droop + _travel
      ..grounded = _travel > -_droop;
    if (!state.grounded) {
      _load = 0;
      return;
    }

    _arm.add(body.up, _travel);
    body.speedAt(_speed, _arm);
    final compressionRate = -_speed.dot(_normal) / alignment;
    final spring = (front ? 27000 : 29000) * _travel;
    final damper = (compressionRate > 0 ? 2700 : 3500) * compressionRate;
    final stop = math.max(0.0, _travel - 0.065);
    _load =
        Car.mass * _g * (front ? 0.24 : 0.26) +
        spring +
        damper +
        2200000 * stop * stop;

    // Steer in the chassis plane and construct an orthonormal tangent pair
    // on the surface. Positive angles steer towards the driver's right.
    _forward.set(0, 0, 0);
    _forward.add(body.back, -math.cos(state.steerAngle));
    _forward.add(body.right, math.sin(state.steerAngle));
    _right.cross(_forward, _normal);
    _right.normalize();
    _forward.cross(_normal, _right);
    _long = _speed.dot(_forward);
    _side = _speed.dot(_right);
  }

  void forces(_Wheel other, double wetness) {
    final bar = (front ? 11000 : 7000) * (_travel - other._travel);
    final load = state.load = state.grounded
        ? (_load + bar).clamp(0.0, 30000.0)
        : 0.0;
    if (load == 0) {
      state.slipRatio = state.slipAngle = 0;
      _fx = _fy = _drag = _grip = 0;
      return;
    }
    final rubber = _Compound.forSurface(state.surface);
    loose = rubber.grip > .85 ? 1 : rubber.grip;
    // The air brake pushes on the hub, so the tyre feels it and the springs
    // do not.
    final weight = load + press;
    final sensitivity = (1 - 0.105 * (weight / (Car.mass * _g / 4) - 1)).clamp(
      0.65,
      1.1,
    );
    _grip = weight * rubber.grip * (1 - wetness * rubber.loss) * sensitivity;
    _drag = weight * rubber.drag * (1 + 0.32 * wetness);

    // First-order carcass deflection over relaxation lengths in metres.
    // Regularise at walking speed and include a small viscous component.
    final speed = math.max(3.5, _long.abs());
    final distance = speed * _dt;
    final slip = (state.spinRate * Car.radius - _long) / speed;
    final angle = math.atan(_side / speed);
    state.slipRatio += (slip - state.slipRatio) * distance / (0.28 + distance);
    state.slipAngle += (angle - state.slipAngle) * distance / (0.38 + distance);
    // Longitudinal stiffness saturates under exceptional bump loads.
    // This also keeps the wheel inertia solve stable on hard landings.
    final stiffness = _grip > 6500 ? 6500 / _grip : 1.0;
    final sx = 14 * stiffness * (0.94 * state.slipRatio + 0.06 * slip);
    final sy = -(front ? 11.5 : 13.0) * (0.94 * state.slipAngle + 0.06 * angle);
    // Combined-slip Magic Formula. Share one friction ellipse so braking
    // while cornering trades lateral grip for longitudinal force.
    final s = math.sqrt(sx * sx + sy * sy);
    final scale = _grip * (s < 1e-8 ? 1.55 : math.sin(1.55 * math.atan(s)) / s);
    _fx = 1.12 * sx * scale;
    _fy = 1.065 * sy * scale;
  }

  double tractionLimit(double direction) {
    final target =
        (_long + direction * 0.115 * math.max(3.5, _long.abs())) / Car.radius;
    return math.max(
      0.0,
      direction *
          ((target - state.spinRate) * _inertia / _dt + _fx * Car.radius),
    );
  }

  bool canHold(double brake) =>
      state.load > 0 &&
      _normal.y > 0.5 &&
      math.min(_grip, brake * (front ? 3480 : 1960) / Car.radius) * _normal.y >=
          state.load * math.sqrt(math.max(0.0, 1 - _normal.y * _normal.y));

  void hold(_Body body) {
    // Static tyre friction balances the tangent component of gravity.
    // The resultant acts vertically through the contact patch.
    state.spinRate = state.slipAngle = state.slipRatio = 0;
    body.apply(_arm, _vertical, state.load / _normal.y);
  }

  void apply(
    _Body body,
    double drive,
    double brake,
    double handbrake,
    bool abs,
  ) {
    if (state.load > 0) {
      body.apply(_arm, _normal, state.load);
      body.apply(
        _arm,
        _forward,
        _fx - _drag * _long / math.sqrt(1 + _long * _long),
      );
      body.apply(_arm, _right, _fy);
    }
    final free = state.spinRate + (drive - _fx * Car.radius) * _dt / _inertia;
    // The brakes squeeze harder as the air presses, or the tyres could not use
    // it all.
    var reduction =
        brake * ((front ? 3480 : 1960) + .6 * press) * _dt / _inertia;
    if (abs && state.load > 0 && _long.abs() > 1.2 && free * _long > 0) {
      // Meter pressure so the wheel stays near peak slip. The parking brake
      // acts independently and can still lock the rear axle.
      reduction = math.min(
        reduction,
        math.max(0.0, free.abs() - 0.88 * _long.abs() / Car.radius),
      );
    }
    if (!front) reduction += handbrake * 2830 * _dt / _inertia;
    state.spinRate = free.sign * math.max(0.0, free.abs() - reduction);
    state.spin = (state.spin + state.spinRate * _dt) % (2 * math.pi);
  }
}

final _vertical = _Vec()..y = 1;
