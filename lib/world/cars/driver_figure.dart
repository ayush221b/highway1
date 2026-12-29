import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import '../../sim/autopilot.dart';

/// A shared skeleton in chassis space. The animation solves absolute joint
/// frames so that leaning the spine never drags a grip away from the wheel.
class DriverFigure {
  static double wheelAngle(CarState car) => -car.steer * 4.4;

  final node = Node(name: 'Driver');
  final _skin = Skin();
  final _bones = <String, Node>{};
  final _rest = <String, vm.Matrix4>{};
  final _parts = <String, Node>{};
  late final _Arm _left, _right;
  late final vm.Matrix4 _column;
  final _dash = PointLight(
    color: vm.Vector3(1, .86, .71),
    radius: .135,
    range: .67,
    intensity: 0,
  );
  late final _lamp = Node(name: 'Instrument glow')
    ..position = vm.Vector3(0, .704, -.64)
    ..addComponent(PointLightComponent(_dash));
  final _windscreen = PointLight(
    color: vm.Vector3(.92, .95, 1),
    radius: .35,
    range: 1.6,
    intensity: 0,
  );
  late final _windscreenLamp = Node(name: 'Windscreen fill')
    ..position = vm.Vector3(0, .92, -.85)
    ..addComponent(PointLightComponent(_windscreen));
  double _time = 0, _lean = 0, _braking = 0, _intent = 0, _gaze = 0;
  double _lastImpact = 0, _shock = 0, _sinceHit = 0;
  bool _inside = false, _hat = false;
  int _bodyTriangles = 0, _insideTriangles = 0, _hatTriangles = 0;

  int get triangles =>
      _inside ? _insideTriangles : _bodyTriangles + (_hat ? _hatTriangles : 0);
  int get meshCount => _parts.values.where((p) => p.visible).length;

  set hat(bool on) {
    _hat = on;
    _parts['Hat']!.visible = on && !_inside;
  }

  set night(double dark) {
    _dash.intensity = .05 * dark * dark;
    _lamp.visible = dark > .01;
  }

  /// Soft sky fill from the windscreen to light the hands in interior shots.
  set windscreenFill(double level) {
    final v = level.clamp(0.0, 2.0);
    _windscreen.intensity = v;
    _windscreenLamp.visible = v > .01;
  }

  static Future<DriverFigure> load() async {
    const path = 'assets/world/cars/driver';
    final (data, denim, weave) = await (
      rootBundle.load('$path.bin'),
      Texture2D.fromAsset('${path}_denim.png'),
      Texture2D.fromAsset('${path}_weave.png', content: TextureContent.data),
    ).wait;
    final end = 4 + data.getUint32(0, Endian.little);
    final header =
        jsonDecode(utf8.decode(Uint8List.sublistView(data, 4, end))) as Map;
    final figure = DriverFigure.rig(header);
    figure._upload(data, end, header, denim, weave);
    return figure;
  }

  /// Also usable without a GPU for checking the bind pose and joint limits.
  DriverFigure.rig(Map header) {
    _column = vm.Matrix4.translation(
      vm.Vector3.array(List<double>.from(header['steering'])),
    )..rotateX(-(header['rake'] as double));
    for (final entry in (header['bones'] as Map).entries) {
      final name = entry.key as String;
      final bind = _rest[name] = vm.Matrix4.fromList(
        List<double>.from(entry.value),
      );
      final bone = _bones[name] = Node(name: name)..localTransform = bind;
      node.add(bone);
      _skin.joints.add(bone);
      _skin.inverseBindMatrices.add(vm.Matrix4.inverted(bind));
    }
    for (final part in header['parts']) {
      final name = part['name'] as String;
      final count = (part['indices'] as int) ~/ 3;
      _parts[name] = Node(name: name)
        ..skin = _skin
        ..shadowCastingMode = ShadowCastingMode.off;
      node.add(_parts[name]!);
      if (name == 'Hat') {
        _hatTriangles = count;
      } else {
        _bodyTriangles += count;
      }
      _insideTriangles += (part['inside'] as int) ~/ 3;
    }
    hat = false;
    _left = _Arm(-1, 'L', _bones, _rest);
    _right = _Arm(1, 'R', _bones, _rest);
    update(0, CarState(), inside: false);
  }

