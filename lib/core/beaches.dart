import 'dart:math' as math;

import 'contracts.dart';

/// A beach you can drive down to: where the track leaves the highway, the
/// track itself, and the firm sand from one end to the other.
class Beach {
  Beach(this.name, this.s, this.about, this.track, this.line);

  final String name, about;

  /// Metres along the highway where the track turns off.
  final double s;

  /// Heights are not kept: both lie on the ground.
  final List<V3> track, line;

  late final length = _length(line);

  static double _length(List<V3> p) {
    var sum = 0.0;
    for (var i = 1; i < p.length; i++) {
      sum += (p[i] - p[i - 1]).length;
    }
    return sum;
  }

  static double _gap(List<V3> line, double x, double z) {
    var least = double.infinity;
    for (var i = 1; i < line.length; i++) {
      final a = line[i - 1], b = line[i];
      final dx = b.x - a.x, dz = b.z - a.z;
      final t =
          (((x - a.x) * dx + (z - a.z) * dz) /
                  math.max(1e-9, dx * dx + dz * dz))
              .clamp(0.0, 1.0);
      final ex = x - a.x - dx * t, ez = z - a.z - dz * t;
      least = math.min(least, ex * ex + ez * ez);
    }
    return math.sqrt(least);
  }
}

class Beaches {
  Beaches(this.all);
  Beaches.none() : all = const [];

  factory Beaches.fromJson(List<dynamic> rows) => Beaches([
    for (final r in rows.cast<Map<String, dynamic>>())
      Beach(
        r['name'] as String,
        (r['s'] as num).toDouble(),
        r['about'] as String? ?? '',
        _points(r['track'] as List),
        _points(r['line'] as List),
      ),
  ]);

  static List<V3> _points(List<dynamic> rows) => [
    for (final p in rows.cast<List<dynamic>>())
      V3((p[0] as num).toDouble(), 0, (p[1] as num).toDouble()),
  ];

  final List<Beach> all;

  /// Half the width of a track, metres.
  static const wide = 4.2;

  late final _boxes = [
    for (final b in all)
      (
        b.track.map((p) => p.x).reduce(math.min) - 40,
        b.track.map((p) => p.x).reduce(math.max) + 40,
        b.track.map((p) => p.z).reduce(math.min) - 40,
        b.track.map((p) => p.z).reduce(math.max) + 40,
      ),
  ];

  /// Metres from the edge of the nearest track, or more than 30.
  double clearOf(double x, double z) {
    var least = 1e9;
    for (var i = 0; i < all.length; i++) {
      final (left, right, top, bottom) = _boxes[i];
      if (x < left || x > right || z < top || z > bottom) continue;
      least = math.min(least, Beach._gap(all[i].track, x, z) - wide);
    }
    return least;
  }

  /// The beach whose sand this place belongs to.
  Beach? at(double x, double z) {
    for (final b in all) {
      final mid = b.line[b.line.length ~/ 2];
      if ((mid.x - x).abs() + (mid.z - z).abs() > b.length + 200) continue;
      if (Beach._gap(b.line, x, z) < 75) return b;
    }
    return null;
  }
}
