import 'dart:math' as math;

import '../../core/contracts.dart';
import '../../core/features.dart';

/// Temporary route fixture. Coordinates deliberately far from the origin to
/// exercise the same local transforms as the UTM route.
const datum = V3(71300, 93, -192800);

class SampleRoad implements RoadModel {
  @override
  double get length => 2304;
  final features = RoadFeatures.fromJson({
    'bridges': [
      {
        'name': 'Bixby Creek Bridge',
        'start': 540,
        'end': 758,
        'height': 78,
        'type': 'arch',
      },
      {
        'name': 'San Carpoforo Creek',
        'start': 885,
        'end': 971,
        'height': 10,
        'type': 'beam',
      },
    ],
    'tunnels': [
      {'name': 'Tom Lantos', 'start': 1120, 'end': 1350},
      {'name': 'MacArthur', 'start': 1490, 'end': 1610},
    ],
    'places': [
      {
        's': 4780,
        'name': 'Carmel',
        'description': 'The town sits above the beach.',
      },
      {
        's': 40150,
        'name': 'Big Sur',
        'description': 'The road turns inland along the river.',
      },
    ],
    'turnouts': [
      {'s': 339, 'side': 1},
    ],
    'postmiles': [
      {'start': 0, 'end': 2304, 'county': 'MON', 'mile': 62.5},
    ],
    'towns': [
      {'name': 'San Francisco', 'start': 1700, 'end': 1910},
      {'name': 'Cambria', 'start': 1940, 'end': 2160},
    ],
    'guardRails': [
      {'start': 74, 'end': 307, 'side': 1},
      {'start': 206, 'end': 301, 'side': -1},
      {'start': 387, 'end': 533, 'side': 1},
      {'start': 760, 'end': 880, 'side': 'both'},
      {'start': 975, 'end': 1080, 'side': 1},
    ],
    'buildings': [
      for (final side in [-1, 1])
        for (var i = 0; i < 21; i++) _house(side, 1714 + i * 9.0, i, true),
      for (final side in [-1, 1])
        for (var i = 0; i < 11; i++) _house(side, 1958 + i * 17.0, i, false),
    ],
  })..beaches = [(520, 'Sample Beach')];

  static Map<String, Object> _house(int side, double s, int i, bool city) {
    final x = datum.x + side * ((city ? 8.8 : 10.5) + (i * 13 % 5) * .36),
        z = datum.z - s;
    final w = city ? 8.73 : 12.0, d = side * (city ? 14.0 : 9.3);
    return {
      's': s,
      'height': city
          ? 9.8 - (i % 4 == 0 ? 3 : 0) + i % 3 * .25
          : 4.6 + i % 2 * 2.9,
      'polygon': [
        [x, z],
        [x + d, z],
        [x + d, z - w],
        [x, z - w],
      ],
      'city': city,
      'pitched': !city && i % 4 != 1,
      'roofColor': [0x71665f, 0x8c5a41, 0x6d7376, 0x805443][i % 4],
    };
  }

  static double _phase(double s) =>
      (s - 240).clamp(0.0, 228.0) * (2 * math.pi / 228);
  static double _x(double s) => 12.8 * (1 - math.cos(_phase(s)));
  @override
  RoadPoint at(double s) {
    final town = features.towns.contains(s);
    final divided = s >= 380 && s < 510 || s >= 1012 && s < 1420;
    final slope = 12.8 * 2 * math.pi / 228 * math.sin(_phase(s));
    final curvature = s >= 240 && s < 468
        ? .00972 * math.cos(_phase(s)) / math.pow(1 + slope * slope, 1.5)
        : 0.0;
    return RoadPoint(
      s: s,
      position: datum + V3(_x(s), 0, -s),
      heading: math.atan(slope),
      grade: 0,
      curvature: curvature,
      bank: 0,
      lanesSouth: divided ? 2 : 1,
      lanesNorth: divided ? 0 : 1,
      laneWidth: 3.5,
      shoulder: .55,
      speedLimit: (town ? 30 : 55) * .44704,
      kind: features.bridges.contains(s)
          ? RoadKind.bridge
          : features.tunnels.contains(s)
          ? RoadKind.tunnel
          : town
          ? RoadKind.town
          : RoadKind.open,
      divided: divided,
    );
  }

  @override
  double project(double x, double z, {double? hint}) =>
      (datum.z - z).clamp(0, length);

  double ground(double x, double z) {
    final s = datum.z - z;
    return datum.y + height(x - datum.x, s);
  }

  double height(double x, double s) {
    final d = (x - _x(s)).abs();
    final town = s > 1670 && s < 2200;
    final flat = town
        ? 31.0
        : s >= 1012 && s < 1420 && x < 0
        ? 22.0
        : 6.3;
    final u = math.max(0.0, d - flat);
    // Keep short-wavelength relief near the cut, and let broad ridges
    // dominate the skyline. The canyon opens out on the seaward side.
    final seaward = x > 0
        ? 1 - .93 * ((1 - (s - 757).abs() / 330) * 4).clamp(0.0, 1.0)
        : 1;
    final hills =
        (.34 +
                .12 * math.sin(s / 86 + x / 94) +
                .13 * math.cos(x / 79 - s / 121)) *
            math.min(u, 270) *
            seaward +
        (.11 * math.sin(s / 31 + x / 23) + .068 * math.cos(s * .15 + x * .11)) *
            math.min(u, 29);
    final t = s < 666 ? (s - 540) / 252 : .5 + (s - 666) / 184;
    final canyon = s > 540 && s < 758
        ? math.pow(math.sin(math.pi * t), 1.3).toDouble() * 73.0
        : s > 885 && s < 971
        ? math.sin(math.pi * (s - 885) / 86) * 13.0
        : 0.0;
    var roof = 0.0;
    for (final (start, end) in const [(1120, 1350), (1490, 1610)]) {
      final distance = math.min((s - start).abs(), (s - end).abs());
      if (s >= start && s <= end) {
        roof = 7.65 + math.min(25.0, distance * .7);
        break;
      }
      if (distance < 22) {
        final cut = start == 1120 && x < 0 ? 18.9 : 5.94;
        roof =
            7.65 *
            ((d - cut) / (.58 + distance * .44)).clamp(0.0, 1.0) *
            (1 - distance / 22);
      }
    }
    return hills - canyon + roof - .074;
  }
}
