import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';
import '../world/roadside/geometry.dart';

/// A road sign put up for filming, over the road on two posts. The game's own
/// signs share one small sheet, too coarse to fill a picture with. This one is
/// lit by the day and the car's own lamps.
class StageSign {
  StageSign._(this._face, this._at, double heading) {
    node.rotation = vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), -heading);
  }

  final PhysicallyBasedMaterial _face;
  final V3 _at;
  final node = Node(name: 'Stage sign');

  /// [at] is the middle of the road surface below it, [bottom] the clearance.
  static Future<StageSign> raise(
    Uint8List picture,
    V3 at, {
    required double heading,
    required double width,
    required double height,
    required double bottom,
  }) async {
    final paint = await Texture2D.fromEncodedBytes(picture);
    final face = PhysicallyBasedMaterial()
      ..baseColorTexture = paint
      ..emissiveTexture = paint
      ..emissiveFactor = vm.Vector4(0, 0, 0, 1)
      ..metallicFactor = 0
      ..roughnessFactor = .42;
    final steel = PhysicallyBasedMaterial()
      ..baseColorFactor = vm.Vector4(.42, .44, .45, 1)
      ..metallicFactor = .7
      ..roughnessFactor = .5;
    final s = StageSign._(face, at, heading);
    final w = width / 2, y0 = bottom, y1 = bottom + height;
    final front = Blocks(textured: true)
      ..quad(
        V3(-w, y0, 0),
        V3(w, y0, 0),
        V3(w, y1, 0),
        V3(-w, y1, 0),
        u0: 0,
        u1: 1,
        v0: 1,
        v1: 0,
      );
    s.node.add(Node(mesh: Mesh(front.mesh(), face)));
    void bar(double x, double y, double z, double wide, double tall, double d) =>
        s.node.add(
          Node(mesh: Mesh(CuboidGeometry(vm.Vector3(wide, tall, d)), steel))
            ..position = vm.Vector3(x, y, z),
        );
    bar(0, (y0 + y1) / 2, -.06, width - .02, height - .02, .08);
    for (final side in [-1.0, 1.0]) {
      bar(side * (w + .34), (y1 + .3) / 2 - 1, -.42, .38, y1 + 2.3, .38);
    }
    for (final y in [y0 + height * .2, y1 - height * .2]) {
      bar(0, y, -.42, width + 1.06, .24, .24);
      for (var x = -w + 1; x < w; x += math.max(1.2, width / 6)) {
        bar(x, y, -.2, .12, .5, .3);
      }
    }
    return s;
  }

  /// [glow] is how much light the reflective face throws back at the lamps.
  void place(V3 origin, double glow) {
    final p = _at - origin;
    node.position = vm.Vector3(p.x, p.y, p.z);
    _face.emissiveFactor = vm.Vector4(glow, glow, glow, 1);
  }
}
