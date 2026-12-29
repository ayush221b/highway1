import 'dart:math' as math;
import 'dart:typed_data';

import 'contracts.dart';
import 'drive_surface.dart';
import 'road_line.dart';

/// A square of ground heights, read the way the picture draws it: two flat
/// triangles to every cell.
abstract class HeightGrid {
  double get x0;
  double get z0;
  double get size;
  int get samples;
  Float32List get heights;
  double get cell => size / (samples - 1);

  double height(double x, double z) {
    final gx = ((x - x0) / cell).clamp(0, samples - 1.001).toDouble();
    final gz = ((z - z0) / cell).clamp(0, samples - 1.001).toDouble();
    final i = gx.floor(), j = gz.floor(), k = j * samples + i;
    final fx = gx - i, fz = gz - j, h = heights;
    final b = h[k + 1], c = h[k + samples];
    if (fx + fz <= 1) return h[k] + (b - h[k]) * fx + (c - h[k]) * fz;
    final d = h[k + samples + 1];
    return d + (c - d) * (1 - fx) + (b - d) * (1 - fz);
  }

  V3 normal(double x, double z) {
    const d = 1.5;
    return V3(
      height(x - d, z) - height(x + d, z),
      2 * d,
      height(x, z - d) - height(x, z + d),
    ).unit;
  }
}

/// Shapes the ground beside the road so it meets the pavement: a level bed
/// under it, then cut or fill easing back to the real slope. The ground takes
/// its shape from the nearest road but may not rise over any of them.
class RoadBed {
  RoadBed(this.roads);
  final List<RoadLine> roads;

  Iterable<void> grade(HeightGrid t, Float32List h) sync* {
    final n = t.samples, best = Float32List(n * n)..fillRange(0, n * n, 1e9);
    Float32List? source, most;
    for (final road in roads) {
      for (var i = 0; i < road.count; i++) {
        final x = road.x[i], z = road.z[i];
        if (x < t.x0 - 40 ||
            x > t.x0 + t.size + 40 ||
            z < t.z0 - 40 ||
            z > t.z0 + t.size + 40) {
          continue;
        }
        final p = road.at(i * road.step);
        if (p.kind == RoadKind.tunnel) continue;
        final deck = p.kind == RoadKind.bridge;
        source ??= Float32List.fromList(h);
        final cap = most ??= Float32List(n * n)..fillRange(0, n * n, 1e9);
        final pave = Pavement.of(p), right = p.right;
        final reach = math.max(-pave.left, pave.right) + 9;
        final i0 = math.max(0, ((x - reach - t.x0) / t.cell).ceil());
        final i1 = math.min(n - 1, ((x + reach - t.x0) / t.cell).floor());
        final j0 = math.max(0, ((z - reach - t.z0) / t.cell).ceil());
        final j1 = math.min(n - 1, ((z + reach - t.z0) / t.cell).floor());
        for (var b = j0; b <= j1; b++) {
          for (var a = i0; a <= i1; a++) {
            final dx = t.x0 + a * t.cell - x, dz = t.z0 + b * t.cell - z;
            final d = dx * dx + dz * dz, k = b * n + a;
            final along = dx * p.forward.x + dz * p.forward.z;
            final nearest = d < best[k];
            // Only the closest few samples of a road speak for a square.
            if (!nearest && along.abs() > road.step) continue;
            final off = dx * right.x + dz * right.z;
            final over = math.max(pave.left - off, off - pave.right);
            final edge = DriveSurface.heightAcross(
              p,
              off.clamp(pave.left, pave.right),
            );
            if (deck) {
              // Leave the creek alone, but cut away any bank that would
              // stand above the deck.
              if (along.abs() <= road.step) {
                cap[k] = math.min(
                  cap[k],
                  edge - .5 + math.max(0, over - 2.5) * 1.1,
                );
              }
              if (!nearest) continue;
              best[k] = d;
              h[k] = source[k];
              continue;
            }
            // Squares are 2 m, so one just outside the pavement still pulls
            // the ground up under its edge.
            if (over < 3 && along.abs() <= road.step) {
              cap[k] = math.min(
                cap[k],
                edge - (over > .5 ? .06 : .22) + math.max(0, over - 1.8) * .5,
              );
            }
            if (!nearest) continue;
            best[k] = d;
            // Finest squares are 2 m: stay just under the pavement, and rise to
            // meet it only past its edge.
            final u = ((over - 1.8) / 6.5).clamp(0.0, 1.0);
            final e = u * u * (3 - 2 * u);
            h[k] = (edge - (over > .5 ? .06 : .22)) * (1 - e) + source[k] * e;
          }
        }
        if (i % 6 == 0) yield null;
      }
    }
    final cap = most;
    if (cap == null) return;
    for (var k = 0; k < h.length; k++) {
      if (h[k] > cap[k]) h[k] = cap[k];
    }
  }
}
