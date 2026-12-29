import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/core/road_line.dart';
import 'package:highway1/world/clearance.dart';
import 'package:highway1/world/landmark_blocks.dart';
import 'package:highway1/world/street/street_graph.dart';
import 'package:highway1/world/street/street_layout.dart';
import 'package:highway1/world/street/town_data.dart';

import 'core_test.dart' show straight;

void main() {
  final road = straight(count: 200);
  final here = road.at(120);
  final deck = Clearance([road], RoadFeatures(bridges: [RoadBridge(80, 160)]));
  final centre = here.position;
  test('objects below a deck have a top, and crowns need two metres', () {
    final below = centre - const V3(0, 12, 0);
    expect(deck.canStand(Footprint(below, .2, 6, crown: 3)), isTrue);
    expect(deck.canStand(Footprint(below, .2, 14, crown: 3)), isFalse);
    final edge = below + here.right * Pavement.of(here).right;
    expect(
      deck.canStand(Footprint(edge + here.right * 4.9, .2, 14, crown: 3)),
      isFalse,
    );
    expect(
      deck.canStand(Footprint(edge + here.right * 5.2, .2, 14, crown: 3)),
      isTrue,
    );
  });
  test('a fence cannot cross between clear endpoints', () {
    expect(
      deck.canStand(
        Footprint.polygon(
          boxAt(centre, here.right, 18, .1, centre.y - 1, centre.y + 2),
        ),
      ),
      isFalse,
    );
  });
  test('a rejected bin moves to a walk within four metres or stays out', () {
    final edge = centre + here.right * Pavement.of(here).right;
    for (final d in [1.0, 4.0]) {
      final point = edge - here.right * d;
      final result = deck.place(
        'bin',
        Footprint(point, .3, 1),
        ground: (_, _) => centre.y,
        suitable: (p) => (p - edge).dot(here.right) > .5,
      );
      if (d == 4) {
        expect(result, isNull);
      } else {
        expect((result!.base - point).length, lessThanOrEqualTo(4));
        expect(deck.canStand(result), isTrue);
      }
    }
    expect((deck.moved, deck.dropped), (1, 1));
  });
  test('landmarks split side streets before routing, trams and parking', () {
    final tile = StreetTile.parse(0, 0, '''{"streets":[
      {"w":10.4,"park":[1,1],"tram":1,"p":[100,100,225,100,260,100,400,100]},
      {"hw":1,"p":[100,102,400,102]}
    ]}''');
    final policy = Clearance([], RoadFeatures());
    const center = V3(250, 0, 100);
    const right = V3(1, 0, 0);
    final block = boxAt(center, right, 30, 10, 0, 5);
    final original = StreetGraph.build(tile);
    policy.addStreets(original);
    expect(policy.canStand(Footprint.polygon(block)), isFalse);
    final site = LandmarkSite('pier', {
      'x': 250.0,
      'y': 0.0,
      'z': 100.0,
      'turn': 0.0,
      'ground': 'land',
      'radius': 32,
      'reach': 500,
    });
    expect(site.fit(policy, [block]), isTrue);
    expect(policy.dropped, 0);
    policy.dropStreets(original);
    policy.landmarks.add(site, block);
    policy.landmarks.add(
      site,
      boxAt(const V3(200, 0, 100), right, 25, 8, 0, 5),
    );
    policy.landmarks.add(site, boxAt(const V3(330, 0, 100), right, 5, 8, 0, 5));
    final clipped = StreetGraph.build(tile, landmarks: policy.landmarks);
    policy.addStreets(clipped);
    expect(policy.canStand(Footprint.polygon(block)), isTrue);
    expect(
      clipped.segments.where((s) => s.street.isHighway).single.length,
      300,
    );
    final routes = clipped.segments.where((s) => !s.street.isHighway).toList();
    expect(routes, hasLength(3));
    expect(routes.first.end.x, lessThan(172));
    expect(routes[1].start.x, greaterThan(283));
    expect(routes[1].end.x, lessThan(322));
    expect(routes.last.start.x, greaterThan(338));
    expect(clipped.tramRoutes, hasLength(3));
    var parked = 0;
    for (final slot in clipped.parkedCars) {
      final x = slot.position.x;
      expect(x < 175 || x > 280 && x < 325 || x > 335, isTrue);
      if (parkedBlock(slot, 0, policy) != null) parked++;
    }
    expect(parked, greaterThan(0));
    const driveway = ParkedSlot(
      position: center,
      heading: 0,
      model: 0,
      color: 0,
      length: 4.5,
      halfWidth: 1,
      inDriveway: true,
    );
    expect(parkedBlock(driveway, 0, policy), isNull);
  });
}
