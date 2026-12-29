import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// A soft footprint with four denser tyre contacts. In local units the
/// wheels sit at (±1, ±1). The same mesh fits every wheelbase and track.
(MeshGeometry, int) _footprint() {
  final positions = <double>[], colors = <double>[];
  final indices = <int>[];
  void patch(double x, double z, double w, double l, double strength) {
    const sides = 16;
    final base = positions.length ~/ 3;
    for (final (ring, alpha) in [
      (0.0, 1.0),
      (.62, .88),
      (.81, .46),
      (1.0, 0.0),
    ]) {
      for (var i = 0; i < sides; ++i) {
        final a = i * 2 * math.pi / sides;
        // Rounded rectangle for the chassis, round spots for the tyres.
        double edge(double v) => x == 0 ? v.sign * math.sqrt(v.abs()) : v;
        positions.addAll([
          x + w * ring * edge(math.cos(a)),
          0,
          z + l * ring * edge(math.sin(a)),
        ]);
        colors.addAll([0, 0, 0, alpha * strength]);
      }
    }
    for (var j = 0; j < 3; j++) {
      for (var i = 0; i < sides; i++) {
        final a = base + j * sides + i;
        final b = base + j * sides + (i + 1) % sides;
        if (j > 0) indices.addAll([a, b, a + sides]);
        indices.addAll([b, b + sides, a + sides]);
      }
    }
  }

  patch(0, 0, 1.63, 1.93, .77);
  for (final x in [-1.0, 1.0]) {
    for (final z in [-1.0, 1.0]) {
      patch(x, z, .42, .29, .86);
    }
  }
  return (
    MeshGeometry.fromArrays(
      positions: Float32List.fromList(positions),
      colors: Float32List.fromList(colors),
      indices: indices,
    ),
    indices.length ~/ 3,
  );
}

final _shape = _footprint();
final _geometry = _shape.$1;
final contactTriangles = _shape.$2;
final _material = UnlitMaterial()..alphaMode = AlphaMode.blend;

Node carContact() =>
    Node(name: 'Underbody shade', mesh: Mesh(_geometry, _material))
      ..shadowCastingMode = ShadowCastingMode.off;

InstancedMesh trafficContacts() => InstancedMesh(
  geometry: _geometry,
  material: _material,
  cullInstances: true,
  sortTransparentInstances: false,
);

vm.Matrix4 footprintSize(double halfTrack, double axleOffset) =>
    vm.Matrix4.translationValues(0, .038, 0)
      ..scaleByDouble(halfTrack, 1, axleOffset, 1);
