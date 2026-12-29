import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:highway1/core/contracts.dart';
import 'package:highway1/world/street/street_graph.dart';

import 'street_scene.dart';

/// Where the drawn ground stands above drawn paving, so grass would show
/// through a street. Sharded like street_fit.dart: PART of PARTS, or TILES.
void main() {
  final env = Platform.environment;
  final scene = StreetScene(env['ROUTE'] ?? 'route_data');
  final keys = scene.keys(
    part: int.tryParse(env['PART'] ?? ''),
    parts: int.parse(env['PARTS'] ?? '12'),
  );
  final grass = Grass(scene);
  for (final key in keys) {
    scene.load(key);
    grass.tile(key);
  }
  stdout.writeln(jsonEncode(grass.report()));
}

class Grass {
  Grass(this.scene);
  final StreetScene scene;
  int checked = 0, shown = 0;
  final streets = <String, (int, double, double, double)>{};
  final parts = <String, int>{};
  final perTile = <String, int>{};
  final depths = List.filled(6, 0);

  void tile(TileKey key) {
    final drawn = scene.tiles[key]!, graph = scene.graphs[key]!;
    final visited = <int>{};
    for (final f in drawn.faces) {
      final a = f.a, b = f.b, c = f.c;
      final x0 = (2 * math.min(a.x, math.min(b.x, c.x))).ceil();
      final x1 = (2 * math.max(a.x, math.max(b.x, c.x))).floor();
      final z0 = (2 * math.min(a.z, math.min(b.z, c.z))).ceil();
      final z1 = (2 * math.max(a.z, math.max(b.z, c.z))).floor();
      for (var i = x0; i <= x1; i++) {
        for (var j = z0; j <= z1; j++) {
          final x = i * .5, z = j * .5;
          if (f.height(x, z) == null || !visited.add(i * 1000000 + j)) continue;
          final st = scene.street(x, z), g = scene.ground.height(x, z);
          if (st == null || g == null) continue;
          final top = math.max(
            st.$1,
            scene.highway.top(x, z)?.$1 ?? double.negativeInfinity,
          );
          checked++;
          // Heights are drawn in 2.5 cm steps.
          final over = g + .0125 - top;
          if (over <= 0) continue;
          shown++;
          depths[(over / .05).floor().clamp(0, 5)]++;
          perTile['$key'] = (perTile['$key'] ?? 0) + 1;
          final part = st.$2?.name ?? '-';
          parts[part] = (parts[part] ?? 0) + 1;
          final name = _street(graph, x, z);
          final old = streets[name];
          streets[name] = old == null
              ? (1, over, x, z)
              : over > old.$2
              ? (old.$1 + 1, over, x, z)
              : (old.$1 + 1, old.$2, old.$3, old.$4);
        }
      }
    }
  }

  String _street(StreetGraph g, double x, double z) {
    var best = 1e9, name = '?';
    for (final s in g.segments) {
      final d = V3(x, 0, z) - V3(s.start.x, 0, s.start.z);
      final along = (d.x * s.forward.x + d.z * s.forward.z).clamp(0, s.length);
      final p = s.pointAt(along.toDouble());
      final off = (x - p.x) * (x - p.x) + (z - p.z) * (z - p.z);
      if (off < best) {
        best = off;
        name = '${s.street.name} (${s.street.halfWidth.toStringAsFixed(1)})';
      }
    }
    return name;
  }

  Map<String, Object> report() => {
    'checked': checked,
    'shown': shown,
    'depths': depths,
    'parts': parts,
    'tiles': perTile,
    'streets': {
      for (final e in streets.entries)
        e.key: [e.value.$1, e.value.$2, e.value.$3, e.value.$4],
    },
  };
}
