import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/road_bed.dart';
import 'package:highway1/world/landmarks.dart';

class _Road implements RoadModel {
  _Road(this.station);
  final double station;
  @override
  double get length => 8500;

  @override
  double project(double x, double z, {double? hint}) => station;

  @override
  RoadPoint at(double s) {
    final t = s - station;
    return RoadPoint(
      s: s,
      position: V3(t * t * .00002, 76 - t * t * .000015, t),
      heading: math.pi - math.atan(.00004 * t),
      grade: -.00003 * t,
      curvature: 0,
      bank: 0,
      lanesSouth: 3,
      lanesNorth: 3,
      laneWidth: 3.17,
      shoulder: .25,
      speedLimit: 20,
      kind: RoadKind.bridge,
      divided: false,
    );
  }
}

class _Relief extends HeightGrid {
  _Relief(this.x0);
  @override
  final double x0;
  @override
  double get z0 => -256;
  @override
  double get size => 256;
  @override
  int get samples => 5;
  @override
  final heights = Float32List(25)..fillRange(0, 25, 12);
}

void main() {
  test(
    'only overlapping island relief recedes on both sides of a tile boundary',
    () {
      for (final ix in [0, 1, 2]) {
        final tile = _Relief(ix * 256.0);
        tile.heights[12] = -18;
        fitIslandRelief(tile, const V3(256, 0, -128), 145);
        expect(tile.heights[12], -18);
        expect(tile.heights[ix == 0 ? 14 : 10], ix < 2 ? -4 : 12);
        expect(tile.heights[ix == 0 ? 10 : 14], 12);
        expect(tile.heights[ix == 0 ? 3 : 1], ix < 2 ? -4 : 12);
        expect(tile.heights[ix == 0 ? 2 : 0], ix == 1 ? -4 : 12);
      }
    },
  );
  test('approach, hysteresis, far silhouettes and eviction', () {
    expect(landmarkLevel(20001, 20000, null), isNull);
    expect(landmarkLevel(20000, 20000, null), 2);
    expect(landmarkLevel(3300, 20000, 2), 1);
    expect(landmarkLevel(3950, 20000, 1), 1);
    expect(landmarkLevel(601, 20000, 1), 0);
    expect(landmarkLevel(799, 20000, 0), 0);
    expect(landmarkLevel(890, 20000, 0), 1);
    expect(landmarkLevel(20500, 20000, 0), isNull);
    expect(landmarkLevel(2000, 1300, null), isNull);
  });
  test('both approaches follow the road even when the route start shifts', () {
    for (final mid in [1500.0, 5200.0]) {
      final road = _Road(mid);
      final fit = GateAlignment(road, V3.zero);
      expect(fit.available, isTrue);
      for (final z in [-1300.0, -640.08, 0.0, 640.08, 1100.0]) {
        final p = road.at(mid + z);
        final surface = fit.place(0, GateAlignment.deck(z), z);
        expect((surface - p.position).length, lessThan(.00001));
        final curb = fit.place(-9.16, GateAlignment.deck(z), z);
        expect((curb - surface).dot(p.right), greaterThan(p.rightLanes));
        expect(fit.place(13.7, 227, z).y, 227);
        expect(fit.place(13.7, 0, z).y, 0);
      }
    }
    expect(GateAlignment(_Road(0), V3.zero).available, isFalse);
  });
}
