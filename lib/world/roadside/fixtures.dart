import 'dart:math' as math;

import '../../core/contracts.dart';
import '../../core/features.dart';
import '../../core/solids.dart';
import '../clearance.dart';
import 'placement.dart';

/// The renderer and contact index consume one decision for each fixture.
class Fixtures {
  Fixtures(
    RoadModel road,
    RoadFeatures features,
    double a,
    double b, {
    Clearance? clearance,
    GroundHeight? ground,
  }) {
    bool keep(String name, Footprint item) =>
        clearance == null || clearance.place(name, item) != null;
    for (final at in polesIn(road, features, a, b + 35)) {
      final v = poleFoot(road.at(at));
      final base = V3(v.x, (ground?.call(v.x, v.z) ?? v.y) - .1, v.z);
      final item = Footprint(base, .18, 10.3);
      // A cable extends to the next section. Count its pole just once.
      if (at >= b ? clearance?.canStand(item) == false : !keep('pole', item)) {
        continue;
      }
      poles[at] = base;
      if (at < b) {
        posts.add(Post(base.x, base.z, .18, base.y, base.y + 10.3, Solid.pole));
      }
    }
    for (final sign in signsIn(road, features, a, b)) {
      final p = sign.road;
      final base = sign.base;
      final bottom = sign.kind == SignKind.postmile
          ? .38
          : p.kind == RoadKind.town
          ? 2.14
          : 1.53;
      final extra = sign.kind == SignKind.curve ? .65 : 0.0;
      final y = math.min(ground?.call(base.x, base.z) ?? base.y, base.y) - .3;
      final top = base.y + bottom + extra + sign.height;
      if (!keep(
        'highway sign',
        Footprint.polygon(boxAt(base, p.right, sign.width * .5, .14, y, top)),
      )) {
        continue;
      }
      signs.add(sign);
      for (final x in signPosts(sign)) {
        final v = base + p.right * x + p.forward * .063;
        final low = math.min(ground?.call(v.x, v.z) ?? base.y, base.y) - .3;
        posts.add(Post(v.x, v.z, .07, low, top, Solid.sign));
      }
    }
    for (final at in stations(a, b, 24.384, 7)) {
      final p = road.at(at);
      if (structure(p, features) || p.isStreet) continue;
      for (final side in const [-1, 1]) {
        if (p.divided && side == p.medianSide) continue;
        if (side > 0 && ((at - 32 + mile * .5) % mile - mile * .5).abs() < 4) {
          continue;
        }
        final base = p.atOffset(p.edge(side) + side * .448);
        if (!keep('reflector', Footprint(base, .06, 1.12))) continue;
        markers.add((base, p.right * side.toDouble()));
        posts.add(
          Post(base.x, base.z, .06, base.y - .36, base.y + 1.12, Solid.marker),
        );
      }
    }
  }
  final poles = <double, V3>{};
  final markers = <(V3, V3)>[];
  final signs = <RoadSign>[];
  final posts = <Post>[];
}
