import 'dart:math' as math;

import '../../core/contracts.dart';
import '../../core/drive_surface.dart';
import '../../core/features.dart';
import '../regions.dart';

const up = V3(0, 1, 0);
const mile = 1609.344;

extension RoadFrame on RoadPoint {
  /// Outside of the paved shoulder, following tapers.
  double edge(int side) =>
      side > 0 ? rightLanes + shoulder : leftLanes - shoulder;
  V3 atOffset(double x, [double h = 0]) =>
      position + right * x + up * (h - math.tan(bank) * x);
}

/// Subdivide rail segments on tight bends, including a varying shoulder.
/// The first ridge is exactly on the outside of the paved shoulder.
Iterable<RoadPoint> railStations(
  RoadModel road,
  int side,
  double a,
  double b,
) sync* {
  Iterable<RoadPoint> split(RoadPoint p, RoadPoint q) sync* {
    if (q.s - p.s > .125) {
      final m = road.at((p.s + q.s) / 2);
      V3 edge(RoadPoint r) => r.atOffset(r.edge(side));
      if ((edge(m) - (edge(p) + edge(q)) * .5).length > .02) {
        yield* split(p, m);
        yield* split(m, q);
        return;
      }
    }
    yield q;
  }

  var p = road.at(a);
  yield p;
  while (a < b) {
    a = math.min(b, a + 2);
    final q = road.at(a);
    yield* split(p, q);
    p = q;
  }
}

/// The outward normal of a sign face is right × up, toward approaching cars.
enum SignKind { limit, curve, shield, guide, vista, beach, bridge, postmile }

class RoadSign {
  const RoadSign(
    this.road,
    this.kind,
    this.width,
    this.height, {
    this.label = '',
    this.value = 0,
    this.left = false,
    this.second = '',
  });
  final RoadPoint road;
  final SignKind kind;
  final double width, height;
  final String label, second;
  final int value;
  final bool left;

  V3 get normal => road.right.cross(up);
  V3 get base => road.atOffset(
    road.edge(1) +
        width / 2 +
        (kind == SignKind.postmile
            ? .6
            : road.isStreet
            ? .75
            : 1.85),
  );
}

int _mph(RoadPoint p) => (p.speedLimit / .44704).round();

/// Approximate a comfortable lateral acceleration for the game, then round
/// down to a five mph increment. Not a surveyed advisory speed.
int advisory(RoadPoint p) {
  if (p.curvature.abs() < .0001) return _mph(p);
  final a = 2.35 + 9.81 * p.bank * p.curvature.sign;
  return math.max(
    5,
    (math.sqrt(math.max(1, a) / p.curvature.abs()) / 2.2352).floor() * 5,
  );
}

bool structure(RoadPoint p, RoadFeatures f) =>
    p.kind == RoadKind.bridge ||
    p.kind == RoadKind.tunnel ||
    f.bridges.contains(p.s) ||
    f.tunnels.contains(p.s);

Iterable<double> stations(
  double a,
  double b,
  double step, [
  double offset = 0,
]) sync* {
  for (var i = ((a - offset) / step).ceil(); i * step + offset < b; i++) {
    yield i * step + offset;
  }
}

