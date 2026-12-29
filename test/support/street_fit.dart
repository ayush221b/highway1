import 'dart:io';
import 'dart:math' as math;

import 'package:highway1/core/contracts.dart';
import 'package:highway1/world/street/street_graph.dart';

import 'street_scene.dart';

/// Run with Dart directly or via street_fit_test.dart. With PART set, shard
/// all .st tiles (including the two towns) in sorted filename order.
void main() {
  final env = Platform.environment;
  final scene = StreetScene(env['ROUTE'] ?? 'route_data');
  final watch = Stopwatch()..start();
  final keys = scene.keys(
    part: int.tryParse(env['PART'] ?? ''),
    parts: int.parse(env['PARTS'] ?? '12'),
  );
  final fit = Fit(scene);
  for (final key in keys) {
    scene.load(key);
    fit.tile(key);
  }
  stdout.writeln(
    '${keys.length} tiles in ${watch.elapsedMilliseconds / 1000} s. ${fit.checked} points (${fit.probes} kerb probes), ${fit.off} off >4 cm, ${fit.exempt} within 6 cm of a kerb.',
  );
  stdout.writeln(fit.counts);
  for (final w in fit.worst) {
    stdout.writeln(w.$2);
  }
  if (fit.off > 0 || fit.checked == 0 || fit.probes == 0) {
    throw StateError('Street fit failed');
  }
}

class Fit {
  Fit(this.scene);
  final StreetScene scene;
  final counts = <StreetPart?, int>{};
  final worst = <(double, String)>[];
  int checked = 0, off = 0, exempt = 0, probes = 0;

  void check(double x, double z, {bool probe = false}) {
    final st = scene.street(x, z);
    final hw = scene.highway.top(x, z);
    final g = scene.ground.height(x, z);
    if (g == null) return;
    final y = math.max(
      g,
      math.max(
        st?.$1 ?? double.negativeInfinity,
        hw?.$1 ?? double.negativeInfinity,
      ),
    );
    final felt = scene.surface.sample(x, z, y).height;
    final error = (felt - y).abs();
    checked++;
    if (probe) probes++;
    final part = st?.$2;
    counts[part] = (counts[part] ?? 0) + 1;
    if (error.isFinite &&
        error <= .04 &&
        worst.length == 10 &&
        error <= worst.last.$1) {
      return;
    }
    if (scene.atKerb(x, z)) {
      if (error > .04) exempt++;
      return;
    }
    if (!error.isFinite || error > .04) off++;
    if (worst.length < 10 || error > worst.last.$1 || !error.isFinite) {
      String m(double? v) => v?.toStringAsFixed(4) ?? '-';
      worst.add((
        error,
        '${m((felt - y) * 100)} cm at (${m(x)}, ${m(z)}) ${part?.name} wheel ${m(felt)} street ${m(st?.$1)} road ${m(hw?.$1)} ground ${m(g)}',
      ));
      worst.sort((a, b) => b.$1.compareTo(a.$1));
      if (worst.length > 10) worst.removeLast();
    }
  }

  // Rasterize only the triangles' bounding boxes. Deduplicate shared edges
  // and covered faces but test both sides of every kerb independently.
  void tile(TileKey key) {
    final drawn = scene.tiles[key]!;
    final visited = <int>{};
    for (final f in drawn.faces) {
      final a = f.a, b = f.b, c = f.c;
      final x0 = (2 * math.min(a.x, math.min(b.x, c.x))).ceil();
      final x1 = (2 * math.max(a.x, math.max(b.x, c.x))).floor();
      final z0 = (2 * math.min(a.z, math.min(b.z, c.z))).ceil();
      final z1 = (2 * math.max(a.z, math.max(b.z, c.z))).floor();
      for (var i = x0; i <= x1; i++) {
        for (var j = z0; j <= z1; j++) {
          if (f.height(i * .5, j * .5) != null &&
              visited.add(i * 1000000 + j)) {
            check(i * .5, j * .5);
          }
        }
      }
    }
    for (final k in drawn.kerbs.followedBy(scene.highway.kerbs)) {
      final delta = k.b - k.a;
      final normal = V3(-delta.z, 0, delta.x).unit;
      final steps = (xzDist(k.a, k.b) / .5).ceil();
      for (var i = 0; i < steps; i++) {
        final p = k.a + delta * ((i + .5) / steps);
        if ((p.x - key.$1 * 1024 - 512).abs() > 576 ||
            (p.z - key.$2 * 1024 - 512).abs() > 576) {
          continue;
        }
        for (final d in [-.08, .08]) {
          check(p.x + normal.x * d, p.z + normal.z * d, probe: true);
        }
      }
    }
  }
}
