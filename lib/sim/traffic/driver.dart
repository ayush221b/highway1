part of 'traffic_system.dart';

class _Driver extends TrafficCar {
  _Driver(int id, math.Random random)
    : super(
        id,
        random.nextInt(4),
        random.nextInt(8),
        4.2 + random.nextDouble() * 0.7,
      );

  // Lane zero is next to the centre line in either direction. All gaps and
  // speeds below are measured in the driver's direction of travel.
  late RoadPoint point;
  double get s => point.s;
  double get _direction => southbound ? 1 : -1;
  int _lane = 0, _to = 0;
  double _progress = 0, _cooldown = 0;
  double _phase = 0, _pace = 0, _headway = 0, _lateral = 0;

  static const _acceleration = 1.6;
  static const _deceleration = 2.0;
  static const _changeTime = 3.6;
  static const _shoulder = -1;
  double _crashBrake = 0;

  /// Seconds stood at the end of a lane. Someone who has waited a while takes
  /// a smaller gap between other cars, though never in front of the player.
  double _waited = 0;
  bool get _damaged => _crashBrake > 0;

  // Preview a braking curve and the available lanes every few metres.
  double _previewS = 0, _limitSquared = 0, _limitAt = 0;
  double _laneEnd = double.infinity;
  int _through = 0;
  bool exiting = false;

  void start(
    RoadModel road,
    RoadPoint p,
    bool south,
    int lane,
    math.Random random,
  ) {
    point = p;
    southbound = south;
    _lane = _to = lane;
    _progress = _crashBrake = _waited = 0;
    _slide = drift = V3.zero;
    _yaw = _yawRate = 0;
    _cooldown = 2 + random.nextDouble() * 6;
    _phase = random.nextDouble() * 2 * math.pi;
    _pace = 0.89 + random.nextDouble() * 0.2;
    _headway = 1.2 + random.nextDouble() * 0.8;
    _lateral = (0.18 + random.nextDouble() * 0.09) * 9.81;
    _preview(road);
    speed = math.min(_cap, math.sqrt(_localLimit(p)));
    braking = false;
    _place();
  }

  static const _mass = 1600.0, _inertia = 2600.0;

  /// How far the car has been knocked from its place in the lane, and turned.
  V3 _slide = V3.zero;
  double _yaw = 0, _yawRate = 0;

  void hit(V3 impulse, V3 arm) {
    final change = impulse * (1 / _mass);
    final f = V3(math.sin(heading), 0, -math.cos(heading));
    // Along its own way it simply speeds up or slows down; the rest slides.
    final along = math.max(-speed, change.dot(f));
    speed += along;
    drift += change - f * along;
    _yawRate = (_yawRate + (arm.x * impulse.z - arm.z * impulse.x) / _inertia)
        .clamp(-4.0, 4.0);
    if (change.length < .8) return;
    _crashBrake = (2.5 + change.length).clamp(2.5, 7.0);
    braking = true;
  }

  /// Tyres dragging sideways stop a slide at about 0.7 g.
  void _skid(double dt) {
    final v = drift.length;
    if (v > 0) {
      _slide += drift * dt;
      drift = v <= 7 * dt ? V3.zero : drift * (1 - 7 * dt / v);
    }
    if (_yawRate != 0) {
      _yaw += _yawRate * dt;
      final less = 5 * dt;
      _yawRate = _yawRate.abs() <= less ? 0 : _yawRate - less * _yawRate.sign;
    }
    // Whoever can drive on straightens up and finds the lane again.
    if (speed > 1.5 && drift.length < .5) {
      final ease = math.exp(-dt * math.min(speed, 8) * .12);
      _slide *= ease;
      _yaw *= ease;
    }
  }

  double _localLimit(RoadPoint p) {
    final free = _pace * p.speedLimit;
    return math.min(free * free, _lateral / p.curvature.abs());
  }

  // v² <= target² + 2 * deceleration * distance. Store the most restrictive
  // point so braking remains continuous between scans.
  void _preview(RoadModel road) {
    _previewS = s;
    _limitSquared = _localLimit(point);
    _limitAt = 0;
    _through = _lanes(point, southbound);
    _laneEnd = double.infinity;
    exiting = false;
    final horizon = math.max(160.0, _limitSquared / (2 * _deceleration) + 24);
    for (var d = 4.0; d <= horizon; d += 4) {
      final next = s + d * _direction;
      final p = next < 0 || next > road.length ? null : road.at(next);
      final count = p == null ? 0 : _lanes(p, southbound);
      _through = math.min(_through, count);
      final shoulderMoves =
          _to == _shoulder && count != _lanes(point, southbound);
      if ((count <= math.max(_lane, _to) || shoulderMoves) &&
          _laneEnd.isInfinite) {
        _laneEnd = d - 4;
      }
      if (p == null || count == 0) {
        exiting = true;
        break;
      }
      final limit = _localLimit(p);
      final at = math.max(0.0, d - 10);
      if (limit + 2 * _deceleration * at <
          _limitSquared + 2 * _deceleration * _limitAt) {
        _limitSquared = limit;
        _limitAt = at;
      }
    }
  }

