import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/world/thin.dart';

/// A mesh being put together: corners that fall in the same place are one.
class _Mesh {
  final points = <V3>[];
  final quads = <int>[];

  int corner(V3 p) {
    final i = points.indexWhere((q) => (q - p).length < 1e-6);
    if (i >= 0) return i;
    points.add(p);
    return points.length - 1;
  }

  void face(V3 a, V3 b, V3 c, [V3? d]) =>
      quads.addAll([a, b, c, d ?? c].map(corner));

  /// The sides between two rings, as tool/landmarks/mesh.py makes them.
  void skin(List<V3> low, List<V3> high, {bool lids = false}) {
    for (var i = 0; i < low.length; i++) {
      final j = (i + low.length - 1) % low.length;
      face(low[j], low[i], high[i], high[j]);
    }
    if (!lids) return;
    for (final ring in [low, high]) {
      for (var i = 2; i < ring.length; i++) {
        face(ring[0], ring[i - 1], ring[i]);
      }
    }
  }

  Bars get bars => Bars.find(points, quads);
}

List<V3> _ring(V3 at, double x, double z, [int sides = 4]) => [
  for (var i = 0; i < sides; i++)
    at +
        (sides == 4
            ? V3(
                const [-.5, .5, .5, -.5][i] * x,
                0,
                const [-.5, -.5, .5, .5][i] * z,
              )
            : V3(
                math.cos(i * 2 * math.pi / sides) * x / 2,
                0,
                math.sin(i * 2 * math.pi / sides) * z / 2,
              )),
];

/// The batches of a landmark: corners, and four for each face.
Iterable<(List<V3>, List<int>)> _landmark(String name) sync* {
  final data = File('assets/world/landmarks/$name.bin')
      .readAsBytesSync()
      .buffer
      .asByteData();
  const le = Endian.little;
  final f = [for (var i = 0; i < 6; i++) data.getFloat32(4 + i * 4, le)];
  var at = 36, left = data.getUint32(32, le);
  for (var i = data.getUint32(28, le); i > 0; i--) {
    at += 1 + 4 * (2 + 2 * data.getUint8(at));
  }
  while (left > 0) {
    final n = data.getUint16(at, le), faces = data.getUint16(at + 2, le);
    at += 4;
    final points = [
      for (var i = 0; i < n; i++, at += 6)
        V3(
          f[0] + f[3] * data.getUint16(at, le),
          f[1] + f[4] * data.getUint16(at + 2, le),
          f[2] + f[5] * data.getUint16(at + 4, le),
        ),
    ];
    final quads = <int>[];
    for (var i = 0; i < faces; i++, at += 9) {
      for (var k = 0; k < 4; k++) {
        quads.add(data.getUint16(at + k * 2, le));
      }
    }
    yield (points, quads);
    left -= faces;
  }
}