Iterable<RoadSign> signsIn(
  RoadModel road,
  RoadFeatures f,
  double a,
  double b,
) sync* {
  RoadPoint? site(double s) {
    if (s < a || s >= b) return null;
    final p = road.at(s);
    // Signs are laid out for southbound drivers.
    return structure(p, f) || p.northbound ? null : p;
  }

  for (final s in stations(a, b, 4)) {
    final p = site(s);
    if (p == null) continue;
    if (s == 16 || (s > 0 && _mph(p) != _mph(road.at(s - 4)))) {
      yield RoadSign(p, SignKind.limit, .762, .9144, value: _mph(p));
    }
    // Detect the leading edge of a bend, not every high-curvature sample.
    if (s + 88 > road.length) continue;
    final bend = road.at(s + 80);
    if (bend.curvature.abs() < .0001 ||
        advisory(bend) > _mph(p) - 10 ||
        advisory(road.at(s + 76)) <= _mph(p) - 10) {
      continue;
    }
    final peak = [
      bend,
      road.at(s + 84),
      road.at(s + 88),
    ].reduce((x, y) => x.curvature.abs() > y.curvature.abs() ? x : y);
    if (advisory(road.at(s + 88)) <= _mph(p) - 5) {
      yield RoadSign(
        p,
        SignKind.curve,
        1.293,
        1.293,
        left: peak.curvature < 0,
        value: advisory(peak),
      );
    }
  }
  for (final s in stations(a, b, 5 * mile, 58)) {
    final p = site(s);
    if (p != null) yield RoadSign(p, SignKind.shield, .762, .762);
  }
  for (final s in stations(a, b, 4 * mile, 108)) {
    final p = site(s);
    final next = f.places
        .where((place) => place.s > s + .5 * mile)
        .take(2)
        .toList();
    if (next.isEmpty || p == null) continue;
    String destination(RoadPlace place) =>
        '${place.name}  ${((place.s - s) / mile).round()}';
    final width = math.max(
      2.9,
      next.map((place) => place.name.length).reduce(math.max) * .144 + 1.05,
    );
    yield RoadSign(
      p,
      SignKind.guide,
      width,
      next.length == 2 ? 1.12 : .7,
      label: destination(next.first),
      second: next.length == 2 ? destination(next.last) : '',
    );
  }
  for (final turnout in f.turnouts) {
    if (!turnout.viewpoint) continue;
    final p = site(turnout.s - 55);
    if (p != null) {
      final q = road.at(turnout.s.clamp(0, road.length));
      final left = turnout.position == null
          ? turnout.side < 0
          : (turnout.position! - q.position).dot(q.right) < 0;
      yield RoadSign(p, SignKind.vista, 2.44, .76, left: left);
    }
  }
  for (final (at, name) in f.beaches) {
    // Time to slow down for it, and then the turn itself.
    for (final ahead in const [230.0, 22.0]) {
      final p = site(at - ahead);
      if (p == null) continue;
      yield RoadSign(
        p,
        SignKind.beach,
        math.max(3.1, name.length * .148 + .95),
        .82,
        label: name,
        value: ahead > 100 ? 0 : 1,
      );
    }
  }
  for (final bridge in f.bridges.within(a + 14, b + 14)) {
    final p = site(bridge.start - 14);
    if (p != null && bridge.name.isNotEmpty) {
      yield RoadSign(
        p,
        SignKind.bridge,
        math.max(2.2, bridge.name.length * .122 + .42),
        .55,
        label: bridge.name,
      );
    }
  }
  for (final s in stations(a, b, mile, 32)) {
    final p = site(s);
    if (p == null) continue;
    final marker = f.postmile(s);
    yield RoadSign(
      p,
      SignKind.postmile,
      .21,
      .69,
      label: marker.county,
      second: marker.miles.toStringAsFixed(2),
    );
  }
}

/// Poles stand on the outer side, away from any median.
/// In non-buried town stretches (e.g. Half Moon Bay Cabrillo Highway), timber
/// utility poles stand behind the sidewalk (4.6 m out) so they never block
/// Highway 1 signs; buried-wire cities keep sleek steel lamp posts at the curb.
V3 poleFoot(RoadPoint p) {
  final clear = p.isStreet && p.position.z > -165000 ? 4.6 : 1.3;
  return p.atOffset(p.edge(-p.medianSide) - p.medianSide * clear);
}

/// Whether a utility pole (or city steel lamp post) stands beside the road at [s].
bool hasPole(RoadModel road, RoadFeatures f, double s) {
  if (s < 0 || s >= road.length) return false;
  final p = road.at(s);
  final at = p.position;
  if (RegionSample.at(at.x, at.z, at.y).redwoodCanyon > .3) return false;
  return (p.kind == RoadKind.town ||
          f.buildingsIn(s - 32, s + 32).isNotEmpty) &&
      !structure(p, f) &&
      !p.isFreeway;
}

/// True where power lines are buried underground (San Francisco, Daly City,
/// Pacifica town core, Carmel): steel lamp posts stand instead of timber
/// utility poles and overhead wires.
bool hasBuriedWires(RoadPoint p, RoadFeatures f) =>
    p.isStreet &&
    (p.position.z < -165000 ||
        f.towns.within(p.s, p.s + 1).any((t) {
          final n = t.name.toLowerCase();
          return n.contains('san francisco') ||
              n.contains('daly city') ||
              n.contains('pacifica') ||
              n.contains('carmel');
        }));

/// Utility poles in a stretch, as distances along the road.
Iterable<double> polesIn(RoadModel road, RoadFeatures f, double a, double b) =>
    stations(a, b, 35, 8).where((s) => hasPole(road, f, s));

/// How far to each side of [RoadSign.base] its posts stand.
List<double> signPosts(RoadSign sign) =>
    sign.width > 1.75 ? [-sign.width * .31, sign.width * .31] : const [0];