  double get _travel => (s - _previewS).abs();
  double get _cap => math.sqrt(
    _limitSquared + 2 * _deceleration * math.max(0.0, _limitAt - _travel),
  );

  // Reserve both lanes for the entire manoeuvre, including the gap behind.
  bool _occupies(int lane) {
    if (_lane == lane || _to == lane) return true;
    // A narrow shoulder leaves part of the stopped car in the outside lane.
    return _lane == _shoulder && _centre(_shoulder) - _centre(lane) < 2.25;
  }

  bool _clear(
    int lane,
    List<_Driver> traffic,
    double playerGap,
    double playerOffset,
    double playerSpeed,
  ) {
    if (_inLane(lane, playerOffset)) {
      final approach = playerGap > 0
          ? speed - playerSpeed
          : playerSpeed - speed;
      final follower = playerGap > 0 ? speed : playerSpeed;
      if (playerGap.abs() <
          10 +
              math.max(0, follower) * 1.2 +
              math.max(0, approach) * _changeTime) {
        return false;
      }
    }
    for (final other in traffic) {
      if (other == this ||
          other.southbound != southbound ||
          !other._occupies(lane)) {
        continue;
      }
      final gap = (other.s - s) * _direction;
      final follower = gap > 0 ? this : other;
      final closing = gap > 0 ? speed - other.speed : other.speed - speed;
      final wanted =
          10 + follower.speed * 1.2 + math.max(0.0, closing) * _changeTime;
      if (gap.abs() < wanted * (_waited > 4 ? .45 : 1)) {
        return false;
      }
    }
    return true;
  }

  double _centre(int lane) => lane == _shoulder
      ? _lanes(point, southbound) * point.laneWidth + point.shoulder / 2
      : (lane + 0.5) * point.laneWidth;

  bool _inLane(int lane, double offset) =>
      (offset * _direction - _centre(lane)).abs() < 2.25;

  void drive(
    double dt,
    RoadModel road,
    List<_Driver> traffic,
    double playerS,
    double playerOffset,
    double playerSpeed, {
    double? Function(V3 position, double heading, double speed)? stopLineAhead,
  }) {
    if (_travel >= 8) _preview(road);
    _cooldown -= dt;
    _waited = speed < 1.5 && _lane >= _through ? _waited + dt : 0;
    final playerGap = (playerS - s) * _direction;
    final behindPlayer =
        playerGap >= 0 &&
        (_inLane(_lane, playerOffset) || _inLane(_to, playerOffset));
    var gap = _laneEnd - _travel - length / 2;
    var leadSpeed = 0.0;
    if (stopLineAhead != null) {
      final stopDist = stopLineAhead(position, heading, speed);
      if (stopDist != null) {
        final space = stopDist - length / 2 - 0.6;
        if (space < gap) {
          gap = space;
          leadSpeed = 0.0;
        }
      }
    }
    if (behindPlayer) {
      final space = playerGap - length / 2 - 2.7;
      if (space < gap) {
        gap = space;
        leadSpeed = math.max(0.0, playerSpeed * _direction);
      }
    }
    for (final other in traffic) {
      if (other == this || other.southbound != southbound) continue;
      final distance = (other.s - s) * _direction;
      if (distance <= 0 || distance > gap + 5) continue;
      if (!other._occupies(_lane) && !other._occupies(_to)) continue;
      final space = distance - (length + other.length) / 2;
      if (space < gap) {
        gap = space;
        leadSpeed = other.speed;
      }
    }

    if (_lane == _to && _lane != _shoulder) {
      final next = _nextLane(gap, leadSpeed, behindPlayer && playerGap < 100);
      if (_lane != next &&
          _clear(
            next,
            traffic,
            playerGap,
            playerOffset,
            playerSpeed * _direction,
          )) {
        _to = next;
        if (_damaged) _preview(road);
      }
    }
    // A player can accelerate into the reserved gap during the manoeuvre.
    // Return smoothly while there is still room in the original lane.
    if (_lane != _to &&
        _progress < .5 &&
        _inLane(_to, playerOffset) &&
        !_clear(
          _to,
          traffic,
          playerGap,
          playerOffset,
          playerSpeed * _direction,
        )) {
      final original = _lane;
      _lane = _to;
      _to = original;
      _progress = 1 - _progress;
    }
    _follow(dt, road, gap, leadSpeed);
    _skid(dt);
    if (_lane != _to) {
      _progress += dt / _changeTime;
      if (_progress >= 1) {
        _lane = _to;
        _progress = 0;
        _cooldown = 6;
        _preview(road);
      }
    }
    _place();
  }

