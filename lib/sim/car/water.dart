part of 'car.dart';

/// What water does to the car. It drags on the wheels and the body, lifts the
/// car once it stands above the sills, finds its way in, stops the engine and
/// takes the car down, nose first.
class _Hull {
  /// The floor of the body and the engine's air intake, metres above the
  /// centre of mass, and the tyres' contact below it.
  static const _floor = -.30, _intake = .14, _tyres = -Car.comHeight;
  static const _rho = 1025.0;

  // Columns of body standing in the water: right, back, height.
  static const _columns = [
    (-.62, -1.75, .62), (.62, -1.75, .62), (-.62, -.60, 1.05), //
    (.62, -.60, 1.05), (-.62, .60, 1.05), (.62, .60, 1.05),
    (-.62, 1.75, .62), (.62, 1.75, .62),
  ];
  static const _area = .80;

  /// Wheel arches and the engine bay let water through: the lowest part of
  /// the body only pushes half of it aside.
  static const _open = .35;

  double choke = 0, wade = 0;
  double _front = 0, _rear = 0, _time = 0;
  bool _near = false;
  double get flooded => (_front + _rear) / 2;

  /// Water at the exhaust, or worse. The driver hears it and can still turn
  /// back.
  bool get coughing => choke < 1 && (choke > .04 || wade > .44);

  /// What is left of the engine: it coughs before it stops.
  double get breath => choke >= 1
      ? 0
      : coughing && math.sin(_time * 21) + math.sin(_time * 13.7) > .8 - choke
      ? .15
      : 1;

  void reset() {
    choke = wade = _front = _rear = 0;
    _near = false;
  }

  /// Once a frame: is there any water in reach?
  void look(WaterBody? water, _Body body) {
    final p = body.position;
    final top = water?.waterAt(p.x, p.z);
    _near = top != null && p.y - 2.6 + math.min(0, body.velocity.y) * .1 < top;
    if (!_near) wade = 0;
  }

  final _arm = _Vec(), _speed = _Vec(), _push = _Vec();

  void push(WaterBody? water, _Body body, List<_Wheel> wheels) {
    if (!_near || water == null) {
      _dry();
      return;
    }
    _time += _dt;
    final p = body.position;
    final here = water.waterAt(p.x, p.z);
    if (here == null) {
      _dry();
      return;
    }
    wade = math.max(0, here - p.y - _tyres * body.up.y);
    var lift = 0.0, nose = 0.0, tail = 0.0, east = 0.0, south = 0.0;
    for (final (right, back, tall) in _columns) {
      body.world(_arm, right, _floor, back);
      final x = p.x + _arm.x, z = p.z + _arm.z;
      final top = water.waterAt(x, z);
      if (top == null) continue;
      // A car on its roof stands in the water the other way up.
      final low = body.up.y >= 0 ? _arm.y : _arm.y + tall * body.up.y;
      final under = (top - p.y - low).clamp(0.0, tall);
      if (under <= 0) continue;
      if (back < 0) {
        nose = math.max(nose, under);
      } else {
        tail = math.max(tail, under);
      }
      final aside = under < _open ? under * .5 : under - _open * .5;
      final along = (back + 1.75) / 3.5;
      final full = _front + (_rear - _front) * along;
      final up = _rho * _g * _area * aside * (1 - .93 * full);
      lift += up;
      _arm.y += under * .5;
      body.speedAt(_speed, _arm);
      // Water is hard to push aside flat on, and easier nose first. No push
      // may turn the car round within a tick.
      final a = _speed.dot(body.back), b = _speed.dot(body.right);
      final most = Car.mass / 8 / _dt * .5;
      _push.set(0, 0, 0);
      _push.add(
        body.back,
        -(a * (a.abs() * 34 * under / _area + 190 * under)).clamp(
          -most * a.abs(),
          most * a.abs(),
        ),
      );
      _push.add(
        body.right,
        -(b * (b.abs() * 240 * under + 320 * under)).clamp(
          -most * b.abs(),
          most * b.abs(),
        ),
      );
      final v = _speed.y;
      _push.y +=
          up -
          (v * (v.abs() * 480 + 900) * math.min(1, under / .3)).clamp(
            -most * v.abs(),
            most * v.abs(),
          );
      final force = _push.length;
      if (force > 0) {
        _push.normalize();
        body.apply(_arm, _push, force);
      }
      if (v < -3) body.impact = math.max(body.impact, math.min(9, -v * .5));
    }
    // A floating car slides down the face of a wave.
    if (lift > 0) {
      const d = 1.5;
      final e = water.waterAt(p.x + d, p.z), w = water.waterAt(p.x - d, p.z);
      final s = water.waterAt(p.x, p.z + d), n = water.waterAt(p.x, p.z - d);
      if (e != null && w != null) east = (e - w) / (2 * d);
      if (s != null && n != null) south = (s - n) / (2 * d);
      body.force
        ..x -= lift * east
        ..z -= lift * south;
    }
    for (final wheel in wheels) {
      body.world(_arm, wheel.x, _tyres, wheel.z);
      final top = water.waterAt(p.x + _arm.x, p.z + _arm.z);
      final deep = ((top ?? -1e9) - p.y - _arm.y).clamp(0.0, Car.radius * 2);
      if (deep <= 0) continue;
      body.speedAt(_speed, _arm);
      final a = _speed.dot(body.back);
      final most = Car.mass / 8 / _dt * .5;
      var force = -(a * a.abs() * 52 * deep).clamp(
        -most * a.abs(),
        most * a.abs(),
      );
      // Spinning wheels are poor paddles, but all a floating car has.
      if (!wheel.front && wheel.state.load < 400) {
        final paddle = wheel.state.spinRate * Car.radius + a;
        force -= (paddle * 38).clamp(-650.0, 650.0);
        wheel.state.spinRate -= paddle * .9 * _dt;
      }
      body.apply(_arm, body.back, force);
    }
    _fill(nose, tail);
    final deep = here - p.y - _intake * body.up.y;
    // Deep under, there is no air left to run on.
    final gone = deep > .3 ? 2.6 : 1.0;
    choke = choke >= 1
        ? 1
        : (choke + (deep > 0 ? _dt * gone / 3.8 : -_dt / 9)).clamp(0.0, 1.0);
  }

  /// Water comes in at the sills and doors, sooner at the heavier nose.
  void _fill(double nose, double tail) {
    double into(double now, double deep, double pace) => deep > .20
        ? now + pace * ((deep - .20) / .4).clamp(0.0, 1.0) * _dt
        : now - .09 * _dt;
    _front = into(_front, nose, .30).clamp(0.0, 1.0);
    _rear = into(_rear, tail, .19).clamp(0.0, 1.0);
  }

  void _dry() {
    wade = 0;
    if (choke < 1) choke = math.max(0, choke - _dt / 3);
    _front = math.max(0, _front - .22 * _dt);
    _rear = math.max(0, _rear - .22 * _dt);
  }
}
