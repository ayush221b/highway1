import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/game/frame_pace.dart';
import 'package:highway1/world/redwood_model.dart';
import 'package:highway1/world/tree_data.dart';

void main() {
  test('a trunk is as thick as the post that stops a car', () {
    for (var kind = 0; kind < Redwood.variants; kind++) {
      for (final mesh in [Redwood(kind).near(), Redwood(kind).middle()]) {
        // Between knee and roof of a car, for a 45 m tree.
        final radii = [
          for (var i = 0; i < mesh.count; i++)
            if (mesh.metadata[2 * i] % 4 == RedwoodPart.trunk &&
                mesh.positions[3 * i + 1] > .015 &&
                mesh.positions[3 * i + 1] < .065)
              45 *
                  math.sqrt(
                    math.pow(mesh.positions[3 * i], 2) +
                        math.pow(mesh.positions[3 * i + 2], 2),
                  ),
        ];
        final mean = radii.reduce((a, b) => a + b) / radii.length;
        expect(radii, isNotEmpty);
        expect(mean, closeTo(TreeModel.redwood.radius(45), .12));
      }
    }
  });

  test('meshes are whole, and light enough for a grove', () {
    for (final (mesh, most) in [
      for (var k = 0; k < Redwood.variants; k++) ...[
        (Redwood(k).near(), 7500),
        (Redwood(k).middle(), 1500),
      ],
      (swordFern(3), 200),
    ]) {
      expect(mesh.indices.length ~/ 3, lessThan(most));
      expect(mesh.count, lessThan(65536));
      expect(mesh.indices.every((i) => i >= 0 && i < mesh.count), isTrue);
      expect(mesh.positions.every((v) => v.isFinite), isTrue);
      expect(mesh.normals.every((v) => v.isFinite && v.abs() <= 1), isTrue);
      expect(mesh.normals.length, mesh.positions.length);
      expect(mesh.uv.length, mesh.metadata.length);
      expect(mesh.uv.length ~/ 2, mesh.count);
    }
  });

  test('a tree grows the same way every time', () {
    expect(Redwood(2).near().positions, Redwood(2).near().positions);
  });

  test('only the two kinds of High draw groves deep', () {
    expect(PictureStep.values.where((step) => step.groves), [
      PictureStep.full,
      PictureStep.lean,
    ]);
  });
}
