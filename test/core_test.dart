import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/game_log.dart';
import 'package:highway1/core/road_line.dart';

/// A straight road heading south with lanes that change part-way.
RoadLine straight({int count = 400, int Function(int i)? south}) {
  const fields = [
    ('x', 'float64', 0), ('z', 'float64', 8), ('y', 'float32', 16), //
    ('heading', 'float32', 20), ('grade', 'float32', 24),
    ('curvature', 'float32', 28), ('bank', 'float32', 32),
    ('laneWidth', 'float32', 36), ('shoulder', 'float32', 40),
    ('speedLimit', 'float32', 44), ('lanesSouth', 'uint8', 48),
    ('lanesNorth', 'uint8', 49),
    ('kind', 'uint8', 50),
    ('divided', 'uint8', 51),
  ];
  final d = ByteData(count * 52);
  for (var i = 0; i < count; i++) {
    final o = i * 52;
    d
      ..setFloat64(o, 1000, Endian.little)
      ..setFloat64(o + 8, i * 4.0, Endian.little)
      ..setFloat32(o + 16, 10, Endian.little)
      ..setFloat32(o + 36, 3.5, Endian.little)
      ..setFloat32(o + 40, 1, Endian.little)
      ..setFloat32(o + 44, 24, Endian.little)
      ..setUint8(o + 48, south?.call(i) ?? 1)
      ..setUint8(o + 49, 1);
  }
  return RoadLine.parse(d, {
    'count': count, 'step': 4, 'stride': 52, //
    'fields': [
      for (final (n, t, o) in fields) {'name': n, 'type': t, 'offset': o},
    ],
  });
}

class Flat implements OpenGround {
  @override
  double? height(double x, double z) => 2;
  @override
  V3 normal(double x, double z) => const V3(0, 1, 0);
  @override
  SurfaceKind kind(double x, double z) => SurfaceKind.grass;
}

void main() {
  test('the road knows its direction and finds the nearest place', () {
    final r = straight();
    expect(r.at(500).heading, closeTo(math.pi, 1e-6));
    expect(r.at(500).right.x, closeTo(-1, 1e-6));
    expect(r.project(1003, 640), closeTo(640, .01));
    expect(r.project(1003, 700, hint: 640), closeTo(700, .01));
  });

  test('a hint from before a long jump does not trap the search', () {
    final r = straight(count: 5000);
    expect(r.project(1000, 19000, hint: 40), closeTo(19000, .01));
  });

  test('a short turn pocket does not widen the road', () {
    final r = straight(south: (i) => i > 150 && i < 170 ? 2 : 1);
    expect(r.at(640).lanesSouth, 1);
    expect(r.at(640).rightLanes, closeTo(3.5, .01));
  });

  test('a lane that begins tapers in rather than appearing', () {
    final r = straight(south: (i) => i > 200 ? 2 : 1);
    var widest = 0.0;
    for (var s = 0.0; s < r.length - 4; s += 4) {
      widest = math.max(
        widest,
        (r.at(s + 4).rightLanes - r.at(s).rightLanes).abs(),
      );
    }
    expect(r.at(1500).rightLanes, closeTo(7, .01));
    expect(widest, lessThan(.3));
  });

  test('wheels feel pavement on the road and ground beside it', () {
    final s = DriveSurface([straight()], Flat());
    final on = s.sample(998, 400, 10), off = s.sample(960, 400, 10);
    expect(on.kind, SurfaceKind.asphalt);
    expect(on.height, closeTo(10, .05));
    expect(off.kind, SurfaceKind.grass);
    expect(off.height, 2);
  });

  test('the log keeps the latest events and survives bad storage', () {
    String? saved = 'not json';
    final log = LocalLog(
      () => saved,
      (v) => saved = v,
      now: () => DateTime(2026),
    );
    for (var i = 0; i < LocalLog.keep + 5; i++) {
      log.event('crash', {'n': i});
    }
    expect(log.events.length, LocalLog.keep);
    expect(
      LocalLog(() => saved, (_) => throw StateError('full')).events.last['n'],
      LocalLog.keep + 4,
    );
    LocalLog(() => null, (_) => throw StateError('full')).event('drive_start');
  });

  test('a kerb lifts the wheels onto the sidewalk that is drawn there', () {
    final r = straight();
    r.kind.fillRange(0, r.count, RoadKind.town.index.toDouble());
    r.speedLimit.fillRange(0, r.count, 15);
    for (var i = 0; i < r.count; i++) {
      r.z[i] -= 60000;
    }
    final road = DriveSurface([r], Flat());
    final p = r.at(400), edge = Pavement.of(p).right;
    double at(double off) {
      final v = p.position + p.right * off;
      return road.sample(v.x, v.z, p.position.y).height -
          DriveSurface.heightAcross(p, math.min(off, edge));
    }

    expect(at(edge - .1), closeTo(0, 1e-9));
    expect(at(edge + .1), inInclusiveRange(.05, .12));
    expect(at(edge + 1), closeTo(.17, .01));
    expect(at(edge + 2.8), closeTo(.19, .01));
    expect(at(edge + 3.2), lessThan(0));
  });
}
