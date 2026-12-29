import 'dart:math' as math;

import 'contracts.dart';
import 'road_line.dart';
import 'paved_surface.dart';

/// Ground away from the road.
abstract interface class OpenGround {
  /// Height, or null where the ground is not loaded.
  double? height(double x, double z);
  V3 normal(double x, double z);
  SurfaceKind kind(double x, double z);
}

/// A road section and the kerbs currently visible on it. A sidewalk may be
/// replaced after an adjoining town tile supplies the crossing openings.
class RoadSection {
  RoadSection(this.pavement);
  static const length = 128.0;
  final PavedSurface<SurfaceKind> pavement;
  PavedSurface<SurfaceKind>? walk;
}

/// A road can cross itself at two different heights. A single nearest
/// station cannot identify both ribbons. Also index live sections by XZ.
class RoadSections {
  final _byStation = <(RoadLine, int), RoadSection>{};
  final _byCell = <(int, int), List<RoadSection>>{};

  bool get isNotEmpty => _byStation.isNotEmpty;
  RoadSection? operator []((RoadLine, int) key) => _byStation[key];

  // Each section is centred at its midpoint. The two half lengths plus
  // shoulders and walks fit within one cell either side of that centre.
  static (int, int) _cell(double x, double z) =>
      ((x / RoadSection.length).floor(), (z / RoadSection.length).floor());

  Iterable<(int, int)> _cells(RoadSection section) sync* {
    final o = section.pavement.origin;
    final (x, z) = _cell(o.x, o.z);
    for (var i = x - 1; i <= x + 1; i++) {
      for (var j = z - 1; j <= z + 1; j++) {
        yield (i, j);
      }
    }
  }

  void operator []=((RoadLine, int) key, RoadSection section) {
    remove(key);
    _byStation[key] = section;
    for (final cell in _cells(section)) {
      (_byCell[cell] ??= []).add(section);
    }
  }

  void remove((RoadLine, int) key) {
    final section = _byStation.remove(key);
    if (section == null) return;
    for (final cell in _cells(section)) {
      final bucket = _byCell[cell]!..remove(section);
      if (bucket.isEmpty) _byCell.remove(cell);
    }
  }

  void clear() {
    _byStation.clear();
    _byCell.clear();
  }

  List<RoadSection> near(double x, double z) =>
      _byCell[_cell(x, z)] ?? const [];
}

/// The pavement laid over the ground, as wheels feel it. This has to agree
/// with what is drawn: whatever is on top is what a wheel stands on.
class DriveSurface implements DrivableSurface {
  DriveSurface(this.roads, this.ground);

  /// Southbound first, then the separate northbound carriageways.
  final List<RoadLine> roads;
  final OpenGround ground;

  final sections = RoadSections();

  /// Optional side-street surface query (asphalt, sidewalk, driveway).
  SurfaceHit? Function(double x, double z)? streetSurface;

  /// Optional cross-street openings where Highway 1's sidewalk curb is cut.
  bool Function(double s, int side)? highwayWalkGap;

  late final _hints = List<double?>.filled(roads.length, null);

  /// Roads worth asking about, and where that was last worked out.
  final _nearby = <int>[];
  double _x = double.nan, _z = double.nan;

  /// Forget where the car was, after moving it.
  void lost() {
    _hints.fillRange(0, _hints.length, null);
    _x = double.nan;
  }

  /// Pavement is drawn this far past its edge, then drops to the ground.
  static const lip = .3, ramp = .5, spill = .7;

  /// City sidewalks: width, kerb height, and the rise to the far side.
  static const walkWide = 2.9, kerb = .16, walkRise = .03;

  /// Carmel Highlands and Big Sur have houses but no kerbs.
  static const _lastKerb = -43000.0;

  /// Whether a sidewalk runs along this [side] of the road, -1 or 1.
  static bool hasWalk(RoadPoint p, int side) =>
      p.isStreet &&
      p.position.z <= _lastKerb &&
      !(p.divided && side == p.medianSide);

  /// A deck further than this above the wheel is a bridge overhead.
  static const _reach = 1.2;

  /// Compare the exposed faces of *all* local sections. The street and
  /// the terrain can be above a tunnel that a wheel is travelling through.
  SurfaceHit _drawn(
    double x,
    double z,
    double nearY,
    double? groundY,
    SurfaceHit? street,
  ) {
    var top = street;
    for (final section in sections.near(x, z)) {
      final h = section.walk?.at(x, z) ?? section.pavement.at(x, z);
      if (h == null || h.height > nearY + _reach) continue;
      if (top == null || h.height > top.height || top.height > nearY + _reach) {
        top = SurfaceHit(h.height, h.normal, h.material);
      }
    }
    if (top != null &&
        (groundY == null ||
            top.height >= groundY ||
            groundY > nearY + _reach)) {
      return top;
    }
    return SurfaceHit(groundY ?? nearY, ground.normal(x, z), ground.kind(x, z));
  }

