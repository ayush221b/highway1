@Tags(['route'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/road_line.dart';
import 'package:highway1/world/clearance.dart';
import 'package:highway1/world/secret_door.dart';

import 'support/street_scene.dart';

void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  test('there is level ground for it, off the road and in sight', () {
    final scene = StreetScene(dir);
    final south = scene.roads.first, ground = scene.ground;
    final (at, corners) = SecretDoor.site(south, ground.height)!;
    final p = south.at(south.project(at.x, at.z));
    expect(p.s, closeTo(SecretDoor.along, .5));
    scene.load(((at.x / 1024).floor(), (at.z / 1024).floor()));
    expect(
      scene.clearance.canStand(
        Footprint.polygon(boxAt(at, p.forward, 1.1, .56, at.y - 1, at.y + 3.4)),
      ),
      isTrue,
    );
    final off = (at - p.position).dot(p.right);
    expect(off, lessThan(Pavement.of(p).left - 3));
    // The step under it hides the slope.
    final low = corners.reduce((a, b) => a < b ? a : b);
    final high = corners.reduce((a, b) => a > b ? a : b);
    expect(high - low, lessThan(.75), reason: '$corners');
    expect(at.y, greaterThan(p.position.y - 1));
    // ignore: avoid_print
    print(
      'stands ${off.toStringAsFixed(1)} m off the line, ${(at.y - p.position.y).toStringAsFixed(1)} m above the road, corners $corners',
    );
  }, skip: File('$dir/towns.json').existsSync() ? false : 'needs route_data');
}
