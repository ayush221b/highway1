@Tags(['route'])
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/world/roadside/house_plan.dart';
import 'package:highway1/world/street/town_data.dart';

void main() {
  test('a tree top is not a roof', () {
    (double, double) of(Occupancy use, double w, double r, [int levels = 0]) =>
        HousePlan.believable(use, w, r, levels: levels);
    expect(of(Occupancy.house, 28, 31).$1, lessThan(6));
    expect(of(Occupancy.house, 28, 31).$2, lessThan(9.5));
    expect(of(Occupancy.house, 5.4, 7), (5.4, 7.0));
    expect(of(Occupancy.house, 2.1, 0), (2.7, 0.0));
    expect(of(Occupancy.house, 9.2, 0, 3), (9.2, 0.0));
    expect(of(Occupancy.motel, 28, 0), (6.2, 0.0));
    // The floors in the survey come from the same reading as the height.
    expect(of(Occupancy.house, 25, 25.4, 8).$1, lessThan(6));
    expect(of(Occupancy.motel, 28, 0, 9), (6.2, 0.0));
    expect(of(Occupancy.motel, 13.7, 0, 4), (13.7, 0.0));
    expect(of(Occupancy.industrial, 34, 0, 11), (34.0, 0.0));
    expect(of(Occupancy.church, 9, 12), (9.0, 12.0));
    expect(HousePlan.believable(Occupancy.house, 12, 0, city: true), (
      12.0,
      0.0,
    ));
  });

  final dir = Directory('${Platform.environment['ROUTE'] ?? 'route_data'}/n');
  final towns = File('${dir.parent.path}/towns.json');
  test('every lot on the coast reads, with a height it could have', () {
    final names = houseTowns(towns.readAsBytesSync());
    var lots = 0, tall = 0;
    final low = <String>[];
    for (final f in dir.listSync().whereType<File>()) {
      if (!f.path.endsWith('.bl')) continue;
      final bytes = f.readAsBytesSync();
      expect(HousePlan.mapped(bytes), isTrue);
      final plans = HousePlan.decode(bytes, V3.zero, names).toList();
      // The planting check reads the same lots with its own reader.
      expect(StreetBuilding.unpack(bytes, 0, 0).length, plans.length);
      for (final p in plans) {
        lots++;
        final small =
            p.use == Occupancy.house ||
            p.use == Occupancy.row ||
            p.use == Occupancy.barn;
        final floors = p.wall / math.max(1, p.levels);
        if (floors < 1.9)
          low.add('${p.use.name} ${p.district.name} ${p.wall} ${p.levels}');
        if (names[bytes[18]]?.name == 'San Francisco') continue;
        if (small && p.wall > 11) tall++;
      }
    }
    expect(lots, greaterThan(70000));
    // Only San Francisco keeps its measured tall houses.
    expect(low, isEmpty);
    expect(tall, 0);
  }, skip: towns.existsSync() ? false : 'needs the town data');
}
