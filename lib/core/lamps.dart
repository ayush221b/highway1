import 'dart:math' as math;
import 'dart:typed_data';

import 'contracts.dart';

/// What a lamp hangs from, which decides how far and how warm it shines.
enum LampKind {
  /// A steel post with an arm over the street.
  post,

  /// The cast-iron lanterns of an old main street.
  lantern,

  /// The Golden Gate Bridge.
  bridge,
}

/// Where the bulb is.
class Lamp {
  const Lamp(this.at, this.kind, {this.glows = false});
  final V3 at;
  final LampKind kind;

  /// Nothing else draws its glass shining at night.
  final bool glows;
}

/// Every lamp standing on the ground that is loaded, by place. Each belongs to
/// a stretch of road or a square of town, and goes when that goes.
class LampField {
  static const _cell = 128.0;
  final _cells = <(int, int), List<Lamp>>{};
  final _owned = Map<Object, List<Lamp>>.identity();

  static (int, int) _key(double x, double z) =>
      ((x / _cell).floor(), (z / _cell).floor());

  void add(Object owner, Iterable<Lamp> lamps) {
    for (final lamp in lamps) {
      (_owned[owner] ??= []).add(lamp);
      (_cells[_key(lamp.at.x, lamp.at.z)] ??= []).add(lamp);
    }
  }

  void drop(Object owner) {
    for (final lamp in _owned.remove(owner) ?? const <Lamp>[]) {
      final key = _key(lamp.at.x, lamp.at.z), cell = _cells[key];
      cell?.remove(lamp);
      if (cell != null && cell.isEmpty) _cells.remove(key);
    }
  }

  /// Lamps in the squares that come within [reach] of a point: all that are
  /// that near, and some further ones.
  Iterable<Lamp> near(double x, double z, double reach) sync* {
    final (i0, j0) = _key(x - reach, z - reach);
    final (i1, j1) = _key(x + reach, z + reach);
    for (var i = i0; i <= i1; i++) {
      for (var j = j0; j <= j1; j++) {
        yield* _cells[(i, j)] ?? const [];
      }
    }
  }
}

/// Picks the few lamps that really light the road out of all that glow.
///
/// A lamp is as bright as it is nearer than the first one left out. The last
/// to be picked is therefore dark at the moment it changes places with
/// another, however many there are, and nothing pops.
class LampPick {
  LampPick(this.most, {this.behind = 2.6, this.beside = 1.6})
    : _lamps = List.filled(most + 1, null),
      _far = Float64List(most + 1);

  /// How many may shine at once.
  final int most;

  /// Lamps further than this, in metres ahead, never shine.
  static const reach = 260.0;

  /// The share of the way to the first one left out over which they fade.
  static const _fade = .4;

  /// One metre behind the eye counts as this many ahead: what is lit there
  /// is mostly out of sight.
  final double behind;

  /// The same to the sides: the next street over is behind the houses.
  final double beside;

  final List<Lamp?> _lamps;
  final Float64List _far;
  int _count = 0;

  /// How many shine now. The nearest comes first.
  int get length => math.min(_count, most);
  Lamp operator [](int i) => _lamps[i]!;

  /// 0 .. 1 for the lamp at [i].
  double level(int i) {
    final edge = _count > most ? math.min(reach, _far[most]) : reach;
    final t = ((edge - _far[i]) / (edge * _fade)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  void clear() => _count = 0;

  /// [ahead] is the way the camera looks.
  void choose(Iterable<Lamp> lamps, V3 eye, V3 ahead) {
    _count = 0;
    final flat = math.max(
      1e-6,
      math.sqrt(ahead.x * ahead.x + ahead.z * ahead.z),
    );
    final fx = ahead.x / flat, fz = ahead.z / flat;
    for (final lamp in lamps) {
      final x = lamp.at.x - eye.x, z = lamp.at.z - eye.z;
      var along = x * fx + z * fz;
      final side = (x * fz - z * fx) * beside;
      if (along < 0) along *= behind;
      final far = math.sqrt(along * along + side * side);
      if (far >= reach || (_count > most && far >= _far[most])) continue;
      var i = _count > most ? most : _count++;
      while (i > 0 && _far[i - 1] > far) {
        _far[i] = _far[i - 1];
        _lamps[i] = _lamps[i - 1];
        i--;
      }
      _far[i] = far;
      _lamps[i] = lamp;
    }
  }
}

/// The two rows of lamps under the crown of a tunnel, which burn day and
/// night. The road and the lining work their light out in the shader from
/// these numbers (`Lamplight` in pavement.fmat and concrete.fmat).
class TunnelLamps {
  const TunnelLamps({
    required this.start,
    required this.end,
    required this.centre,
    required this.radius,
    required this.spring,
    required this.rise,
    this.north,
  });

  /// Distances along the road, metres.
  final double start, end;

  /// Middle of the bore, metres right of the line, half its width, where the
  /// arch leaves the walls and how much higher its crown is.
  final double centre, radius, spring, rise;

  /// Where the mouth and the middle of its own bore are on the northbound
  /// carriageway, if there is one. It may share this bore.
  final (double start, double centre)? north;

  static const first = 3.0, every = 6.0;

  /// Metres from the middle to each row, and from the road up to it.
  double get aside => radius * .55;
  double get high => spring + rise * .835 - .19;

  /// How much stronger these have to be than in a narrow bore, for as much
  /// light on the road.
  double get power => math.pow(high / 5.37, 2).toDouble();

  /// Where they hang, as distances along the road, within a stretch of it.
  Iterable<double> rows(double from, double to) sync* {
    final a = math.max(start, from), b = math.min(end, to);
    var k = math.max(0, ((a - start - first) / every).ceil());
    for (; start + first + k * every < b; k++) {
      yield start + first + k * every;
    }
  }

  /// Metres past the nearer mouth, negative outside.
  double depth(double s) => math.min(s - start, end - s);

  static double ease(double t) {
    t = t.clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }
}