  @override
  SurfaceHit sample(double x, double z, double nearY) {
    final g = ground.height(x, z);
    final st = streetSurface?.call(x, z);
    if (st != null && sections.isNotEmpty) return _drawn(x, z, nearY, g, st);
    if (!((x - _x).abs() < 60 && (z - _z).abs() < 60)) {
      _x = x;
      _z = z;
      _nearby.clear();
      for (var k = 0; k < roads.length; k++) {
        if (roads[k].passesNear(x, z)) {
          _nearby.add(k);
        } else {
          _hints[k] = null;
        }
      }
    }
    RoadPoint? on;
    var top = double.negativeInfinity, across = 0.0, over = 0.0;
    var walking = false;
    for (final k in _nearby) {
      final road = roads[k], s = road.project(x, z, hint: _hints[k]);
      _hints[k] = s;
      final p = road.at(s), right = p.right, forward = p.forward;
      final dx = x - p.position.x, dz = z - p.position.z;
      // Past the end of this carriageway.
      if ((dx * forward.x + dz * forward.z).abs() > 1.5) {
        // The local search can stall in a hairpin. Search again next time.
        if (dx * dx + dz * dz > 3600) _hints[k] = null;
        continue;
      }
      final off = dx * right.x + dz * right.z, pave = Pavement.of(p);
      final out = math.max(pave.left - off, off - pave.right);
      if (out > walkWide + 1) continue;
      final deck = p.kind == RoadKind.bridge || p.kind == RoadKind.tunnel;
      // The usual highway model eases tyres over the lip. At street mouths
      // use the actual triangles, including the last slab before a cut.
      if ((p.isStreet || out > -lip) &&
          sections[(road, (p.s / RoadSection.length).floor())] != null) {
        return _drawn(x, z, nearY, g, st);
      }
      final sideSign = off.sign.toInt();
      final walk =
          out > 0 &&
          hasWalk(p, sideSign) &&
          !(highwayWalkGap?.call(p.s, sideSign) ?? false);
      if (out > (walk ? walkWide : lip + ramp)) continue;
      // The kerb is met as a short steep ramp, as a tyre rolls over it.
      final plane = walk
          ? heightAcross(p, off.clamp(pave.left, pave.right)) +
                kerb * math.min(1, out / .2) +
                walkRise * out / walkWide
          : heightAcross(p, off);
      if (plane > nearY + (deck ? _reach : 5) || (deck && plane < nearY - 6)) {
        continue;
      }
      // Pavement beats a verge, then the higher pavement is the one on top.
      final firm = out <= lip && !walk, was = over <= lip && !walking;
      final better = on == null || (firm == was ? plane > top : firm);
      if (!better) continue;
      on = p;
      top = plane;
      across = off;
      over = out;
      walking = walk;
    }
    final drawn = st;
    if (drawn != null &&
        (g == null || drawn.height >= g) &&
        drawn.height >= top) {
      return drawn;
    }
    if (on == null) {
      return SurfaceHit(g ?? nearY, ground.normal(x, z), ground.kind(x, z));
    }
    if (walking && (g == null || top >= g)) {
      return SurfaceHit(top, const V3(0, 1, 0), SurfaceKind.concrete);
    }
    final deck = on.kind == RoadKind.bridge || on.kind == RoadKind.tunnel;
    if (!deck && g != null) {
      if (over > lip) {
        final t = (over - lip) / ramp;
        return SurfaceHit(
          math.max(g, top + (g - top) * t),
          ground.normal(x, z),
          SurfaceKind.gravel,
        );
      }
      if (g > top) {
        return SurfaceHit(g, ground.normal(x, z), SurfaceKind.gravel);
      }
    }
    // Ease the ridge so a wheel on the crown is not thrown from side to side.
    final slope =
        math.tan(on.bank) + on.crownSlope * (across / .3).clamp(-1.0, 1.0);
    final right = on.right, forward = on.forward;
    return SurfaceHit(
      top,
      V3(
        right.x * slope - forward.x * on.grade,
        1,
        right.z * slope - forward.z * on.grade,
      ).unit,
      on.kind == RoadKind.bridge ? SurfaceKind.concrete : SurfaceKind.asphalt,
    );
  }

  /// Height of the pavement [off] metres right of the line.
  static double heightAcross(RoadPoint p, double off) =>
      p.position.y - math.tan(p.bank) * off - p.crownSlope * off.abs();
}
