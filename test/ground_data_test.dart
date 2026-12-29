@Tags(['route'])
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/world/street/street_graph.dart';

import 'support/route_ground.dart';
import 'support/street_grass.dart';
import 'support/street_scene.dart';

/// A median standing on a highway signal's stop line or crosswalk.
bool raisedOver(StreetGraph graph, StreetSurfaceHit hit, V3 p, V3 along) {
  if (hit.part != StreetPart.median) return false;
  for (final s in graph.signals) {
    for (final stop in s.stopLines) {
      if (stop.approachDir.dot(along).abs() < .9) continue;
      final d = p - stop.stopPos, past = d.dot(stop.approachDir);
      if (past > -.3 && past < 3.4 && d.length < 12) return true;
    }
  }
  return false;
}

void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  final skip = File('$dir/towns.json').existsSync() ? false : 'needs road data';

  // The first beaches cut the hills behind them down to 40 m: squares of
  // ground stood hundreds of metres apart, and no other test noticed.
  test('every square of ground meets its neighbours', () {
    final edges = <(int, int), (Uint16List, Uint16List)>{};
    final tiles = <(int, int), Uint16List>{};
    for (final f in Directory('$dir/n').listSync()) {
      if (!f.path.endsWith('.h')) continue;
      final at = f.uri.pathSegments.last.split('.').first.split('_');
      final h = (f as File).readAsBytesSync().buffer.asUint16List();
      tiles[(int.parse(at[0]), int.parse(at[1]))] = Uint16List.fromList([
        for (var i = 0; i < 513; i++) h[i],
        for (var i = 0; i < 513; i++) h[i * 513],
      ]);
      edges[(int.parse(at[0]), int.parse(at[1]))] = (
        Uint16List.fromList([for (var i = 0; i < 513; i++) h[i * 513 + 512]]),
        Uint16List.sublistView(h, 512 * 513),
      );
    }
    expect(tiles.length, greaterThan(1000));
    final apart = <String>[];
    edges.forEach((k, e) {
      for (final (other, mine, from) in [
        ((k.$1 + 1, k.$2), e.$1, 513),
        ((k.$1, k.$2 + 1), e.$2, 0),
      ]) {
        final next = tiles[other];
        if (next == null) continue;
        var gap = 0;
        for (var i = 0; i < 513; i++) {
          gap = math.max(gap, (mine[i] - next[from + i]).abs());
        }
        if (gap > 0) apart.add('$k and $other: ${gap * .025} m');
      }
    });
    expect(apart, isEmpty);
  }, skip: skip);

  // 2016 laser survey: 103.9 m, falling 2% to 102.7 m at the tunnel.
  test('the bridges at Devil’s Slide are as high as the real ones', () {
    final (south, norths) = loadRoads(dir);
    for (final (s, y) in [
      (31320.0, 103.9),
      (31352.0, 103.3),
      (31376.0, 102.7),
    ]) {
      expect(south.at(s).position.y, closeTo(y, .4));
    }
    for (var s = 31064.0; s < 32640; s += 40) {
      final p = south.at(s).position;
      final other = norths.firstWhere((r) => r.passesNear(p.x, p.z));
      final q = other.at(other.project(p.x, p.z)).position;
      expect(q.y, closeTo(p.y, 1), reason: 'at $s m');
    }
  }, skip: skip);

  test(
    'no ground shows through the streets, and Geary has a median',
    () {
      final scene = StreetScene(dir), grass = Grass(scene);
      for (final key in const [
        (45, -178), (46, -178), (44, -178), // Geary Boulevard
        (44, -184), (45, -173), (48, -144), (49, -142), (108, -10),
      ]) {
        scene.load(key);
        grass.tile(key);
      }
      expect(grass.checked, greaterThan(500000));
      expect(grass.shown, lessThan(4), reason: '${grass.report()}');

      scene.load((45, -178));
      final halves = [
        for (final s in scene.graphs[(45, -178)]!.segments)
          if (s.street.name == 'Geary Boulevard' && s.street.oneWay) s,
      ];
      var between = 0, raised = 0;
      for (final a in halves) {
        if (a.forward.x < 0) continue;
        for (var u = 1.0; u < a.length; u += 1.5) {
          final e = a.pointAt(u, -a.street.halfWidth);
          for (final b in halves) {
            if (b.forward.dot(a.forward) > -.9) continue;
            final d = e - b.start, along = d.dot(b.forward);
            final gap = -d.dot(b.right) - b.street.halfWidth;
            if (along < 0 || along > b.length || gap < .3 || gap > 4.4) {
              continue;
            }
            final m = e - a.right * (gap / 2);
            final hit = StreetGraph.surfaceOn(scene.graphs, m.x, m.z);
            expect(hit, isNotNull, reason: 'bare ground at $m');
            between++;
            if (raisedOver(scene.graphs[(45, -178)]!, hit!, m, a.forward)) {
              fail('kerb on the crosswalk at $m');
            }
            if (hit.part == StreetPart.median) raised++;
            break;
          }
        }
      }
      expect(between, greaterThan(100));
      expect(raised, greaterThan(between ~/ 3));
      expect(raised, lessThan(between), reason: 'crossings stay level');
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
