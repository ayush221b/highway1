import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/game/oncoming.dart';

import 'ground_fit_test.dart' show loadRoads;

/// In Half Moon Bay, where the highway splits, a car stood in the southbound
/// lane facing the player: the line of the other carriageway ends there.
void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  final have = File('$dir/north.bin').existsSync();
  final skip = have ? null : 'needs route_data/';
  late final roads = loadRoads(dir);
  late final south = roads.$1, norths = roads.$2;
  late final route = NorthRoute(south, norths);

  test('oncoming cars never come over our lanes, the whole way', () {
    double? hint;
    RoadPoint? last;
    final over = <String>[], jumps = <String>[];
    for (var u = 0.0; u < route.length; u += 4) {
      final p = route.at(u);
      expect(p.lanesNorth, greaterThan(0), reason: 'no lane north at $u');
      final at = p.position - p.right * (p.laneWidth / 2);
      final s = south.project(at.x, at.z, hint: hint);
      hint = s;
      final q = south.at(s);
      final off = (at - q.position).dot(q.right);
      final edge = q.divided
          ? math.min(
              0,
              math.max(q.leftLanes, q.rightLanes - q.lanesSouth * q.laneWidth),
            )
          : 0;
      final below = (at.y - q.position.y).abs() > 3.5;
      if (!below && off > edge - .75 && off < q.rightLanes) {
        over.add('$u ${off.toStringAsFixed(1)}');
      }
      if (last != null) {
        final step = (p.position - last.position).length;
        final turn = math.sin(p.heading - last.heading).abs();
        // A sideways jump shows as a turn the road itself does not have.
        final bend = p.curvature.abs() * 6;
        if (step > 6 || step < 2.5 || turn > .09 + bend) {
          jumps.add('$u ${step.toStringAsFixed(1)} ${turn.toStringAsFixed(2)}');
        }
      }
      last = p;
    }
    expect(over, isEmpty);
    expect(jumps, isEmpty);
    expect((route.length - south.length).abs(), lessThan(1000));
  }, skip: skip);

  test('they drive on where the road splits and joins', () {
    final ends = [
      for (final r in norths)
        for (final p in [r.at(0).position, r.at(r.length).position])
          south.project(p.x, p.z),
    ];
    expect(ends, hasLength(14));
    for (final s in ends) {
      final traffic = OncomingTraffic(south, norths)..traffic.density = .6;
      final p = south.at(s);
      final player = CarState()..position = p.position + p.right * 90;
      final passed = <int>{}, waits = <int, double>{};
      var longest = 0.0;
      for (var i = 0; i < 20 * 150; i++) {
        traffic.update(.05, player, s);
        for (final c in traffic.cars) {
          if ((c.position - p.position).length > 150) continue;
          passed.add(c.id);
          final w = c.speed < 1 ? (waits[c.id] ?? 0) + .05 : 0.0;
          waits[c.id] = w;
          longest = math.max(longest, w);
        }
      }
      // ignore: avoid_print
      print('${s.round()}: ${passed.length} passed, longest stop $longest');
      expect(passed.length, greaterThan(3), reason: 'nobody passes $s');
      // Where two lanes become one a car may wait for a gap.
      expect(longest, lessThan(12), reason: 'someone stands at $s');
    }
  }, skip: skip);
}
