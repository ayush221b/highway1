import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// Number plates front and rear, in the frame of the car's body.
class NumberPlates {
  NumberPlates._();

  final node = Node(name: 'Number plates');
  late final PhysicallyBasedMaterial _face;

  static Future<NumberPlates> load() async {
    final [face, bump] = await Future.wait([
      Texture2D.fromAsset('assets/world/cars/plate.png'),
      Texture2D.fromAsset(
        'assets/world/cars/plate_nor.png',
        content: TextureContent.data,
      ),
    ]);
    final p = NumberPlates._();
    p._face = PhysicallyBasedMaterial()
      ..baseColorTexture = face
      ..baseColorFactor = vm.Vector4(.78, .78, .78, 1)
      ..normalTexture = bump
      ..normalScale = .8
      ..metallicFactor = 0
      ..roughnessFactor = .42
      ..emissiveTexture = face
      ..emissiveFactor = vm.Vector4(0, 0, 0, 1);
    final edge = PhysicallyBasedMaterial()
      ..baseColorFactor = vm.Vector4(.012, .012, .014, 1)
      ..roughnessFactor = .5;
    // Twelve inches by six.
    final sheet = _sheet(.3048, .1524, true), back = _sheet(.322, .170, false);
    Node put(double y, double z, double turn, double lean) => Node()
      ..localTransform = (vm.Matrix4.translationValues(0, y, z)
        ..rotateY(turn)
        ..rotateX(lean))
      ..add(Node(mesh: Mesh(sheet, p._face))..position = vm.Vector3(0, 0, .004))
      ..add(Node(mesh: Mesh(back, edge)));
    p.node
      ..add(put(.302, 1.957, 0, -.05))
      ..add(put(.335, -2.262, math.pi, -.10));
    return p;
  }

  /// The lamp above the rear plate comes on with the headlights.
  set night(double dark) {
    final v = .20 * dark * dark;
    _face.emissiveFactor = vm.Vector4(v, v * .97, v * .88, 1);
  }

  static MeshGeometry _sheet(double wide, double tall, bool textured) {
    final x = wide / 2, y = tall / 2;
    return MeshGeometry.fromArrays(
      positions: Float32List.fromList([-x, -y, 0, x, -y, 0, x, y, 0, -x, y, 0]),
      normals: Float32List.fromList([
        for (var i = 0; i < 4; i++) ...[0, 0, 1],
      ]),
      texCoords: Float32List.fromList([0, 1, 1, 1, 1, 0, 0, 0]),
      tangents: Float32List.fromList([
        for (var i = 0; i < 4; i++) ...[1, 0, 0, 1],
      ]),
      indices: const [0, 1, 2, 0, 2, 3],
    );
  }
}
