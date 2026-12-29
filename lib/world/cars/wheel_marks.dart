import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import '../../sim/autopilot.dart';

/// What the wheels leave behind and throw up: tracks in the sand, dust, spray,
/// and foam on the water. Tracks stay until a wave reaches them.
class WheelMarks {
  WheelMarks() {
    node
      ..add(_treads.node)
      ..add(_foam.node)
      ..add(_dust.node)
      ..add(_spray.node);
  }

  final node = Node(name: 'Wheel marks');
  static const _most = 2400;
  static const _step = .36;

  final _treads = _Copies(_flat(), _treadPicture(), 'Tracks');
  final _foam = _Copies(_flat(), _foamPicture(), 'Foam');
  final _dust = _Copies(_upright(), _dustPicture(), 'Dust');
  final _spray = _Copies(_upright(), _dropPicture(), 'Spray');

  /// Instances are kept close to this place, so 32 bits are enough.
  V3 _home = V3.zero;

  // Tracks: where they are and how dark, in a ring.
  final _x = Float64List(_most), _z = Float64List(_most);
  final _y = Float32List(_most), _dark = Float32List(_most);
  int _next = 0, _washed = 0;
  final _last = List<V3?>.filled(4, null);

  final _bits = <_Bit>[];
  final _discs = <_Bit>[];
  final _random = math.Random(7);
  final _m = vm.Matrix4.zero();
  final _c = vm.Vector4.zero();
  double _age = 0, _sink = 0, _light = 1;
  final _owed = Float64List(8);

  /// How hard the car hit the water on this frame, 0..1.
  double splash = 0;
  bool _wet = false;

  double _between(double a, double b) => a + (b - a) * _random.nextDouble();

  /// Forgets everything, when the car is put somewhere else.
  void clear() {
    _treads.clear();
    _dark.fillRange(0, _most, 0);
    _last.fillRange(0, 4, null);
    _bits.clear();
    _discs.clear();
    _next = _washed = 0;
    _wet = false;
  }

  void update(
    double dt,
    CarState car,
    Iterable<V3> tyres, {
    required V3 origin,
    required V3 eye,
    required double night,
    required WaterBody water,
    required DrivableSurface ground,
  }) {
    splash = 0;
    _light = 1 - .88 * night.clamp(0.0, 1.0);
    if ((car.position - _home).length > 3000) {
      clear();
      _home = V3(car.position.x, 0, car.position.z);
    }
    node.position = vm.Vector3(_home.x - origin.x, 0, _home.z - origin.z);
    // Draw each kind once behind the loading cover: a first use while driving
    // would stop the picture while its shader is prepared.
    _age += 1;
    if (dt > 0) {
      var i = 0;
      for (final foot in tyres) {
        _wheel(i++, foot, dt, car, water, ground);
      }
      _afloat(dt, car, water);
      _washAway(water);
      _move(dt, water);
    }
    _draw(eye, _light);
  }

  void _wheel(
    int i,
    V3 foot,
    double dt,
    CarState car,
    WaterBody water,
    DrivableSurface ground,
  ) {
    final wheel = car.wheels[i];
    final top = water.waterAt(foot.x, foot.z) ?? -1e9;
    final deep = top - foot.y;
    final speed = car.velocity.length;
    final kind = wheel.surface;
    final sandy = kind == SurfaceKind.sand || kind == SurfaceKind.wetSand;
    final loose =
        sandy || kind == SurfaceKind.dirt || kind == SurfaceKind.gravel;
    // Wheels that spin or slide dig, whatever the speed.
    final slip = (wheel.slipRatio.abs() * 2.2 + wheel.slipAngle.abs() * 1.6)
        .clamp(0.0, 1.0);
    if (deep > .015) {
      _last[i] = null;
      _splashFrom(i, foot, dt, car, top, deep, speed);
      return;
    }
    if (!wheel.grounded || !loose) {
      _last[i] = null;
      return;
    }
    if (sandy) _press(i, foot, wheel, ground, slip);
    // Dry ground hangs in the air, damp sand comes up in clods.
    final dusty = kind == SurfaceKind.wetSand ? 0.0 : 1.0;
    final spin = (wheel.spinRate * .37 - car.speed).abs();
    _emit(i, dt, dusty * ((speed - 5) * .55 + slip * 13).clamp(0, 20), () {
      final side = i.isEven ? -1.0 : 1.0;
      _bits.add(
        _Bit(
          foot + V3(_between(-.1, .1), .12, _between(-.1, .1)),
          car.velocity * _between(.18, .42) +
              V3(side * _between(0, .7), _between(.4, 1.3), _between(-.4, .4)),
          life: _between(.8, 1.7),
          small: .25,
          large: _between(1.0, 2.2),
          strength: _between(.10, .20) * (.45 + .55 * slip),
          color: sandy ? 1 : 2,
          fall: -.25,
          slow: 1.7,
        ),
      );
    });
    _emit(
      i + 4,
      dt,
      sandy && i > 1 ? (slip * 46 + spin * 3).clamp(0, 60) : 0,
      () {
        final f = Autopilot.forwardOf(car) * -car.speed.sign;
        _bits.add(
          _Bit(
            foot + V3(0, .1, 0),
            car.velocity * .35 +
                f * _between(1.5, 3.5 + spin * .5) +
                V3(_between(-.7, .7), _between(1.2, 3.4), _between(-.7, .7)),
            life: _between(.35, .7),
            small: .07,
            large: .20,
            strength: .8,
            color: kind == SurfaceKind.wetSand ? 3 : 1,
            drops: true,
          ),
        );
      },
    );
  }

