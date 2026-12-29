import 'dart:math' as math;

/// The waves that assets/materials/water.fmat draws, for a car that floats on
/// them. Change the two together.
abstract final class Sea {
  // Cycles in 32,768 m east and south, angular speed, amplitude in metres.
  static const _swell = [
    (173.0, 109.0, .620, .86),
    (297.0, 72.0, .758, .46),
    (359.0, 393.0, 1.001, .23),
  ];
  static const _turn = 2 * math.pi / 32768;

  /// Height of the surface above sea level. [shut] is 1 at the water's edge
  /// and on land, and falls to 0 in the open. [tidal] water has no surf.
  static double height(
    double x,
    double z,
    double time,
    double shut, {
    bool tidal = false,
  }) {
    var y = 0.0;
    final open = 1 - _smooth(.02, .42, shut);
    if (open > 0) {
      for (final (east, south, pace, tall) in _swell) {
        y += tall * math.cos((east * x + south * z) * _turn - pace * time);
      }
      y *= open;
    }
    if (tidal) return y;
    return y +
        _smooth(.62, .97, shut) * wash(x, z, time) +
        _surf(x, z, time, shut);
  }

  /// How high the last of a wave runs up the sand, 0 to .34 m.
  static double wash(double x, double z, double time) {
    final a = (211 * x + 97 * z) * _turn - .83 * time;
    final b = (-143 * x + 389 * z) * _turn - .31 * time;
    return .17 *
        (1 + math.sin(a + .5 * math.sin(a))) *
        (.72 + .28 * math.sin(b));
  }

  /// Broken waves rolling in over the shallows, one behind the other.
  static double _surf(double x, double z, double time, double shut) {
    final out = -28 * math.log(math.max(shut, .0004));
    final some = _smooth(2, 12, out) * (1 - _smooth(28, 62, out));
    if (some <= 0) return 0;
    final bend = .9 * math.sin((311 * x + 157 * z) * _turn);
    final top = .5 + .5 * math.sin(out * .24 + time * .78 + bend);
    return .26 * top * top * some;
  }

  static double _smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }
}
