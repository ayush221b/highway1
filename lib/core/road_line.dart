import 'dart:math' as math;
import 'dart:typed_data';

import 'contracts.dart';

/// A reversible bridge deck has no fixed ridge down the centre. Its bank
/// continues across all lanes as the median moves and the approaches split.
extension Crossfall on RoadPoint {
  double get crownSlope =>
      divided || (kind == RoadKind.bridge && lanesNorth == 3 && lanesSouth == 3)
      ? 0
      : .012;
}

/// A stored carriageway: one sample every [step] metres. The binary layout is
/// described by `road.json`; see docs/ROAD_DATA.md.
class RoadLine implements RoadModel {
  RoadLine._(this.count, this.step, this.northbound);

  /// The southbound road from `road.bin`.
  factory RoadLine.parse(ByteData data, Map<String, dynamic> about) =>
      RoadLine._read(data, about, 0, (about['count'] as num).toInt(), false);

  /// The separate northbound carriageways from `north.bin`, each stored in the
  /// southbound direction.
  static List<RoadLine> parseNorth(ByteData data, Map<String, dynamic> about) =>
      [
        for (final n in (about['northSections'] as List? ?? const []))
          if ((n['count'] as num) > 3)
            RoadLine._read(
              data,
              about,
              (n['first'] as num).toInt(),
              (n['count'] as num).toInt(),
              true,
            ),
      ];

  factory RoadLine._read(
    ByteData data,
    Map<String, dynamic> about,
    int first,
    int count,
    bool northbound,
  ) {
    final stride = (about['stride'] as num).toInt();
    final r = RoadLine._(count, (about['step'] as num).toDouble(), northbound);
    final fields = {
      for (final f in about['fields'] as List)
        f['name'] as String: f as Map<String, dynamic>,
    };
    Float64List read(String name) {
      final f = fields[name]!;
      final at = (f['offset'] as num).toInt(), type = f['type'] as String;
      final out = Float64List(count);
      for (var i = 0; i < count; i++) {
        final o = (first + i) * stride + at;
        out[i] = switch (type) {
          'float64' => data.getFloat64(o, Endian.little),
          'float32' => data.getFloat32(o, Endian.little),
          _ => data.getUint8(o).toDouble(),
        };
      }
      return out;
    }

    r
      ..x = read('x')
      ..y = read('y')
      ..z = read('z')
      ..heading = read('heading')
      ..grade = read('grade')
      ..curvature = read('curvature')
      ..bank = read('bank')
      ..laneWidth = read('laneWidth')
      ..shoulder = read('shoulder')
      ..speedLimit = read('speedLimit')
      ..south = read('lanesSouth')
      ..north = read('lanesNorth')
      ..kind = read('kind')
      ..divided = read('divided');
    r._followPath();
    r._settleLanes();
    return r;
  }

  /// Takes direction and bend from the path itself, so the car, the pavement
  /// and the signs agree with where the road really goes.
  void _followPath() {
    for (final v in [x, z]) {
      for (var pass = 0; pass < 3; pass++) {
        var before = v[0];
        for (var i = 1; i < count - 1; i++) {
          final now = v[i];
          v[i] = (before + now * 2 + v[i + 1]) / 4;
          before = now;
        }
      }
    }
    for (var i = 0; i < count; i++) {
      final a = math.max(0, i - 1), b = math.min(count - 1, i + 1);
      var h = math.atan2(x[b] - x[a], -(z[b] - z[a]));
      if (i > 0) {
        h -= ((h - heading[i - 1]) / (2 * math.pi)).round() * 2 * math.pi;
      }
      heading[i] = h;
    }
    for (var i = 0; i < count; i++) {
      final a = math.max(0, i - 2), b = math.min(count - 1, i + 2);
      curvature[i] = (heading[b] - heading[a]) / ((b - a) * step);
    }
    _ease(curvature, 1);
    _ease(bank, 3);
  }

  /// Drops turn pockets and tapers the pavement where lanes come and go.
  void _settleLanes() {
    void open(Float64List v, int reach) {
      final low = Float64List(count);
      for (var i = 0; i < count; i++) {
        var m = double.infinity;
        for (
          var k = math.max(0, i - reach);
          k <= math.min(count - 1, i + reach);
          k++
        ) {
          m = math.min(m, v[k]);
        }
        low[i] = m;
      }
      for (var i = 0; i < count; i++) {
        var m = 0.0;
        for (
          var k = math.max(0, i - reach);
          k <= math.min(count - 1, i + reach);
          k++
        ) {
          m = math.max(m, low[k]);
        }
        v[i] = math.min(m, 3);
      }
    }

    // north.bin stores the lane count in lanesNorth. Each independent run
    // is drawn in its own local frame, advancing in the sample direction.
    if (northbound) south.setAll(0, north);
    open(south, 38);
    open(north, 38);
    left = Float64List(count);
    right = Float64List(count);
    for (var i = 0; i < count; i++) {
      if (south[i] < 1) south[i] = 1;
      final w = laneWidth[i], split = divided[i] > .5;
      if (split) north[i] = 0;
      left[i] = split ? -south[i] * w / 2 : -north[i] * w;
      right[i] = split ? south[i] * w / 2 : south[i] * w;
    }
    for (final v in [left, right, shoulder]) {
      for (var pass = 0; pass < 2; pass++) {
        _ease(v, 14);
      }
    }
  }