  void _emit(int slot, double dt, double perSecond, void Function() one) {
    _owed[slot] = math.min(6, _owed[slot] + perSecond * dt);
    while (_owed[slot] >= 1) {
      _owed[slot] -= 1;
      if (_bits.length < 420) one();
    }
  }

  /// One short piece of tyre track.
  void _press(
    int i,
    V3 foot,
    WheelState wheel,
    DrivableSurface ground,
    double slip,
  ) {
    final from = _last[i];
    if (from == null || (foot - from).length > 2.5) {
      _last[i] = foot;
      return;
    }
    final along = V3(foot.x - from.x, 0, foot.z - from.z), l = along.length;
    if (l < _step) return;
    _last[i] = foot;
    final x = (foot.x + from.x) / 2, z = (foot.z + from.z) / 2;
    final hit = ground.sample(x, z, foot.y);
    final f = along * (1 / l), n = hit.normal;
    final r = V3(-f.z, 0, f.x);
    final k = _next;
    _next = (_next + 1) % _most;
    _x[k] = x;
    _z[k] = z;
    _y[k] = hit.height;
    _dark[k] = (wheel.surface == SurfaceKind.wetSand ? .46 : .38) + slip * .2;
    final wide = .27 + slip * .16, long = l * 1.12;
    // Lie on the slope: heights fall off against the normal.
    final rise = -(f.x * n.x + f.z * n.z) / n.y;
    final tilt = -(r.x * n.x + r.z * n.z) / n.y;
    _m.setValues(
      r.x * wide,
      tilt * wide,
      r.z * wide,
      0, //
      0,
      1,
      0,
      0,
      f.x * long,
      rise * long,
      f.z * long,
      0,
      x - _home.x,
      hit.height + .022,
      z - _home.z,
      1,
    );
    _treads.set(
      k,
      _m,
      _c..setValues(.075 * _light, .056 * _light, .036 * _light, _dark[k]),
    );
  }

  /// The sea smooths out the tracks it runs over.
  void _washAway(WaterBody water) {
    final count = _treads.count;
    if (count == 0) return;
    for (var n = 0; n < 60; n++) {
      final k = _washed = (_washed + 1) % count;
      if (_dark[k] <= 0) continue;
      final top = water.waterAt(_x[k], _z[k]);
      if (top == null || top < _y[k] + .01) continue;
      _dark[k] = _dark[k] < .06 ? 0 : _dark[k] * .45;
      _treads.shade(
        k,
        _c..setValues(.075 * _light, .056 * _light, .036 * _light, _dark[k]),
      );
    }
  }