void main() {
  test('a rope of four sides is one bar with its true size', () {
    final m = _Mesh()
      ..skin(
        _ring(const V3(3, 0, 5), .3, .16),
        _ring(const V3(3, 40, 5), .3, .16),
        lids: true,
      );
    final bars = m.bars, bar = bars.all.single;
    expect((bar.b.at - bar.a.at).length, closeTo(40, 1e-6));
    expect(bar.a.at.x, closeTo(3, 1e-6));
    expect(bar.a.side.length, closeTo(.15, 1e-6));
    expect(bar.a.other, closeTo(.08, 1e-6));
    expect((bar.round, bar.flat), (false, false));
    // Its sides and its lids, so that nothing is left hanging in the air.
    for (var i = 0; i < m.quads.length ~/ 4; i++) {
      expect(bars.of(i), same(bar));
      for (var k = 0; k < 4; k++) {
        final p = m.quads[i * 4 + k];
        expect((bars.middle(bar, p) - m.points[p]).length, closeTo(.17, 1e-6));
      }
    }
  });

  test(
    'a cable is round, a slat is flat, and a tapered post has two sizes',
    () {
      final cable = _Mesh()
        ..skin(
          _ring(V3.zero, .92, .92, 8),
          _ring(const V3(0, 15, 0), .92, .92, 8),
        );
      expect(cable.bars.all.single.round, isTrue);
      // Across its flats, which is what shows most of the time.
      expect(cable.bars.all.single.wide, closeTo(.85, .01));

      final slat = _Mesh()
        ..face(
          V3.zero,
          const V3(.1, 0, 0),
          const V3(.1, 1.05, 0),
          const V3(0, 1.05, 0),
        );
      final flat = slat.bars.all.single;
      expect(flat.flat, isTrue);
      expect(flat.a.side.length, closeTo(.05, 1e-6));

      final post = _Mesh()
        ..skin(_ring(V3.zero, .3, .2), _ring(const V3(0, 9, 0), .1, .04));
      final bar = post.bars.all.single;
      final (low, high) = bar.a.at.y < 1 ? (bar.a, bar.b) : (bar.b, bar.a);
      expect(low.side.length, closeTo(.15, 1e-6));
      expect(high.side.length, closeTo(.05, 1e-6));
      expect(high.other, closeTo(.02, 1e-6));
    },
  );

  test('a collar goes with its cable, a lamp beside it stays', () {
    final m = _Mesh();
    for (var i = 0; i < 3; i++) {
      m.skin(
        _ring(V3(0, i * 15.0, 0), .92, .92, 8),
        _ring(V3(0, i * 15 + 15.0, 0), .92, .92, 8),
      );
    }
    final cables = m.quads.length ~/ 4;
    m.skin(
      _ring(const V3(0, 14.64, 0), 1.09, 1.09, 8),
      _ring(const V3(0, 15.36, 0), 1.09, 1.09, 8),
      lids: true,
    );
    final collar = m.quads.length ~/ 4;
    m.skin(
      _ring(const V3(0, 29.8, 0), 1, .5),
      _ring(const V3(0, 30.2, 0), 1, .5),
      lids: true,
    );
    final bars = m.bars;
    expect(bars.all.where((b) => !b.collar), hasLength(3));
    final ring = bars.all.singleWhere((b) => b.collar);
    for (var i = 0; i < m.quads.length ~/ 4; i++) {
      final bar = bars.of(i);
      if (i < cables) {
        expect(bar!.collar, isFalse);
      } else if (i < collar) {
        expect(bar, same(ring));
        expect(
          (bars.middle(ring, m.quads[i * 4]) - const V3(0, 15, 0)).length,
          closeTo(0, 1e-6),
        );
      } else {
        expect(bar, isNull);
      }
    }
  });

  test('walls, slab edges and stubs stay in the mesh', () {
    // The narrow edges of a roof meet its wide faces.
    final slab = _Mesh()
      ..skin(
        _ring(V3.zero, 57, 10),
        _ring(const V3(0, .3, 0), 57, 10),
        lids: true,
      );
    expect(slab.bars.all, isEmpty);
    // Sixteen narrow walls round a tower ten metres across.
    final tower = _Mesh()
      ..skin(_ring(V3.zero, 10, 10, 16), _ring(const V3(0, 30, 0), 10, 10, 16));
    expect(tower.bars.all, isEmpty);
    final stub = _Mesh()
      ..skin(_ring(V3.zero, .5, .5), _ring(const V3(0, 1, 0), .5, .5));
    expect(stub.bars.all, isEmpty);
  });

  test('pieces of a long rail that share their ends are one bar each', () {
    final rail = _Mesh();
    List<V3> at(double z) => [
      V3(-.07, 1, z),
      V3(-.07, 1.1, z),
      V3(.07, 1.1, z),
      V3(.07, 1, z),
    ];
    for (var i = 0; i < 5; i++) {
      rail.skin(at(i * 15.0), at(i * 15.0 + 15));
    }
    final bars = rail.bars;
    expect(bars.all, hasLength(5));
    expect({for (var i = 0; i < 20; i++) bars.of(i)}, hasLength(5));
  });

  test('the Golden Gate gives up its ropes and railings, not its towers', () {
    var slats = 0, cables = 0, collars = 0, others = 0;
    var tallest = 0.0;
    for (final (points, quads) in _landmark('gate0')) {
      for (final bar in Bars.find(points, quads).all) {
        bar.collar
            ? collars++
            : bar.flat
            ? slats++
            : bar.round
            ? cables++
            : others++;
        expect(bar.wide, lessThanOrEqualTo(Bars.widest.first));
        if (bar.wide < .2) {
          tallest = math.max(tallest, (bar.a.at.y - bar.b.at.y).abs());
        }
      }
    }
    // 28 slats a stretch, 176 stretches, two sides.
    expect(slats, closeTo(28 * 176 * 2, 20));
    // 130 lengths of cable on each side.
    expect(cables, closeTo(260, 6));
    // One at each joint.
    expect(collars, closeTo(254, 12));
    expect(others, greaterThan(6000));
    // The ropes next to the towers hang from 227 m down to the road.
    expect(tallest, greaterThan(120));
  });

  test('the farthest are drawn first, seen from anywhere', () {
    final posts = [for (var i = 0; i < 700; i++) V3(0, 0, (i * 37 % 700) * 4)];
    for (final eye in const [V3(9, 5, -50), V3(9, 5, 3000), V3(9, 5, 1400)]) {
      final order = Strips.farthestFirst(posts, eye);
      expect(order.toSet(), hasLength(posts.length));
      final far = [for (final i in order) (posts[i] - eye).length];
      final most = far.reduce(math.max);
      for (var i = 1; i < far.length; i++) {
        expect(far[i], lessThan(far[i - 1] + most / 1000));
      }
    }
    expect(Strips.farthestFirst(const [], V3.zero), isEmpty);
  });

  test('every landmark comes apart at every level', () {
    final names = [
      for (final file in Directory('assets/world/landmarks').listSync())
        if (file.uri.pathSegments.last.split('.') case [final name, 'bin'])
          name,
    ];
    expect(names.length, greaterThan(80));
    for (final name in names) {
      final level = int.parse(name[name.length - 1]);
      for (final (points, quads) in _landmark(name)) {
        final bars = Bars.find(points, quads, level: level);
        for (var i = 0; i < quads.length ~/ 4; i++) {
          final bar = bars.of(i);
          if (bar == null) continue;
          for (var k = 0; k < 4; k++) {
            final p = quads[i * 4 + k];
            final away = (bars.middle(bar, p) - points[p]).length;
            expect(away, lessThan(bar.wide), reason: '$name face $i');
          }
        }
      }
    }
  });

  test('a pixel is as large as the picture makes it', () {
    // 60 degrees on 1000 pixels: 1.155 m of view a metre away.
    expect(Thin.pixelOf(60, 1000), closeTo(.0011547, 1e-6));
    expect(Thin.pixelOf(60, 500), closeTo(2 * Thin.pixelOf(60, 1000), 1e-9));
    expect(Thin.pixelOf(60, 0), greaterThan(0));
  });

  test(
    'strips grow past their first room and leave out what has no length',
    () {
      final strips = Strips(capacity: 2);
      for (var i = 0; i < 5; i++) {
        strips.add(
          (at: V3(0, i * 1.0, 0), side: const V3(.1, 0, 0), other: .1),
          (at: V3(0, i + 1.0, 0), side: const V3(.1, 0, 0), other: .1),
        );
      }
      strips.add(
        (at: V3.zero, side: const V3(.1, 0, 0), other: .1),
        (at: V3.zero, side: const V3(.1, 0, 0), other: .1),
      );
      expect(strips.count, 5);
    },
  );
}