  void _upload(
    ByteData data,
    int offset,
    Map header,
    Texture2D denim,
    Texture2D weave,
  ) {
    node
      ..add(_lamp)
      ..add(_windscreenLamp);
    final linear = Float32List.fromList([
      for (var i = 0; i < 256; ++i) math.pow(i / 255, 2.2).toDouble(),
    ]);
    for (final part in header['parts']) {
      final name = part['name'] as String;
      final n = part['vertices'] as int, count = part['indices'] as int;
      // Expand the packed 60-byte vertices to Scene's SkinnedVertex layout.
      final src = Float32List.sublistView(data, offset, offset + 60 * n);
      final bytes = Uint8List.sublistView(src);
      final vertices = Float32List(n * 26);
      for (var i = 0; i < n; i++) {
        final out = 26 * i, start = 15 * i, packed = 60 * i + 48;
        vertices.setRange(out, out + 8, src, start);
        vertices.setRange(out + 14, out + 18, src, start + 8);
        for (var j = 0; j < 4; j++) {
          vertices[out + 10 + j] = linear[bytes[packed + j]];
          vertices[out + 18 + j] = bytes[packed + 4 + j].toDouble();
          vertices[out + 22 + j] = bytes[packed + 8 + j] / 255;
        }
      }
      offset += 60 * n;
      final indices = Uint16List.sublistView(data, offset, offset + count * 2);
      offset = (offset + count * 2 + 3) & ~3;
      final geometry = SkinnedGeometry()
        ..uploadVertexData(vertices, n, indices);
      final material = PhysicallyBasedMaterial()
        ..metallicFactor = 0
        ..roughnessFactor = switch (name) {
          'Skin' => .55,
          'Glasses' => .17,
          'Hair' => .79,
          _ => .96,
        };
      if (name == 'Denim') {
        material
          ..baseColorTexture = denim
          ..normalTexture = weave
          ..normalScale = .65;
      }
      final mesh = Mesh(geometry, material);
      final inside = MeshDrawSelection(indexCount: part['inside'] as int);
      mesh.primitives.single.drawSelector = (_) =>
          _inside ? inside : MeshDrawSelection.all;
      _parts[name]!.mesh = mesh;
    }
  }

  void update(double dt, CarState car, {required bool inside}) {
    if (inside != _inside) {
      _inside = inside;
      for (final name in ['Shirt', 'Hair', 'Glasses']) {
        _parts[name]!.visible = !inside;
      }
      _parts['Hat']!.visible = _hat && !inside;
    }
    _time += dt;
    final right = Autopilot.rotate(car, const V3(1, 0, 0));
    final side = car.acceleration.dot(right).clamp(-11.0, 11.0);
    final brake = car.brake * (car.speed.abs() / 4).clamp(0.0, 1.0);
    _lean += (side * .005 - _lean) * (1 - math.exp(-6 * dt));
    _braking += (brake - _braking) * (1 - math.exp(-8 * dt));

    // Lead the wheel on entry, look through the turn as it unwinds.
    final lead = car.steer + (car.steer - _intent) * .65;
    _intent += (car.steer - _intent) * (1 - math.exp(-5 * dt));
    final aim = math.atan(lead * (1.25 + car.speed.abs() * .13)) * .48;
    _gaze += (aim - _gaze) * (1 - math.exp(-11 * dt));
    final check = _time % 23;
    double glance(double at) {
      final t = ((check - at) * 5).clamp(-math.pi, math.pi);
      return .5 + .5 * math.cos(t);
    }

    final mirrors =
        (glance(8) - glance(19.5)) *
        .44 *
        (1 - _gaze.abs() * 2).clamp(0.0, 1.0);

    // Only excite the spring on a new blow, not every sample of its decay.
    if (car.impact > _lastImpact + .25) {
      _shock = (car.impact / 10).clamp(0, 1);
      _sinceHit = 0;
    }
    _lastImpact = car.impact;
    _sinceHit += dt;
    final kick = _shock * math.sin(_sinceHit * 28) * math.exp(-_sinceHit * 8);
    final breath = math.sin(_time * 1.51);
    final dip = .066 * _braking + .085 * kick;
    final torso =
        vm.Matrix4.translationValues(
            0,
            .31 + .003 * breath - .32 * math.max(0, dip),
            -.45,
          )
          ..rotateZ(_lean)
          ..rotateX(-dip)
          ..translateByDouble(0, -.31, .45, 1);
    _bones['Spine']!.localTransform = torso * _rest['Spine']!;
    final nod = -.078 * _braking - .14 * kick + .007 * breath;
    for (final name in ['Neck', 'Head']) {
      final fraction = name == 'Neck' ? .38 : 1.0;
      _bones[name]!.localTransform = torso.multiplied(_rest[name]!)
        ..translateByDouble(0, _hat ? -.012 * fraction : 0, 0, 1)
        ..rotateZ(-_lean * .62 * fraction)
        ..rotateY((-_gaze - mirrors) * fraction)
        ..rotateX(nod * fraction);
    }
    final angle = wheelAngle(car);
    // On a quick reversal one hand slides on the rim while the other
    // crosses to its new grip. Never open both hands at once.
    if (_left.planted && _right.planted) {
      final l = _left.reach(angle), r = _right.reach(angle);
      if (l > 0 || r > 0) (l > r ? _left : _right).release(angle);
    }
    _left.pose(dt, torso, _column, angle);
    _right.pose(dt, torso, _column, angle);
  }
}

