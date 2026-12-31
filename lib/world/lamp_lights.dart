import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';
import '../core/lamps.dart';

/// Makes lamps light what is under them.
///
/// Streets and the bridge: a few spot lights of the engine, moved to whichever
/// lamps matter most ([LampPick]). They light everything they reach, the car
/// too, and at night the shaders with lamps are in use anyway for the
/// headlamps.
///
/// Tunnels: far too many lamps for that, but all alike and in two straight
/// rows, so the road and the lining work them out by themselves in the shader,
/// all of them at once. Only the car needs lights of its own there; they stop
/// short of the road, which has the same light already.
class LampLights {
  LampLights(
    this._tunnels, {
    required this.pavement,
    required this.street,
    required this.lining,
  }) {
    for (var i = 0; i < _most + _over; i++) {
      final light = SpotLight(radius: i < _most ? .16 : .3);
      _lights.add(light);
      _nodes.add(
        Node(name: 'Lamp')
          ..visible = false
          ..addComponent(SpotLightComponent(light)),
      );
      node.add(_nodes.last);
    }
  }

  static const _most = 12, _over = 6;

  final node = Node(name: 'Lamps');
  final field = LampField();
  final List<TunnelLamps> _tunnels;
  final FmatMaterial pavement, street, lining;
  late final roads = [pavement, street];
  final _lights = <SpotLight>[], _nodes = <Node>[];
  var _pick = LampPick(_most);
  TunnelLamps? _tunnel;
  double _power = -1, _close = -1;

  /// How many street lamps light the road at once; with none, tunnels go
  /// without the light of theirs too, and lamps only glow.
  int most = _most;

  /// For measuring: how far they shine, as a share of what is meant.
  double spread = 1;

  /// Lamps that shine now, for tests and measuring.
  int shining = 0;

  /// The colour the lamps of tunnels, streets and the bridge glow in.
  static final _white = vm.Vector3(1, .905, .736),
      _amber = vm.Vector3(1, .70, .34),
      _candle = vm.Vector3(1, .72, .40),
      _sodium = vm.Vector3(1, .60, .25);

  /// The street lamps of the highway itself, whose glass nothing else draws.
  /// They glow at every picture level, whether or not they light the road.
  Iterable<V3> posts(V3 eye) =>
      field.near(eye.x, eye.z, 320).where((l) => l.glows).map((l) => l.at);

  /// How deep [car], which is [s] along [road], is in a tunnel: 0 up to [near]
  /// metres past the mouth, 1 from [far] on.
  double within(V3 car, RoadModel road, double s, double near, double far) {
    if (most == 0) return 0;
    for (final t in _tunnels) {
      if (t.depth(s) > 0 && (car.y - road.at(s).position.y).abs() < 5) {
        return TunnelLamps.ease((t.depth(s) - near) / (far - near));
      }
    }
    return 0;
  }

  /// [s] and [car] are where the car is along [road] and in the world.
  void update({
    required V3 eye,
    required V3 ahead,
    required V3 origin,
    required RoadModel road,
    required double s,
    required V3 car,
    required double night,
    double wetness = 0,
    bool inside = false,
    bool off = false,
  }) {
    shining = 0;
    _line(s, night, within(car, road, s, 4, 60));
    if (most == 0 || off) {
      for (final node in _nodes) {
        node.visible = false;
      }
      _streaks(eye, ahead, origin, 0);
      return;
    }
    if (_pick.most != most) _pick = LampPick(math.min(most, _most));
    final dusk = TunnelLamps.ease((night - .1) / .5);
    if (dusk > 0) {
      _pick.choose(field.near(eye.x, eye.z, LampPick.reach), eye, ahead);
    } else {
      _pick.clear();
    }
    for (var i = 0; i < _most; i++) {
      var level = i < _pick.length ? _pick.level(i) * dusk : 0.0;
      // The lights know nothing of the roof over the driver. Lamps shine in
      // through the windscreen until they pass overhead.
      if (inside && level > 0) level *= _throughGlass(_pick[i].at - car, ahead);
      if (!_shine(i, level)) continue;
      final lamp = _pick[i], light = _lights[i];
      switch (lamp.kind) {
        case LampKind.post:
          light
            ..color = _amber
            ..intensity = 310 * level
            ..range = 17.6
            ..innerConeAngle = .8
            ..outerConeAngle = 1.24;
        case LampKind.lantern:
          light
            ..color = _candle
            ..intensity = 38 * level
            ..range = 14
            ..innerConeAngle = .9
            ..outerConeAngle = 1.45;
        case LampKind.bridge:
          light
            ..color = _sodium
            ..intensity = 350 * level
            ..range = 21
            ..innerConeAngle = .8
            ..outerConeAngle = 1.26;
      }
      light
        ..direction = _down
        ..range = light.range * spread;
      _place(i, lamp.at, origin);
    }
    _overCar(road, s, car, origin, night);
    _streaks(eye, ahead, origin, dusk * math.min(1, wetness * 2.5));
  }

  final _wet = [for (var i = 0; i < 2; i++) vm.Matrix4.zero()];
  bool _streaked = false;

  /// Only lamps ahead on this street show in the road.
  final _mirrored = LampPick(8, behind: 5, beside: 1.8);

