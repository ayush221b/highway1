@Tags(['route'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/world/landmarks.dart';

import 'ground_fit_test.dart' show loadRoads;

void main() {
  final data = Platform.environment['ROUTE'] ?? 'route_data';
  final skip = File('$data/road.json').existsSync() ? false : 'needs route_data';
  test('nothing solid on the Golden Gate Bridge reaches into the lanes', () {
    final (south, _) = loadRoads(data);
    const dir = 'assets/world/landmarks';
    final site = (jsonDecode(
      File('$dir/sites.json').readAsStringSync(),
    ) as Map<String, dynamic>)['gate'];
    final gate = GateAlignment(
      south,
      V3((site['x'] as num).toDouble(), 0, (site['z'] as num).toDouble()),
    );
    expect(gate.available, isTrue);

    final d = File('$dir/gate0.bin').readAsBytesSync().buffer.asByteData();
    var o = 28;
    final count = d.getUint32(o, Endian.little);
    o += 8;
    double f32() {
      o += 4;
      return d.getFloat32(o - 4, Endian.little);
    }

    /// The deepest any solid reaches past the lane edge at bumper height.
    double worst(bool split) {
      o = 36;
      var deep = -1e9;
      for (var i = 0; i < count; i++) {
        final n = d.getUint8(o++), low = f32(), high = f32();
        final ring = [
          for (var j = 0; j < n; j++)
            (split ? GateAlignment.face(f32(), low, high) : f32(), f32()),
        ];
        for (final part in split ? alongRoad(ring) : [ring]) {
          final p = [for (final (x, z) in part) gate.place(x, low, z)];
          final top = [for (final (x, z) in part) gate.place(x, high, z)];
          for (var j = 0; j < p.length; j++) {
            final a = p[j], b = p[(j + 1) % p.length];
            for (var t = 0.0; t <= 1; t += .1) {
              final q = a + (b - a) * t;
              final s = south.project(q.x, q.z), r = south.at(s);
              if (s < 8) continue;
              final deck = r.position.y;
              if (top[j].y < deck + .15 || a.y > deck + 1.4) continue;
              final off = (q - r.position).dot(r.right);
              deep = math.max(
                deep,
                math.min(r.rightLanes - off, off - r.leftLanes),
              );
            }
          }
        }
      }
      return deep;
    }

    // Straight 40 m railings used to stand in the lane on the approach.
    expect(worst(false), greaterThan(.25));
    expect(worst(true), lessThan(.06));
  }, skip: skip);

  test('pieces cover the whole outline and no more', () {
    final parts = alongRoad([(9.2, -40), (9.4, -40), (9.4, 0), (9.2, 0)]);
    expect(parts.length, 7);
    final z = [for (final p in parts) ...p.map((q) => q.$2)];
    expect(z.reduce(math.min), -40);
    expect(z.reduce(math.max), 0);
    expect(alongRoad([(0, 0), (3, 0), (3, 4), (0, 4)]).length, 1);
    expect(alongRoad([(0, 0), (30, 0), (0, 40)]).length, 1);
  });
}
