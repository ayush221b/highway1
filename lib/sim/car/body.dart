part of 'car.dart';

// Reused by the solver. Immutable V3s are only needed at the CarState boundary.
class _Vec {
  double x = 0, y = 0, z = 0;

  void set(double a, double b, double c) {
    x = a;
    y = b;
    z = c;
  }

  void read(V3 v) => set(v.x, v.y, v.z);
  V3 _last = V3.zero;
  V3 snapshot() {
    if (_last.x != x || _last.y != y || _last.z != z) _last = V3(x, y, z);
    return _last;
  }

  void add(_Vec v, double scale) =>
      set(x + v.x * scale, y + v.y * scale, z + v.z * scale);
  double dot(_Vec v) => x * v.x + y * v.y + z * v.z;
  double get length => math.sqrt(dot(this));
  void normalize() {
    final k = 1 / math.max(length, 1e-12);
    set(x * k, y * k, z * k);
  }

  void cross(_Vec a, _Vec b) =>
      set(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
}

/// Centre of mass translation in world space. Principal moments (kg m²)
/// and angular rates in right/up/back body axes.
class _Body {
  static const drag = 0.5 * 1.225 * 0.66;
  static const ix = 2250.0, iy = 2470.0, iz = 590.0;

  final position = _Vec(), velocity = _Vec(), acceleration = _Vec();
  final right = _Vec(), up = _Vec(), back = _Vec();
  final rates = _Vec(), omega = _Vec();
  final force = _Vec(), torque = _Vec();
  final _moment = _Vec(), _local = _Vec();
  final _patches = List.generate(8, (_) => _Contact());
  final _offset = _Vec();
  final _tangent = _Vec(), _speed = _Vec();
  double x = 0, y = 0, z = 0, w = 1, impact = 0;

  void reset(V3 p, double heading, SurfaceHit hit, double speed) {
    final n = hit.normal;
    final height = hit.height + Car.comHeight / math.max(n.y, 0.5);
    final grounded = p.y <= height + 0.001;
    position.set(p.x, math.max(height, p.y), p.z);
    // Tilt the yaw frame onto the deck on a bank or grade.
    final s = math.sin(-heading * 0.5), c = math.cos(-heading * 0.5);
    final a = grounded ? math.sqrt((1 + n.y) * 0.5) : 1.0;
    final b = grounded ? n.z / (2 * a) : 0.0;
    final d = grounded ? -n.x / (2 * a) : 0.0;
    x = b * c - d * s;
    y = a * s;
    z = d * c + b * s;
    w = a * c;
    rates.set(0, 0, 0);
    acceleration.set(0, 0, 0);
    impact = 0;
    _frame();
    velocity.set(-back.x * speed, -back.y * speed, -back.z * speed);
  }

  void world(_Vec out, double a, double b, double c) {
    out.set(
      right.x * a + up.x * b + back.x * c,
      right.y * a + up.y * b + back.y * c,
      right.z * a + up.z * b + back.z * c,
    );
  }

