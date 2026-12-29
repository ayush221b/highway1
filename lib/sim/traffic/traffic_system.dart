import 'dart:collection';
import 'dart:math' as math;

import '../../core/contracts.dart';
import '../../core/drive_surface.dart';
import '../../core/road_line.dart';

part 'driver.dart';

/// Traffic on one road. Positions and speeds use metres and seconds.
///
/// The list is live. Its cars belong to a fixed pool, so an id is stable for
/// the duration of a drive past the player and can be reused out of sight.
class TrafficSystem {
  /// With [southbound] all cars go that way. [share] thins them out where the
  /// road is shared with a system for the other direction.
  TrafficSystem(this._road, {int seed = 0, bool? southbound, this.share})
    : _only = southbound,
      _random = math.Random(seed) {
    for (var i = 0; i < _capacity; i++) {
      _free.add(_Driver(i, _random));
    }
  }

  static const _capacity = 48;
  static const _radius = 1600.0;
  static const _visible = 700.0;

  final RoadModel _road;
  final bool? _only;
  final double Function(double s)? share;
  final math.Random _random;
  final _active = <_Driver>[];
  final _free = <_Driver>[];
  late final _cars = UnmodifiableListView<TrafficCar>(_active);

  List<TrafficCar> get cars => _cars;

  /// Optional signal stop query: returns distance in metres to a red/yellow
  /// stop line ahead along [heading], or `null` when clear/green.
  double? Function(V3 position, double heading, double speed)? stopLineAhead;

  double _density = 0.6;
  double get density => _density;
  set density(double value) => _density = value.clamp(0.0, 1.0);

  double _lastSample = double.negativeInfinity;
  double _population = 0;
  int _south = 0;
  bool _started = false;

  /// Reset the scene immediately, leaving the player's starting space clear.
  void teleport(double s) {
    _free.addAll(_active);
    _active.clear();
    _south = 0;
    _started = true;
    _lastSample = double.negativeInfinity;
    final here = _at(s);
    _populate(here, _target(here.s), reset: true);
  }

  void hit(int id, V3 impulse, {V3 arm = V3.zero}) {
    for (final car in _active) {
      if (car.id == id) {
        car.hit(impulse, arm);
        return;
      }
    }
  }

  void update(double dt, CarState player, double playerS) {
    if (!_started) teleport(playerS);
    if (dt <= 0 || !dt.isFinite) return;
    final here = _at(playerS);
    final offset = (player.position - here.position).dot(here.right);
    final speed = player.velocity.dot(here.forward);
    final target = _target(here.s);

    // Bound travel per step even when the game misses several frames.
    while (dt > 0) {
      final step = math.min(dt, 0.1);
      for (final car in _active) {
        car.drive(
          step,
          _road,
          _active,
          here.s,
          offset,
          speed,
          stopLineAhead: stopLineAhead,
        );
      }
      dt -= step;
    }

    for (var i = _active.length - 1; i >= 0; i--) {
      final car = _active[i];
      final distance = (car.s - here.s).abs();
      if ((distance > _radius || car.exiting || _active.length > target) &&
          _distant(here, car.point)) {
        if (car.southbound) _south--;
        _free.add(_active.removeAt(i));
      }
    }
    _populate(here, target, playerSpeed: speed);
  }

  RoadPoint _at(double s) => _road.at(s.clamp(0.0, _road.length));

  // Sample the neighbourhood so a town approaches gradually on either side.
  int _target(double s) {
    if ((s - _lastSample).abs() >= 50) {
      _lastSample = s;
      var towns = 0;
      for (var i = -6; i <= 6; i++) {
        if (_at(s + i * 200).kind == RoadKind.town) towns++;
      }
      _population =
          _capacity * (0.5 + 0.5 * towns / 13) * (share?.call(s) ?? 1);
    }
    return (_population * _density).round();
  }

  // Along-road distance alone is misleading on a hairpin. Leave room for
  // the lateral offset of both cars when testing their centre line points.
  bool _distant(RoadPoint here, RoadPoint there) =>
      (here.s - there.s).abs() > _visible &&
      (here.position - there.position).length > _visible + 25;

  void _populate(
    RoadPoint here,
    int target, {
    bool reset = false,
    double playerSpeed = 0,
  }) {
    // Bound unsuccessful searches on short roads and in dense queues.
    var attempts = reset ? target * 10 : 12;
    while (_active.length < target && attempts-- > 0) {
      final south = _only ?? _south * 2 <= _active.length;
      final relativeSpeed =
          (_only ?? south || here.divided ? 1 : -1) * here.speedLimit -
          playerSpeed;
      // Prefer the side cars will enter from, but keep the other side
      // available near the ends of the road and on divided sections.
      final ahead = reset || relativeSpeed.abs() < 3 || _random.nextInt(5) == 0
          ? _random.nextBool()
          : relativeSpeed < 0;
      final distance = reset
          ? 45 + _random.nextDouble() * (_radius - 45)
          : 760 + _random.nextDouble() * 790;
      final s = here.s + (ahead ? distance : -distance);
      if (s < 0 || s > _road.length) continue;
      final p = _road.at(s);
      if (!reset && !_distant(here, p)) continue;
      final southbound =
          _only ??
          (p.divided || p.lanesNorth == 0 || (south && p.lanesSouth > 0));
      final count = _lanes(p, southbound);
      if (count == 0 || !_space(s, southbound)) continue;

      final car = _free.last;
      car.start(_road, p, southbound, _random.nextInt(count), _random);
      if (car.exiting && !reset) continue;
      _active.add(_free.removeLast());
      if (southbound) _south++;
    }
  }

  bool _space(double s, bool southbound) {
    for (final car in _active) {
      if (car.southbound == southbound && (car.s - s).abs() < 36) {
        return false;
      }
    }
    return true;
  }
}

int _lanes(RoadPoint p, bool south) =>
    south ? p.lanesSouth : (p.divided ? 0 : p.lanesNorth);