  /// A wet road shows a long streak of every lamp down the street, from far
  /// beyond what each lights. Engine lights that reach so far cost 6 ms, so
  /// the shaders of the road draw these from a list.
  void _streaks(V3 eye, V3 ahead, V3 origin, double strength) {
    _mirrored.clear();
    if (strength > 0) {
      _mirrored.choose(field.near(eye.x, eye.z, LampPick.reach), eye, ahead);
    }
    final on = _mirrored.length > 0;
    if (!on && !_streaked) return;
    _streaked = on;
    final glow = !on || _mirrored[0].kind != LampKind.bridge ? _amber : _sodium;
    for (final m in _wet) {
      m.setZero();
    }
    for (var i = 0; on && i < _mirrored.length; i++) {
      final at = _mirrored[i].at - origin, k = i % 4 * 4;
      final power = switch (_mirrored[i].kind) {
        LampKind.post => 310.0,
        LampKind.lantern => 38.0,
        LampKind.bridge => 350.0,
      };
      _wet[i ~/ 4].storage
        ..[k] = at.x
        ..[k + 1] = at.y
        ..[k + 2] = at.z
        ..[k + 3] = power * _mirrored.level(i);
    }
    for (final road in roads) {
      final p = road.parameters;
      p.setVec4(
        'streak',
        vm.Vector4(glow.x, glow.y, glow.z, on ? strength : 0),
      );
      if (!on) continue;
      p
        ..setMat4('lamps_a', _wet[0])
        ..setMat4('lamps_b', _wet[1]);
    }
  }

  static double _throughGlass(V3 lamp, V3 ahead) {
    final flat = math.sqrt(ahead.x * ahead.x + ahead.z * ahead.z);
    final on = (lamp.x * ahead.x + lamp.z * ahead.z) / math.max(1e-6, flat);
    return .22 + .78 * TunnelLamps.ease((on - 3) / 13);
  }

  static final _down = vm.Vector3(0, -1, 0);

  bool _shine(int i, double level) {
    final on = level > .004;
    _nodes[i].visible = on;
    if (on) shining++;
    return on;
  }

  void _place(int i, V3 at, V3 origin) => _nodes[i].position = vm.Vector3(
    at.x - origin.x,
    at.y - origin.y,
    at.z - origin.z,
  );

  /// The lamps right above the car in a tunnel.
  void _overCar(RoadModel road, double s, V3 car, V3 origin, double night) {
    var used = _most;
    final tunnel = _tunnel;
    if (tunnel != null && tunnel.depth(s) > -12) {
      final here = road.at(s);
      for (final at in tunnel.rows(s - _near, s + _near)) {
        final level = TunnelLamps.ease(1.6 * (1 - (at - s).abs() / _near));
        final p = road.at(at);
        for (final side in const [-1, 1]) {
          if (used == _nodes.length) break;
          if (!_shine(used, level)) continue;
          final x = tunnel.centre + side * tunnel.aside;
          final bulb =
              p.position +
              p.right * x +
              V3(0, tunnel.high - math.tan(p.bank) * x, 0);
          // Aimed at the car, so that the wall beside it is not lit twice.
          final to =
              car + here.forward * ((at - s) * .5) + const V3(0, .9, 0) - bulb;
          _lights[used]
            ..color = _white
            ..intensity = 5.2 * tunnel.high * tunnel.high * level * dim(night)
            ..range = tunnel.high + .85
            ..innerConeAngle = .25
            ..outerConeAngle = .62
            ..direction = vm.Vector3(to.x, to.y, to.z);
          _place(used, bulb, origin);
          used++;
        }
      }
    }
    for (; used < _nodes.length; used++) {
      _nodes[used].visible = false;
    }
  }

  static const _near = 8.9;

  /// The picture is exposed for the dark at night.
  static double dim(double night) => 1 - .5 * night;

  /// Tells the road and the lining about the tunnel nearby.
  void _line(double s, double night, double deep) {
    TunnelLamps? near;
    for (final t in _tunnels) {
      if (near == null || t.depth(s) > near.depth(s)) near = t;
    }
    if (near == null) return;
    // Eyes used to daylight see little in there until they are inside.
    final power = most == 0
        ? 0.0
        : 19.0 * near.power * dim(night) * (1 - .4 * (1 - night) * (1 - deep));
    // The road's pattern repeats every 4096 m, and so would its tunnel.
    final close = most == 0
        ? 0.0
        : ((near.depth(s) + 700) / 200).clamp(0.0, 1.0);
    if (near == _tunnel &&
        (power - _power).abs() < .05 &&
        (close - _close).abs() < .01 &&
        (close == _close || close > 0 && close < 1)) {
      return;
    }
    _tunnel = near;
    _power = power;
    _close = close;
    final length = near.end - near.start;
    pavement.parameters
      ..setVec4(
        'bore',
        vm.Vector4(near.start % 4096, length, power * close, close),
      )
      ..setVec4(
        'rows',
        vm.Vector4(
          near.aside,
          near.high,
          near.centre,
          near.north?.$2 ?? near.centre,
        ),
      )
      // Far off if it has a bore of its own that no road runs through.
      ..setFloat('mouth', near.north == null ? 1e6 : near.north!.$1 % 4096);
    lining.parameters
      ..setVec4('bore', vm.Vector4(length, power, 0, 0))
      ..setVec4('rows', vm.Vector4(near.aside, near.high, 0, 0));
  }
}