  /// A concrete barrier needs this much between two pavements, metres.
  static const barrierRoom = 1.5;

  /// Fits the separate northbound carriageways to the southbound road.
  static void join(RoadLine main, List<RoadLine> norths) {
    for (final r in norths) {
      r.meet(main);
    }
    for (final r in [main, ...norths]) {
      // The two lines are not sampled at the same places: close the holes.
      final v = r.infill, from = Float64List.fromList(v);
      for (var i = 0; i < v.length; i++) {
        for (
          var k = math.max(0, i - 2);
          k <= math.min(v.length - 1, i + 2);
          k++
        ) {
          v[i] = math.max(v[i], from[k]);
        }
      }
      r._ease(v, 2);
    }
  }

  /// Brings this carriageway level with [main] where the two pavements come
  /// together, so there is no step to fall off between them.
  void meet(RoadLine main) {
    final near = Float64List(count);
    final up = Float64List(count), lean = Float64List(count);
    double? hint;
    var any = false;
    for (var i = 0; i < count; i++) {
      up[i] = y[i];
      lean[i] = bank[i];
      if (hint == null && !main.passesNear(x[i], z[i])) continue;
      hint = main.project(x[i], z[i], hint: hint);
      final p = main.at(hint);
      final dx = x[i] - p.position.x, dz = z[i] - p.position.z;
      if (dx * dx + dz * dz > 2500) {
        hint = null;
        continue;
      }
      final off = dx * p.right.x + dz * p.right.z, pave = Pavement.of(p);
      final mine = math.max(right[i], -left[i]) + shoulder[i];
      final gap = math.max(pave.left - off, off - pave.right) - mine;
      final there = (hint / main.step).round().clamp(0, main.count - 1);
      if (gap > -.5 && gap < barrierRoom && main.divided[there] > .5) {
        // Half the gap each, and a little overlap.
        infill[i] = main.infill[there] = math.max(0, gap) / 2 + .1;
      }
      // Level by the time the pavements are close enough to touch.
      final t = (1 - (gap - barrierRoom) / 4).clamp(0.0, 1.0);
      if (t <= 0) continue;
      any = true;
      near[i] = t * t * (3 - 2 * t);
      final crown = p.crownSlope * off.sign;
      up[i] = p.position.y - (math.tan(p.bank) + crown) * off;
      lean[i] = math.atan(math.tan(p.bank) + crown);
    }
    if (!any) return;
    _ease(near, 6);
    for (var i = 0; i < count; i++) {
      y[i] += (up[i] - y[i]) * near[i];
      bank[i] += (lean[i] - bank[i]) * near[i];
    }
    // Even reach to both sides, or the first metres of a slope would rise.
    final from = Float64List.fromList(y);
    for (var i = 1; i < count - 1; i++) {
      final n = math.min(2, math.min(i, count - 1 - i));
      var sum = 0.0;
      for (var k = i - n; k <= i + n; k++) {
        sum += from[k];
      }
      y[i] = sum / (2 * n + 1);
    }
    for (var i = 0; i < count; i++) {
      final a = math.max(0, i - 1), b = math.min(count - 1, i + 1);
      grade[i] = (y[b] - y[a]) / ((b - a) * step);
    }
  }

  void _ease(Float64List v, int reach) {
    final from = Float64List.fromList(v);
    var sum = 0.0, n = 0;
    for (var i = 0; i < math.min(reach, count); i++) {
      sum += from[i];
      n++;
    }
    for (var i = 0; i < count; i++) {
      if (i + reach < count) {
        sum += from[i + reach];
        n++;
      }
      if (i - reach - 1 >= 0) {
        sum -= from[i - reach - 1];
        n--;
      }
      v[i] = sum / n;
    }
  }

  final int count;
  final double step;
  final bool northbound;
  late final Float64List x, y, z, heading, grade, curvature, bank;
  late final Float64List laneWidth, shoulder, speedLimit, left, right;
  late final Float64List south, north, kind, divided;

  /// Pavement added towards a carriageway that runs right alongside.
  late final Float64List infill = Float64List(count);

  @override
  double get length => (count - 1) * step;