  void _splashFrom(
    int i,
    V3 foot,
    double dt,
    CarState car,
    double top,
    double deep,
    double speed,
  ) {
    final side = i.isEven ? -1.0 : 1.0;
    final right = Autopilot.rotate(car, V3(side, 0, 0));
    final v = car.speed.abs();
    final much = (deep / .16).clamp(0.0, 1.0) * (1 - (deep / 1.1).clamp(0, 1));
    final at = V3(foot.x, top, foot.z);
    // Two sheets of water off the front wheels, less from the back.
    _emit(i, dt, much * (v - 1.5).clamp(0, 22) * (i < 2 ? 5.2 : 2.6), () {
      final up = _between(.35, 1) * (1.1 + v * .20);
      _bits.add(
        _Bit(
          at + right * _between(.05, .3) + V3(0, .02, 0),
          car.velocity * _between(.45, .78) +
              right * (_between(.5, 1.2) * (.8 + v * .17)) +
              V3(_between(-.4, .4), up, _between(-.4, .4)),
          life: _between(.45, .55 + up * .13),
          small: .14 + v * .006,
          large: _between(.45, .85 + v * .025),
          strength: _between(.4, .8),
          color: 0,
          drops: _random.nextDouble() < .86,
          slow: .5,
        ),
      );
    });
    _emit(i + 4, dt, (.8 + v * 1.1).clamp(0, 9), () {
      if (_discs.length >= 130) return;
      _discs.add(
        _Bit(
          at + right * _between(0, .35),
          car.velocity * .06 + right * _between(.05, .35),
          life: _between(1.6, 3.4),
          small: .35,
          large: _between(1.1, 2.2),
          strength: _between(.35, .7) * (.35 + .65 * (v / 6).clamp(0, 1)),
          turn: _between(0, 6.28),
        ),
      );
    });
  }

  /// The body itself: the slap as it goes in, a collar of foam while it
  /// floats, and air coming up once it is under.
  void _afloat(double dt, CarState car, WaterBody water) {
    final p = car.position, top = water.waterAt(p.x, p.z);
    final wet = top != null && car.wade > .22;
    if (wet && !_wet) {
      final hit = math.max(car.velocity.length * .5, -car.velocity.y * 1.1);
      splash = ((hit - 1) / 9).clamp(0.0, 1.0);
      for (var n = 0; n < 16 + splash * 90; n++) {
        final a = _between(0, 2 * math.pi),
            out = V3(math.cos(a), 0, math.sin(a));
        final up = _between(.4, 1) * (1.4 + splash * 7.5);
        _bits.add(
          _Bit(
            V3(p.x, top, p.z) + out * _between(.8, 1.9),
            car.velocity * .3 +
                out * _between(.6, 1.6 + splash * 3.4) +
                V3(0, up, 0),
            life: _between(.6, .8 + up * .16),
            small: .2,
            large: _between(.6, 1.2 + splash * 1.3),
            strength: _between(.4, .85),
            color: 0,
            drops: n % 5 != 0,
            slow: .4,
          ),
        );
      }
    }
    _wet = wet || top != null && car.wade > .08 && _wet;
    if (!wet) return;
    _sink += dt * (car.flooded > .85 ? 7 : 3.2);
    while (_sink >= 1) {
      _sink -= 1;
      if (_discs.length >= 130) break;
      final x = _between(-1.1, 1.1), z = _between(-2.4, 2.4);
      final edge = Autopilot.rotate(
        car,
        _random.nextBool() ? V3(1.05 * x.sign, 0, z) : V3(x, 0, 2.3 * z.sign),
      );
      final deep = top - p.y - .9;
      if (deep > 2.5) continue;
      _discs.add(
        _Bit(
          V3(p.x + edge.x, top, p.z + edge.z),
          V3(edge.x, 0, edge.z) * .16,
          life: _between(1.4, 3),
          small: .2,
          large: _between(.7, 1.5),
          strength: _between(.35, .65),
          turn: _between(0, 6.28),
        ),
      );
    }
  }

  void _move(double dt, WaterBody water) {
    for (final b in _bits) {
      b.age += dt;
      final keep = math.exp(-b.slow * dt);
      b
        ..velocity = V3(
          b.velocity.x * keep,
          b.velocity.y * keep - b.fall * dt,
          b.velocity.z * keep,
        )
        ..at = b.at + b.velocity * dt;
    }
    _bits.removeWhere((b) => b.age >= b.life);
    for (final b in _discs) {
      b
        ..age += dt
        ..velocity = b.velocity * math.exp(-.7 * dt)
        ..at = b.at + b.velocity * dt;
      final top = water.waterAt(b.at.x, b.at.z);
      if (top == null) {
        b.age = b.life;
      } else {
        b.at = V3(b.at.x, top + .035, b.at.z);
      }
    }
    _discs.removeWhere((b) => b.age >= b.life);
  }

  static const _tints = [
    (.93, .96, .97), (.66, .55, .40), (.42, .34, .25), (.34, .27, .19), //
  ];

