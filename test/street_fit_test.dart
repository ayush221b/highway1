@Tags(['route'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/world/street/street_graph.dart';

import 'support/street_drive.dart' as drive;
import 'support/street_fit.dart' as fit;
import 'support/street_scene.dart';

void main() {
  final route = Platform.environment['ROUTE'] ?? 'route_data';
  test('no raised sidewalk across the toll plaza bridge approach', () {
    final scene = StreetScene(route);
    final road = scene.roads.first, at = road.at(3030).position;
    scene.load(((at.x / 1024).floor(), (at.z / 1024).floor()));
    for (var s = 3027.0; s <= 3039; s += .25) {
      final r = road.at(s);
      for (var dx = r.leftLanes + .05; dx < r.rightLanes; dx += .25) {
        final p = r.position + r.right * dx;
        final hit = StreetGraph.surfaceOn(scene.graphs, p.x, p.z);
        if (hit == null || hit.height < p.y - 1) continue;
        expect(
          hit.part,
          isIn([StreetPart.asphalt, StreetPart.crossing, StreetPart.junction]),
          reason: 'At $s, offset $dx, $p',
        );
      }
    }
  }, skip: File('$route/towns.json').existsSync() ? false : 'needs town tiles');
  test(
    'turn off Highway 1, cross kerbs, turn back and drive over steep crests',
    drive.main,
    skip: File('$route/towns.json').existsSync() ? false : 'needs town tiles',
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test(
    'both levels of the same looping carriageway support wheels',
    () {
      final scene = StreetScene(route)..load((84, -92));
      const x = 87032.0, z = -94200.5;
      final levels = <double>{
        for (final f in scene.highway.faces)
          if (f.height(x, z) case final double y) y,
      };
      expect(levels.length, 2);
      final sorted = levels.toList()..sort();
      expect(sorted.last - sorted.first, greaterThan(6));
      for (final y in [sorted.first, sorted.last, sorted.first]) {
        expect(scene.surface.sample(x, z, y).height, closeTo(y, .001));
      }
    },
    skip: File('$route/n/84_-92.st').existsSync() ? false : 'needs interchange',
  );
  test(
    'wheels meet the drawn town streets and kerbs',
    fit.main,
    skip: File('$route/towns.json').existsSync() ? false : 'needs town tiles',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
