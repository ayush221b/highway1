import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/core/road_line.dart';
import 'package:highway1/world/clearance.dart';
import 'package:highway1/world/tree_data.dart';

import 'core_test.dart' show straight;
import 'support/clear_route.dart' show AuditStand, scannedBounds;
import 'support/route_ground.dart' show loadRoads;

void main() {
  final bounds = scannedBounds();
  final road = straight(count: 200);
  final rules = Clearance([road], RoadFeatures(bridges: [RoadBridge(80, 160)]));
  final p = road.at(120);
  final foot = p.position - const V3(0, 12, 0);
  final edge = foot + p.right * Pavement.of(p).right;

  test(
    'both scanned variants, their portraits and their posts clear decks',
    () {
      for (final model in TreeModel.values) {
        final stand = AuditStand(bounds, rules);
        final width = 14 * model.width;
        final shape = bounds.footprint(model, foot, 14, width);
        if (model == TreeModel.shrub) {
          stand.plant(model, foot.x, foot.y, foot.z, 14, 0, width, 1, .5, 0);
          expect(stand.shrubs, 0);
          continue;
        }
        expect(shape.crown, greaterThanOrEqualTo(width * .5));
        if (model == TreeModel.cypress) {
          // The long leaning side extends farther than half the mapped width.
          expect(shape.crown, greaterThan(14));
        }
        for (final d in [0.0, shape.crown + 1.99, shape.crown + 2.25]) {
          final q = edge + p.right * d;
          final post = stand.plant(
            model,
            q.x,
            q.y,
            q.z,
            14,
            1,
            width,
            1,
            .5,
            0,
          );
          if (d < shape.crown + 2) {
            expect(post, isNull, reason: '$model at $q');
            expect(stand.stems, isEmpty);
          } else {
            expect(post!.radius, model.radius(14));
            expect(post.high, closeTo(q.y + 14, .01));
            expect(stand.stems.single.x, post.x);
            expect(stand.stems.single.z, post.z);
          }
        }
        final short = stand.plant(
          model,
          foot.x,
          foot.y,
          foot.z,
          5,
          0,
          5 * model.width,
          1,
          .5,
          0,
        );
        expect(short!.high, lessThan(p.position.y - 2));
      }
    },
  );

  test('a moved street tree and its trunk share the new sidewalk position', () {
    final stand = AuditStand(bounds, rules);
    final at = road.at(44);
    final curb = at.position + at.right * Pavement.of(at).right;
    final trunk = stand.plant(
      TreeModel.plane,
      curb.x,
      curb.y,
      curb.z,
      7,
      0,
      4.5,
      1,
      .5,
      0,
      well: 1,
      ground: (_, _) => curb.y,
      suitable: (p) => (p - curb).dot(at.right) > 1,
    );
    final drawn = stand.stems.single;
    expect((drawn - curb).length, inInclusiveRange(1, 4));
    expect(trunk!.x, drawn.x);
    expect(trunk.z, drawn.z);
    expect(trunk.high, closeTo(drawn.y + 7, .01));
  });

  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  test(
    'the Golden Gate approach rejects full-size scanned trees at deck height',
    () {
      final (south, norths) = loadRoads(dir);
      final features = RoadFeatures.parse(
        File('$dir/features.json').readAsStringSync(),
        road: south,
      );
      final stand = AuditStand(bounds, Clearance([south, ...norths], features));
      final here = south.at(2644);
      for (final model in TreeModel.values) {
        final at = here.position - const V3(0, 8, 0);
        expect(
          stand.plant(
            model,
            at.x,
            at.y,
            at.z,
            15,
            .8,
            15 * model.width,
            1,
            .5,
            0,
          ),
          isNull,
        );
      }
      expect(stand.stems, isEmpty);
      expect(stand.shrubs, 0);
    },
    skip: File('$dir/features.json').existsSync() ? false : 'needs route data',
  );
}