  void _frame() {
    final inv = 1 / math.sqrt(x * x + y * y + z * z + w * w);
    x *= inv;
    y *= inv;
    z *= inv;
    w *= inv;
    right.set(
      1 - 2 * (y * y + z * z),
      2 * (x * y + z * w),
      2 * (x * z - y * w),
    );
    up.set(2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w));
    back.set(2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y));
    world(omega, rates.x, rates.y, rates.z);
  }

  void speedAt(_Vec out, _Vec arm) {
    out.cross(omega, arm);
    out.add(velocity, 1);
  }

  void apply(_Vec arm, _Vec direction, double newtons) {
    force.add(direction, newtons);
    _moment.cross(arm, direction);
    torque.add(_moment, newtons);
  }

  void integrate() {
    final v = velocity.length;
    // Dynamic pressure, drag area 0.66 m² and a small net negative lift.
    force.add(velocity, -drag * v);
    final forward = velocity.dot(back);
    force.add(up, -0.5 * 1.225 * 0.12 * forward * forward);
    acceleration.set(
      force.x / Car.mass,
      force.y / Car.mass - _g,
      force.z / Car.mass,
    );
    velocity.add(acceleration, _dt);
    position.add(velocity, _dt);
    force.set(0, 0, 0);

    final p = rates.x + _dt * (torque.dot(right) - 65 * rates.x) / ix;
    final q = rates.y + _dt * (torque.dot(up) - 80 * rates.y) / iy;
    final r = rates.z + _dt * (torque.dot(back) - 40 * rates.z) / iz;
    torque.set(0, 0, 0);

    // Implicit midpoint for torque-free rotation. Forward Euler adds energy
    // to the gyroscopic terms at every step of a fast, airborne tumble.
    // Iterate for the midpoint rates (normally one or two passes).
    const half = _dt / 2;
    var mx = p, my = q, mz = r;
    for (var i = 0; i < 8; ++i) {
      final nx = p + half * (iy - iz) / ix * my * mz;
      final ny = q + half * (iz - ix) / iy * mz * mx;
      final nz = r + half * (ix - iy) / iz * mx * my;
      final error = (nx - mx).abs() + (ny - my).abs() + (nz - mz).abs();
      mx = nx;
      my = ny;
      mz = nz;
      if (error < 1e-10) break;
    }
    rates.set(2 * mx - p, 2 * my - q, 2 * mz - r);
    final a = mx * half, b = my * half, c = mz * half;
    final oldX = x, oldY = y, oldZ = z;
    x += w * a + oldY * c - oldZ * b;
    y += w * b + oldZ * a - oldX * c;
    z += w * c + oldX * b - oldY * a;
    w -= oldX * a + oldY * b + oldZ * c;
    _frame();
    impact *= 1 - 4 * _dt;
  }

  // J M^-1 J^T includes the moment arm. Reuse I^-1 (r cross n)
  // when applying the impulse, including for sliding friction.
  double _inverseMass(_Vec arm, _Vec direction) {
    _moment.cross(arm, direction);
    _local.set(
      _moment.dot(right) / ix,
      _moment.dot(up) / iy,
      _moment.dot(back) / iz,
    );
    return 1 / Car.mass +
        _local.x * _local.x * ix +
        _local.y * _local.y * iy +
        _local.z * _local.z * iz;
  }

  void _impulse(_Vec direction, double amount) {
    velocity.add(direction, amount / Car.mass);
    rates.add(_local, amount);
    world(omega, rates.x, rates.y, rates.z);
  }

  void _prepare(_Contact patch) {
    speedAt(_speed, patch.arm);
    final closing = -_speed.dot(patch.normal);
    if (closing > 0.25) impact = math.max(impact, closing);
    patch.bounce = closing > 3 ? 0.08 * closing : 0;
    patch.push = 0;
  }

  void _resolve(_Contact patch) {
    speedAt(_speed, patch.arm);
    final change =
        (patch.bounce - _speed.dot(patch.normal)) /
        (_inverseMass(patch.arm, patch.normal) + patch.give);
    // Allow a later iteration to undo an excessive earlier impulse, but
    // never pull a separating car back into the obstacle.
    final delta = math.max(change, -patch.push);
    _impulse(patch.normal, delta);
    patch.push += delta;
  }

  void _friction(_Contact patch, double coefficient) {
    if (patch.push <= 0) return;
    speedAt(_tangent, patch.arm);
    _tangent.add(patch.normal, -_tangent.dot(patch.normal));
    final slide = _tangent.length;
    if (slide < 1e-8) return;
    _tangent.normalize();
    _impulse(
      _tangent,
      -math.min(
        coefficient * patch.push,
        slide / (_inverseMass(patch.arm, _tangent) + patch.give),
      ),
    );
  }

  void collideWith(
    V3 point,
    V3 normal,
    double depth,
    double friction,
    double give,
  ) {
    final patch = _patches.first..give = give;
    patch.normal.read(normal);
    if (depth < 0 || patch.normal.length < 1e-8) return;
    patch.normal.normalize();
    patch.arm.set(
      point.x - position.x,
      point.y - position.y,
      point.z - position.z,
    );
    // Correct penetration separately. Even a deep overlap cannot launch a car.
    position.add(patch.normal, depth);
    _prepare(patch);
    _resolve(patch);
    _friction(patch, friction);
    patch.give = 0;
  }

  void groundContacts(DrivableSurface surface) {
    // Belly/sill corners, then the narrower roof. Sample at deck height,
    // even upside down. Collect simultaneous contacts before correcting
    // penetration so a flat landing cannot pivot on just the first corner.
    var count = 0;
    _offset.set(0, 0, 0);
    for (var i = 0; i < 8; ++i) {
      final roof = i >= 4;
      final patch = _patches[count];
      world(
        patch.arm,
        (i.isEven ? 1 : -1) * (roof ? 0.64 : 0.87),
        roof ? 0.86 : -0.32,
        ((i & 2) == 0 ? -1 : 1) * (roof ? 1.08 : 2.08),
      );
      final hit = surface.sample(
        position.x + patch.arm.x,
        position.z + patch.arm.z,
        position.y,
      );
      final penetration = hit.height - position.y - patch.arm.y;
      if (penetration < -0.0005) continue;
      ++count;
      patch.normal.read(hit.normal);
      _prepare(patch);
      final depth = penetration * hit.normal.y - _offset.dot(patch.normal);
      if (depth > 0) _offset.add(patch.normal, depth);
    }
    if (count == 0) return;
    position.add(_offset, 1);
    for (var pass = 0; pass < 6; ++pass) {
      for (var i = 0; i < count; ++i) {
        _resolve(_patches[i]);
      }
    }
    for (var i = 0; i < count; ++i) {
      _friction(_patches[i], 0.57);
    }
  }
}

class _Contact {
  final arm = _Vec(), normal = _Vec();
  double push = 0, bounce = 0, give = 0;
}

/// Materialize immutable contract vectors on read. Frames without readers
/// (including multiple physics ticks per render) need no vector allocations.
class _LiveState extends CarState {
  _LiveState(this._body);

  final _Body _body;

  @override
  V3 get position => _body.position.snapshot();
  @override
  set position(V3 value) => _body.position.read(value);

  @override
  V3 get velocity => _body.velocity.snapshot();
  @override
  set velocity(V3 value) => _body.velocity.read(value);

  @override
  V3 get acceleration => _body.acceleration.snapshot();
  @override
  set acceleration(V3 value) => _body.acceleration.read(value);

  @override
  V3 get angularVelocity => _body.omega.snapshot();
  @override
  set angularVelocity(V3 value) {
    _body.omega.read(value);
    _body.rates.set(
      _body.omega.dot(_body.right),
      _body.omega.dot(_body.up),
      _body.omega.dot(_body.back),
    );
  }
}