  @override
  RoadPoint at(double s) {
    final f = (s / step).clamp(0, count - 1.0001).toDouble();
    final i = f.floor(), t = f - i;
    double mix(Float64List v) => v[i] + (v[i + 1] - v[i]) * t;
    final near = t < .5 ? i : i + 1;
    return RoadPoint(
      s: f * step,
      position: V3(_curve(x, i, t), _curve(y, i, t), _curve(z, i, t)),
      heading: mix(heading),
      grade: mix(grade),
      curvature: mix(curvature),
      bank: mix(bank),
      lanesSouth: south[near].round(),
      lanesNorth: north[near].round(),
      laneWidth: mix(laneWidth),
      shoulder: mix(shoulder),
      speedLimit: speedLimit[near],
      kind: RoadKind.values[kind[near].round().clamp(0, 3)],
      divided: divided[near] > .5,
      northbound: northbound,
      infill: mix(infill),
      leftLanes: mix(left),
      rightLanes: mix(right),
    );
  }

  double _curve(Float64List v, int i, double t) {
    final a = v[i == 0 ? 0 : i - 1], b = v[i], c = v[i + 1];
    final d = v[i + 2 >= count ? count - 1 : i + 2];
    return .5 *
        (2 * b +
            (c - a) * t +
            (2 * a - 5 * b + 4 * c - d) * t * t +
            (3 * b - a - 3 * c + d) * t * t * t);
  }

  late final Map<int, List<int>> _grid = () {
    final g = <int, List<int>>{};
    for (var i = 0; i < count; i += 4) {
      (g[_cell(x[i], z[i])] ??= []).add(i);
    }
    return g;
  }();

  static int _cell(double x, double z) =>
      ((x / 256).floor() + 4096) * 16384 + (z / 256).floor() + 8192;

  /// Whether any part of the road passes within about 256 m.
  bool passesNear(double px, double pz) {
    for (var a = -1; a <= 1; a++) {
      for (var b = -1; b <= 1; b++) {
        if (_grid.containsKey(_cell(px + a * 256, pz + b * 256))) return true;
      }
    }
    return false;
  }

  @override
  double project(double px, double pz, {double? hint}) {
    var best = -1;
    if (hint != null) {
      best = _descend(px, pz, (hint / step).round().clamp(0, count - 1));
      // After a jump the old answer is miles away: search everywhere instead.
      if (_far(best, px, pz) > 400 * 400) best = -1;
    }
    if (best < 0) {
      best = 0;
      var least = double.infinity;
      void look(int i) {
        final d = _far(i, px, pz);
        if (d < least) {
          least = d;
          best = i;
        }
      }

      for (var ring = 0; ring < 14 && least == double.infinity; ring++) {
        for (var a = -ring; a <= ring; a++) {
          for (var b = -ring; b <= ring; b++) {
            if (math.max(a.abs(), b.abs()) != ring) continue;
            _grid[_cell(px + a * 256, pz + b * 256)]?.forEach(look);
          }
        }
      }
      if (least == double.infinity) {
        for (var i = 0; i < count; i += 16) {
          look(i);
        }
      }
      best = _descend(px, pz, best);
    }
    return _refine(px, pz, best) * step;
  }

  double _far(int i, double px, double pz) {
    final dx = x[i] - px, dz = z[i] - pz;
    return dx * dx + dz * dz;
  }

  int _descend(double px, double pz, int from) {
    // Look a little both ways first, so one flat spot does not trap it.
    var i = from, d = _far(i, px, pz);
    for (final jump in const [12, 5, 2, 1]) {
      var moved = true;
      while (moved) {
        moved = false;
        for (final k in [i - jump, i + jump]) {
          if (k < 0 || k >= count) continue;
          final e = _far(k, px, pz);
          if (e < d) {
            d = e;
            i = k;
            moved = true;
            break;
          }
        }
      }
    }
    return i;
  }

  double _refine(double px, double pz, int i) {
    var best = i.toDouble(), least = double.infinity;
    for (final a in [i - 1, i]) {
      if (a < 0 || a + 1 >= count) continue;
      final ex = x[a + 1] - x[a], ez = z[a + 1] - z[a];
      final l = ex * ex + ez * ez;
      final t = l == 0
          ? 0.0
          : (((px - x[a]) * ex + (pz - z[a]) * ez) / l).clamp(0.0, 1.0);
      final dx = x[a] + ex * t - px, dz = z[a] + ez * t - pz;
      final d = dx * dx + dz * dz;
      if (d < least) {
        least = d;
        best = a + t;
      }
    }
    return best;
  }
}

/// How far the pavement reaches left and right of the line at a point, and
/// where the lanes run. All in metres, right positive, southbound.
class Pavement {
  const Pavement(this.left, this.right, this.lanesLeft, this.lanesRight);

  Pavement.of(RoadPoint p)
    : this(
        p.leftLanes - p.shoulder - (p.northbound ? 0 : p.infill),
        p.rightLanes + p.shoulder + (p.northbound ? p.infill : 0),
        p.leftLanes,
        p.rightLanes,
      );

  final double left, right, lanesLeft, lanesRight;
}