/// Don't put houses on the pavement when a smoothed road cuts a corner.
bool clearsRoad(Building building, RoadModel road) {
  final ring = building.footprint;
  var side = 0;
  for (var i = 0; i < ring.length; i++) {
    final a = ring[i], d = ring[(i + 1) % ring.length] - a;
    final n = math.max(1, (d.length / 5).ceil());
    for (var k = 0; k < n; k++) {
      final q = a + d * (k / n);
      final p = road.at(road.project(q.x, q.z, hint: building.s));
      final x = (q - p.position).dot(p.right);
      if (side == 0) side = x.sign.toInt();
      if (x * side < p.edge(side).abs() + .3) return false;
    }
  }
  return true;
}

V3 markerFoot(RoadPoint p, double x) {
  final at = p.atOffset(x);
  return V3(at.x, DriveSurface.heightAcross(p, x), at.z);
}

enum BuildingUse {
  house(3.15),
  flats(2.75),
  shop(3.45),
  block(3.65);

  const BuildingUse(this.bayWidth);
  final double bayWidth;
  int bays(double width) => math.max(1, (width / bayWidth).round());
}

BuildingUse _use(
  double area,
  double height,
  bool street,
  bool pitched,
  int seed,
) {
  if (height >= 14 || (area > 530 && height >= 8)) return BuildingUse.block;
  if (!pitched &&
      area > 72 &&
      height < 7.6 &&
      (street || area > 225) &&
      (height < 5.6 || seed % 3 == 0)) {
    return BuildingUse.shop;
  }
  if (area < 265 && height < 11) return BuildingUse.house;
  return BuildingUse.flats;
}

/// Plan in world XZ, independent of the rendering origin or loaded terrain.
/// For buildings passing [clearsRoad], a projecting non-shop has 1.46 m
/// wide steps from [door] out to 1.01 m along [outward]. Other details
/// (shop awnings, bays and lintels) project only above ground level.
typedef BuildingFront = ({
  List<V3> ring,
  int index,
  int side,
  double gap,
  double area,
  double rise,
  int seed,
  BuildingUse use,
  V3 door,
  V3 outward,
  bool projects,
  bool bay,
});

BuildingFront buildingFront(
  Building house,
  RoadPoint p,
  RoadFeatures features,
) {
  final city =
      house.city ??
      features.towns
          .within(house.s, house.s + 1)
          .any((t) => t.name == 'San Francisco');
  final first = house.footprint.first;
  final seed = (first.x * 13 + first.z * 23).round().abs();
  final n = house.footprint.length;
  final pitched = house.pitched ?? (!city && house.height < 8 && seed % 4 != 0);
  final rise = pitched && n == 4 ? math.min(house.height * .23, 2.26) : 0.0;
  final height = house.height - rise;
  var ring = house.footprint;
  var area = 0.0;
  for (var i = 2; i < n; i++) {
    area += (ring[i - 1] - first).cross(ring[i] - first).y * .5;
  }
  if (area < 0) ring = ring.reversed.toList();
  final use = _use(
    area.abs(),
    height,
    city || p.kind == RoadKind.town,
    pitched,
    seed,
  );
  var best = double.infinity, index = 0;
  for (var i = 0; i < n; i++) {
    final v = ring[i], u = ring[(i + 1) % n];
    // Prefer a usable frontage over the short cheek of an existing bay.
    final d = (u + v) * .5 - p.position;
    final width = (u - v).length;
    final distance = math.sqrt(d.x * d.x + d.z * d.z) + (width < 4.8 ? 7 : 0);
    if (width > 1.8 && distance < best) {
      best = distance;
      index = i;
    }
  }
  final v = ring[index], u = ring[(index + 1) % n];
  final width = (u - v).length, bays = use.bays(width);
  final x = (v - p.position).dot(p.right), z = (u - p.position).dot(p.right);
  final side = x > 0 ? 1 : -1;
  final gap = math.min(x * side, z * side) - p.edge(side).abs();
  final projects = !house.plain && width > 2.1 && gap > 1.6;
  return (
    ring: ring,
    index: index,
    side: side,
    gap: gap,
    area: area.abs(),
    rise: rise,
    seed: seed,
    use: use,
    door: v + (u - v) * (.5 / bays),
    outward: (u - v).cross(up).unit,
    projects: projects,
    bay:
        projects &&
        use == BuildingUse.house &&
        (height / 3.12).round() > 1 &&
        bays >= 2 &&
        (city || seed.isEven),
  );
}
