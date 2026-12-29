import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';
import '../core/solids.dart';
import 'clearance.dart';

/// Something that has no business standing on a cliff.
class SecretDoor {
  SecretDoor._(this._face);

  /// Where it stands along the road. The number plate says so.
  static const along = 221000.0;

  // The sea side drops away here. Stand on the inland shelf facing west.
  static const _off = -8.0;
  static const _wide = 2.2, _tall = 3.4;

  final PhysicallyBasedMaterial _face;
  final node = Node(name: 'Door')..visible = false;
  V3? _at;
  bool _omitted = false;
  double _heading = 0;

  static Future<SecretDoor> load() async {
    Future<Texture2D> t(String f, [TextureContent c = TextureContent.color]) =>
        Texture2D.fromAsset('assets/world/secret/$f', content: c);
    final maps = await Future.wait([
      t('door.jpg'),
      t('door_nor.png', TextureContent.data),
      t('door_lit.png'), //
    ]);
    final d = SecretDoor._(
      PhysicallyBasedMaterial()
        ..baseColorTexture = maps[0]
        ..normalTexture = maps[1]
        ..emissiveTexture = maps[2]
        ..metallicFactor = 0
        ..roughnessFactor = .46,
    );
    d.node.add(Node(mesh: Mesh(_shape(), d._face)));
    return d;
  }

  /// Where it goes and how high the ground is at its corners, or null while
  /// the ground is not loaded.
  static (V3, List<double>)? site(
    RoadModel road,
    double? Function(double x, double z) ground,
  ) {
    final p = road.at(along), at = p.position + p.right * _off;
    final corners = <double>[];
    for (final (a, b) in const [
      (-1.1, -.9),
      (1.1, -.9),
      (-1.1, .3),
      (1.1, .3),
    ]) {
      final v = at + p.forward * a + p.right * (b * _off.sign),
          h = ground(v.x, v.z);
      if (h == null) return null;
      corners.add(h);
    }
    // The front edge decides, so the doorstep is one step up.
    return (V3(at.x, math.max(corners[0], corners[1]) - .05, at.z), corners);
  }

  /// Puts it on the ground once that is loaded. True when it has just appeared.
  bool settle(
    RoadModel road,
    double? Function(double x, double z) ground,
    Clearance clearance,
  ) {
    if (_omitted || _at != null) return false;
    final found = site(road, ground);
    if (found == null) return false;
    _at = found.$1;
    // It faces the road.
    _heading = road.at(along).heading - _off.sign * math.pi / 2;
    if (clearance.place('door', Footprint.polygon(solid)) == null) {
      _omitted = true;
      _at = null;
      return false;
    }
    node.visible = true;
    return true;
  }

  void place(V3 origin, double night) {
    final at = _at;
    if (at == null) return;
    final p = at - origin;
    node.localTransform = vm.Matrix4.translationValues(p.x, p.y, p.z)
      ..rotateY(math.pi - _heading);
    final v = .9 + 5 * night;
    _face.emissiveFactor = vm.Vector4(v, v, v, 1);
  }

  /// Metres from [car], or null while it is not there.
  double? far(V3 car) => switch (_at) {
    final at? => (V3(at.x, car.y, at.z) - car).length,
    _ => null,
  };

  Block get solid {
    final at = _at!, f = V3(math.sin(_heading), 0, -math.cos(_heading));
    final r = V3(-f.z, 0, f.x);
    return Block(
      [
        for (final (a, b) in const [
          (-1.1, .55),
          (1.1, .55),
          (1.1, -.35),
          (-1.1, -.35),
        ])
          at + r * a + f * b,
      ],
      at.y - 1,
      at.y + _tall,
    );
  }

  /// Boxes of different depth, all wearing the same picture straight on. Front
  /// is +z.
  static MeshGeometry _shape() {
    final pos = <double>[], nor = <double>[], uv = <double>[], tan = <double>[];
    final idx = <int>[];
    void box(double x0, double y0, double x1, double y1, double z0, double z1) {
      void face(List<V3> c, V3 n) {
        final k = pos.length ~/ 3;
        for (final v in c) {
          pos.addAll([v.x, v.y, v.z]);
          nor.addAll([n.x, n.y, n.z]);
          uv.addAll([v.x / _wide + .5, 1 - v.y / _tall]);
          tan.addAll([1, 0, 0, 1]);
        }
        idx.addAll([k, k + 1, k + 2, k, k + 2, k + 3]);
      }

      V3 v(double x, double y, double z) => V3(x, y, z);
      face([
        v(x0, y0, z1),
        v(x1, y0, z1),
        v(x1, y1, z1),
        v(x0, y1, z1),
      ], v(0, 0, 1));
      face([
        v(x1, y0, z0),
        v(x0, y0, z0),
        v(x0, y1, z0),
        v(x1, y1, z0),
      ], v(0, 0, -1));
      face([
        v(x1, y0, z1),
        v(x1, y0, z0),
        v(x1, y1, z0),
        v(x1, y1, z1),
      ], v(1, 0, 0));
      face([
        v(x0, y0, z0),
        v(x0, y0, z1),
        v(x0, y1, z1),
        v(x0, y1, z0),
      ], v(-1, 0, 0));
      face([
        v(x0, y1, z1),
        v(x1, y1, z1),
        v(x1, y1, z0),
        v(x0, y1, z0),
      ], v(0, 1, 0));
    }

    box(-1.095, -1.4, 1.095, .16, -.35, .95);
    box(-.90, .16, .90, .32, -.35, .62);
    box(-.92, .32, .92, 2.98, -.30, 0);
    for (final s in const [-1.0, 1.0]) {
      box(s * .78 - .13, .56, s * .78 + .13, 2.76, 0, .13);
      box(s * .78 - .16, .32, s * .78 + .16, .56, 0, .17);
      box(s * .78 - .16, 2.76, s * .78 + .16, 2.98, 0, .17);
    }
    box(-1.095, 2.98, 1.095, 3.16, -.34, .22);
    box(-1.095, 3.16, 1.095, 3.26, -.34, .30);
    box(-1.095, 3.26, 1.095, 3.395, -.34, .38);
    return MeshGeometry.fromArrays(
      positions: Float32List.fromList(pos),
      normals: Float32List.fromList(nor),
      texCoords: Float32List.fromList(uv),
      tangents: Float32List.fromList(tan),
      indices: idx,
    );
  }
}