  int _nextLane(double gap, double leadSpeed, bool followingPlayer) {
    final count = _lanes(point, southbound);
    // Aim for the current shoulder, even when a lane ends up ahead.
    if (_damaged) return _lane + 1 == count ? _shoulder : _lane + 1;
    if (_lane >= _through && _lane > 0) return _lane - 1;
    if (_cooldown > 0 || speed <= 4 || count < 2 || followingPlayer) {
      return _lane;
    }
    // Pass slower traffic on the left and return right when clear.
    if (_lane > 0 && gap < 12 + speed * 2.5 && leadSpeed < speed + 1) {
      return _lane - 1;
    }
    return _lane + 1 < _through ? _lane + 1 : _lane;
  }

  void _follow(double dt, RoadModel road, double gap, double leadSpeed) {
    // Intelligent Driver Model: free acceleration minus the squared ratio
    // of desired to actual bumper gap, including relative closing speed.
    final desired = math.max(0.1, _pace * point.speedLimit);
    final ratio = speed / desired;
    final dynamicGap =
        speed * _headway +
        speed *
            (speed - leadSpeed) /
            (2 * math.sqrt(_acceleration * _deceleration));
    final interaction = (2.4 + math.max(0.0, dynamicGap)) / math.max(0.1, gap);
    var accel =
        _acceleration *
        (1 - ratio * ratio * ratio * ratio - interaction * interaction);
    if (_damaged) {
      // Coast at walking speed while pulling over, unless a closer obstacle
      // requires a full stop. Finish braking once clear of the lane.
      final crawl = _lane == _shoulder ? 0.0 : 2.0;
      final brake = ((speed - crawl) / dt).clamp(0.0, _crashBrake);
      accel = math.min(accel, -brake);
    }
    final oldSpeed = speed;
    speed = (speed + math.max(-8.0, accel) * dt).clamp(0.0, _cap);

    // A late cut-in or an abruptly stopped player can exceed IDM's braking
    // authority. Never integrate through the last half metre of clearance.
    final advance = math.min(speed * dt, math.max(0.0, gap - 0.5));
    if (advance < speed * dt) speed = 0;
    if (advance > 0) {
      final p = road.at((s + advance * _direction).clamp(0.0, road.length));
      final count = _lanes(p, southbound);
      if (count == 0 || count <= math.max(_lane, _to)) {
        speed = 0;
        _preview(road);
      } else {
        point = p;
        speed = math.min(speed, math.sqrt(_localLimit(p)));
      }
    }
    braking = _damaged || speed < 0.3 || speed < oldSpeed - 0.5 * dt;
  }

  void _place() {
    final t = _progress;
    final shift = _centre(_to) - _centre(_lane);
    final wander = _damaged ? 0.0 : 0.1 * math.sin(_phase + s * 0.037);
    final lane =
        _direction * (_centre(_lane) + shift * t * t * (3 - 2 * t) + wander);
    final right = point.right;
    final p = point.position;
    // Rails and kerbs hold it to the pavement.
    final knocked = _slide.dot(right), ahead = _slide.dot(point.forward);
    final offset = knocked == 0
        ? lane
        : (lane + knocked).clamp(
            point.leftLanes - point.shoulder + 1,
            point.rightLanes + point.shoulder - 1,
          );
    // Only a road shared by both directions has a crown.
    final flat = point.divided || point.northbound;
    position = V3(
      p.x + offset * right.x + ahead * point.forward.x,
      ahead * point.grade +
          (flat
              ? p.y - offset * math.tan(point.bank)
              : DriveSurface.heightAcross(point, offset)),
      p.z + offset * right.z + ahead * point.forward.z,
    );
    final lateralSpeed = shift * 6 * t * (1 - t) / _changeTime;
    heading =
        point.heading +
        (southbound ? 0 : math.pi) +
        math.atan2(lateralSpeed, math.max(speed, 4.0)) +
        _yaw;
    pitch = math.atan(point.grade) * _direction;
    final crown = flat ? 0.0 : point.crownSlope * offset.sign;
    roll = (point.bank + crown) * _direction;
    steer = math.atan(2.7 * point.curvature * _direction);
  }
}