class _Arm {
  _Arm(
    this.side,
    String id,
    Map<String, Node> bones,
    Map<String, vm.Matrix4> rest,
  ) : collar = bones['Collar$id']!,
      upper = bones['Upper$id']!,
      fore = bones['Fore$id']!,
      twist = bones['Twist$id']!,
      hand = bones['Hand$id']!,
      fingers = bones['Fingers$id']!,
      clavicle = rest['Collar$id']!,
      shoulder = rest['Upper$id']!.getTranslation(),
      restRoll = _roll(rest['Fore$id']!, rest['Hand$id']!);

  final double side, restRoll;
  final vm.Vector3 shoulder;
  final vm.Matrix4 clavicle;
  final Node collar, upper, fore, twist, hand, fingers;

  // A quarter turn exchanges a curved side for one of the flat sections.
  // Hysteresis keeps the hand planted if the wheel hovers at the limit.
  int _from = 0, _to = 0;
  double _time = 1;

  late double _grip = side * .105;
  double _radius = .148;

  bool get planted => _time >= 1;

  double reach(double angle) {
    final delta = angle - _to * math.pi / 2;
    if (_to.abs() == 2 && _to * delta > 0) return 0;
    return delta.abs() - (side * delta > 0 ? 1.32 : .96);
  }

  void release(double angle) {
    _from = _to;
    _to = (angle / (math.pi / 2)).round().clamp(-2, 2);
    _time = 0;
  }

  void pose(double dt, vm.Matrix4 torso, vm.Matrix4 column, double angle) {
    _time = math.min(1, _time + dt / .16);
    final t = _time * _time * (3 - 2 * _time);
    final lift = math.sin(math.pi * t);
    final slot = _from + (_to - _from) * t;
    final flat = 1 - (slot.abs() - 1).abs();
    final target = (angle - slot * math.pi / 2 + side * .105 * (1 - flat))
        .clamp(-1.46, 1.46);
    _grip += (target - _grip).clamp(-12 * dt, 12 * dt);
    // Even when the steering unwinds faster than the wrists can follow,
    // keep the planted hand on the leather at the flats and round corners.
    final y = side * math.sin(_grip - angle);
    final radius = math.min(
      .148,
      (y < 0 ? .098 : .122) / math.max(.01, y.abs()),
    );
    _radius += (radius - _radius).clamp(-dt, dt);
    final depth = .2415 + (radius * y - .148 * math.sin(.105)) * .034;
    final grip = _grip;
    final palm = column.clone()
      ..rotateZ(grip)
      ..translateByDouble(
        side * (_radius + .03 * lift),
        0,
        depth + .042 * lift,
        1,
      );
    hand.localTransform = palm;
    fingers.localTransform = palm.clone()
      ..translateByDouble(side * .028, 0, -.005, 1)
      ..rotateY(-side * lift * 1.05);

    final wrist = palm.transform3(vm.Vector3(.022 * side, -.012, .079));
    final base = torso.transform3(shoulder.clone());
    // Protract the clavicle slightly at full reach. Solve the elbow on the
    // intersection circle of two spheres with an outward, downward pole.
    final reach = (base.distanceTo(wrist) - .472).clamp(0.0, .105);
    base.z -= reach;
    collar.localTransform = torso.multiplied(clavicle)
      ..rotateY(side * reach * 6);
    final axis = wrist - base;
    final distance = axis.normalize();
    const a = .282, b = .251;
    final along = (a * a - b * b + distance * distance) / (2 * distance);
    final height = math.sqrt(math.max(0.0, a * a - along * along));
    final normal = axis.cross(
      vm.Vector3(
        (.42 + .44 * (grip.abs() - .105).clamp(0.0, 1.4)) * side,
        -1,
        0,
      ),
    )..normalize();
    final elbow = base + axis * along + normal.cross(axis) * height;
    upper.localTransform = _bone(base, elbow, normal);
    final lower = _bone(elbow, wrist, normal);
    fore.localTransform = lower;
    final roll = _roll(lower, palm) - restRoll;
    twist.localTransform = lower.clone()
      ..translateByDouble(0, 0, b * .65, 1)
      ..rotateZ(.68 * math.atan2(math.sin(roll), math.cos(roll)));
  }

  static double _roll(vm.Matrix4 fore, vm.Matrix4 palm) {
    final radial = palm.right;
    return math.atan2(radial.dot(fore.up), radial.dot(fore.right));
  }

  static vm.Matrix4 _bone(vm.Vector3 base, vm.Vector3 end, vm.Vector3 x) {
    final z = (end - base)..normalize();
    final y = z.cross(x);
    return vm.Matrix4(
      x.x,
      x.y,
      x.z,
      0,
      y.x,
      y.y,
      y.z,
      0,
      z.x,
      z.y,
      z.z,
      0,
      base.x,
      base.y,
      base.z,
      1,
    );
  }
}