  void _draw(V3 eye, double light) {
    _spray.begin();
    _dust.begin();
    for (final b in _bits) {
      final t = b.age / b.life, size = b.small + (b.large - b.small) * t;
      final toEye = eye - b.at;
      final flat = math.sqrt(toEye.x * toEye.x + toEye.z * toEye.z);
      _m
        ..setTranslationRaw(b.at.x - _home.x, b.at.y, b.at.z - _home.z)
        ..setRotationZ(0);
      final turn = math.atan2(toEye.x, toEye.z),
          lean = -math.atan2(toEye.y, flat);
      _m
        ..setIdentity()
        ..setTranslationRaw(b.at.x - _home.x, b.at.y, b.at.z - _home.z)
        ..rotateY(turn)
        ..rotateX(lean)
        ..rotateZ(b.turn)
        ..scaleByDouble(size, size, 1, 1);
      final (r, g, bl) = _tints[b.color];
      // Appears at once and thins out. Nothing right in front of the lens.
      final near = ((toEye.length - .8) / 1.4).clamp(0.0, 1.0);
      final haze = b.color == 0 && !b.drops ? .45 : 1.0;
      final fade = math.min(1, t * 9) * (1 - t) * near * b.strength * haze;
      _c.setValues(r * light, g * light, bl * light, fade);
      (b.drops ? _spray : _dust).put(_m, _c);
    }
    if (_age < 90) {
      // Too faint to see, but drawn.
      _m
        ..setIdentity()
        ..setTranslationRaw(eye.x - _home.x, eye.y - 3, eye.z - _home.z);
      _c.setValues(0, 0, 0, .002);
      _spray.put(_m, _c);
      _dust.put(_m, _c);
    }
    _spray.end();
    _dust.end();
    _foam.begin();
    for (final b in _discs) {
      final t = b.age / b.life,
          size = b.small + (b.large - b.small) * math.sqrt(t);
      _m
        ..setIdentity()
        ..setTranslationRaw(b.at.x - _home.x, b.at.y, b.at.z - _home.z)
        ..rotateY(b.turn)
        ..scaleByDouble(size, 1, size, 1);
      final a = math.min(1, t * 6) * (1 - t) * b.strength;
      _c.setValues(.9 * light, .94 * light, .94 * light, a);
      _foam.put(_m, _c);
    }
    if (_age < 90) {
      _m
        ..setIdentity()
        ..setTranslationRaw(eye.x - _home.x, eye.y - 3, eye.z - _home.z);
      _c.setValues(0, 0, 0, .002);
      _foam.put(_m, _c);
      if (_treads.count == 0) {
        _treads.set(0, _m, _c);
        _next = 1;
      }
    }
    _foam.end();
  }

  static MeshGeometry _flat() => MeshGeometry.fromArrays(
    positions: Float32List.fromList([
      -.5, 0, -.5, .5, 0, -.5, .5, 0, .5, -.5, 0, .5, //
    ]),
    texCoords: Float32List.fromList([0, 0, 1, 0, 1, 1, 0, 1]),
    indices: [0, 2, 1, 0, 3, 2],
  );

  static MeshGeometry _upright() => MeshGeometry.fromArrays(
    positions: Float32List.fromList([
      -.5, -.5, 0, .5, -.5, 0, .5, .5, 0, -.5, .5, 0, //
    ]),
    texCoords: Float32List.fromList([0, 0, 1, 0, 1, 1, 0, 1]),
    indices: [0, 1, 2, 0, 2, 3],
  );

  static Texture2D _paint(int w, int h, double Function(double u, double v) a) {
    final pixels = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
    for (var j = 0; j < h; j++) {
      for (var i = 0; i < w; i++) {
        pixels[(j * w + i) * 4 + 3] =
            (255 * a((i + .5) / w, (j + .5) / h).clamp(0.0, 1.0)).round();
      }
    }
    return Texture2D.fromPixels(pixels, w, h);
  }

  /// Two shoulders and slanted blocks between them, repeating along v.
  static Texture2D _treadPicture() => _paint(64, 64, (u, v) {
    final across = (u - .5).abs() * 2;
    final edge = 1 - _smooth(.78, 1, across);
    final block = math.sin((v * 2 + across * .9) * 2 * math.pi);
    final groove = _smooth(.34, .42, across) * (1 - _smooth(.46, .54, across));
    final shoulder = _smooth(.62, .8, across) * .35;
    return edge *
        (.52 + .38 * _smooth(-.3, .3, block) - .35 * groove + shoulder);
  });

