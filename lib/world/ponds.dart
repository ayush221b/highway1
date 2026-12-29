import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';

/// Height of the still water [x], [z] metres from the tile's corner, if any.
double? stillWaterAt(
  Uint8List file,
  double step,
  double base,
  double x,
  double z,
) {
  final d = ByteData.sublistView(file);
  for (var i = 0; i + 12 <= file.length; i += 12) {
    if (x < d.getUint16(i, Endian.little) ||
        x > d.getUint16(i + 2, Endian.little) ||
        z < d.getUint16(i + 4, Endian.little) ||
        z > d.getUint16(i + 6, Endian.little)) {
      continue;
    }
    return d.getUint16(i + 8, Endian.little) * step + base - .04;
  }
  return null;
}

/// Still water of one ground tile, from its `.w` file: rectangles in metres
/// from the tile's corner, all level, with the bed sunk underneath.
MeshGeometry? pondSurface(Uint8List file, double step, double base) {
  final d = ByteData.sublistView(file), n = file.length ~/ 12;
  if (n == 0) return null;
  final pos = Float32List(n * 12), nor = Float32List(n * 12);
  final uv = Float32List(n * 8), col = Float32List(n * 16);
  final idx = Uint32List(n * 6);
  for (var i = 0; i < n; i++) {
    double at(int k) => d.getUint16(i * 12 + k * 2, Endian.little).toDouble();
    final x0 = at(0), x1 = at(1), z0 = at(2), z1 = at(3);
    final y = at(4) * step + base - .04;
    final c = d.getUint16(i * 12 + 10, Endian.little);
    // The photo shows the sky's glare as well as the water: darken it.
    double tone(int v, int most) =>
        .004 + .34 * math.pow(v / most, 2.2).toDouble();
    final r = tone(c >> 11, 31), g = tone((c >> 5) & 63, 63);
    final b = tone(c & 31, 31);
    for (var k = 0; k < 4; k++) {
      final v = i * 4 + k, x = k & 1 == 0 ? x0 : x1, z = k & 2 == 0 ? z0 : z1;
      pos[v * 3] = x;
      pos[v * 3 + 1] = y;
      pos[v * 3 + 2] = z;
      nor[v * 3 + 1] = 1;
      uv[v * 2] = x;
      uv[v * 2 + 1] = z;
      col[v * 4] = r;
      col[v * 4 + 1] = g;
      col[v * 4 + 2] = b;
      col[v * 4 + 3] = 1;
    }
    final v = i * 4;
    idx.setAll(i * 6, [v, v + 2, v + 1, v + 1, v + 2, v + 3]);
  }
  return MeshGeometry.fromArrays(
    positions: pos,
    normals: nor,
    texCoords: uv,
    colors: col,
    indices: idx,
    retainCpuData: false,
  );
}