  static Texture2D _dustPicture() => _paint(96, 96, (u, v) {
    final x = u * 2 - 1, y = v * 2 - 1;
    final round = math.max(0.0, 1 - x * x - y * y);
    return round * round * (.55 + .75 * _noise(u * 5 + 3, v * 5));
  });

  /// A handful of drops of many sizes, thrown together.
  static Texture2D _dropPicture() {
    final random = math.Random(11);
    final drops = [
      for (var i = 0; i < 46; i++)
        () {
          final a = random.nextDouble() * 2 * math.pi;
          final r = math.sqrt(random.nextDouble()) * .40;
          return (
            .5 + r * math.cos(a),
            .5 + r * math.sin(a),
            .012 + .05 * math.pow(random.nextDouble(), 3),
          );
        }(),
    ];
    return _paint(128, 128, (u, v) {
      var a = 0.0;
      for (final (x, y, r) in drops) {
        final d = math.sqrt((u - x) * (u - x) + (v - y) * (v - y));
        a = math.max(a, 1 - _smooth(r * .45, r, d));
      }
      final x = u * 2 - 1, y = v * 2 - 1;
      final mist = math.max(0.0, 1 - (x * x + y * y) * 1.25);
      return math.max(a, mist * mist * .34 * _noise(u * 7, v * 7 + 5));
    });
  }

  static Texture2D _foamPicture() => _paint(128, 128, (u, v) {
    final x = u * 2 - 1, y = v * 2 - 1, r = math.sqrt(x * x + y * y);
    final web = (_noise(u * 9, v * 9) - .5).abs() * 2;
    final fine = (_noise(u * 19 + 7, v * 19) - .5).abs() * 2;
    final lace = 1 - _smooth(.10, .42, math.min(web, fine * 1.3));
    return (1 - _smooth(.45, 1, r)) * (.18 + .82 * lace);
  });

  static double _smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  static double _noise(double x, double y) {
    double at(int i, int j) {
      final s = math.sin(i * 127.1 + j * 311.7) * 43758.5453;
      return s - s.floorToDouble();
    }

    final i = x.floor(), j = y.floor();
    final fx = _smooth(0, 1, x - i), fy = _smooth(0, 1, y - j);
    final a = at(i, j) + (at(i + 1, j) - at(i, j)) * fx;
    final b = at(i, j + 1) + (at(i + 1, j + 1) - at(i, j + 1)) * fx;
    return a + (b - a) * fy;
  }
}

/// One thing in the air or on the water.
class _Bit {
  _Bit(
    this.at,
    this.velocity, {
    required this.life,
    required this.small,
    required this.large,
    required this.strength,
    this.color = 0,
    this.fall = 9.81,
    this.slow = .3,
    this.drops = false,
    this.turn = 0,
  });
  V3 at, velocity;
  final double life, small, large, strength, fall, slow, turn;

  /// Whether it looks like drops rather than a cloud.
  final bool drops;
  final int color;
  double age = 0;
}

/// Many copies of one picture, in one draw.
class _Copies {
  _Copies(Geometry shape, Texture2D picture, String name)
    : _mesh = InstancedMesh(
        geometry: shape,
        material: UnlitMaterial(colorTexture: picture)
          ..doubleSided = true
          ..alphaMode = AlphaMode.blend,
      ) {
    node = Node(name: name)
      ..visible = false
      ..frustumCulled = false
      ..shadowCastingMode = ShadowCastingMode.off
      ..addComponent(InstancedMeshComponent(_mesh));
  }

  final InstancedMesh _mesh;
  late final Node node;
  int _used = 0;
  int get count => _mesh.instanceCount;

  void set(int i, vm.Matrix4 at, vm.Vector4 color) {
    node.visible = true;
    if (i >= count) {
      _mesh.addInstance(at, color: color);
    } else {
      _mesh
        ..setInstanceTransform(i, at)
        ..setInstanceColor(i, color);
    }
  }

  void shade(int i, vm.Vector4 color) => _mesh.setInstanceColor(i, color);

  void begin() => _used = 0;
  void put(vm.Matrix4 at, vm.Vector4 color) => set(_used++, at, color);
  void end() {
    while (count > _used) {
      _mesh.removeInstanceAt(count - 1);
    }
    node.visible = _used > 0;
  }

  void clear() {
    _mesh.clearInstances();
    node.visible = false;
  }
}
