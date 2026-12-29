import 'dart:math' as math;

import 'contracts.dart';

/// What the car ran into, for sound, shake and the log.
enum Solid {
  car,
  rail,
  divider,
  bridge,
  tunnel,
  pole,
  sign,
  tree,
  building,
  marker,
}

/// Something round and upright: a pole, a sign post, a trunk.
class Post {
  const Post(this.x, this.z, this.radius, this.low, this.high, this.kind);
  final double x, z, radius, low, high;
  final Solid kind;
}

/// A building's walls, seen from above.
class Block {
  Block(this.ring, this.low, this.high) {
    var x0 = double.infinity, z0 = double.infinity;
    var x1 = -double.infinity, z1 = -double.infinity, twice = 0.0;
    for (var i = 0; i < ring.length; i++) {
      final a = ring[i], b = ring[(i + 1) % ring.length];
      x0 = math.min(x0, a.x);
      x1 = math.max(x1, a.x);
      z0 = math.min(z0, a.z);
      z1 = math.max(z1, a.z);
      twice += a.x * b.z - b.x * a.z;
    }
    left = x0;
    right = x1;
    top = z0;
    bottom = z1;
    turn = twice < 0 ? -1 : 1;
  }

  final List<V3> ring;
  final double low, high;
  late final double left, right, top, bottom;

  /// Which way round the corners run.
  late final double turn;

  bool near(double x, double z, double reach) =>
      x > left - reach &&
      x < right + reach &&
      z > top - reach &&
      z < bottom + reach;

  /// The way out of the building from a point inside it, or null outside.
  (V3 normal, double depth)? out(double x, double z) {
    var inside = false, least = double.infinity;
    var way = V3.zero;
    for (var i = 0; i < ring.length; i++) {
      final a = ring[i], b = ring[(i + 1) % ring.length];
      if ((a.z > z) != (b.z > z) &&
          x < (b.x - a.x) * (z - a.z) / (b.z - a.z) + a.x) {
        inside = !inside;
      }
      final ex = b.x - a.x, ez = b.z - a.z, l = ex * ex + ez * ez;
      if (l < 1e-6) continue;
      final t = (((x - a.x) * ex + (z - a.z) * ez) / l).clamp(0.0, 1.0);
      final dx = a.x + ex * t - x, dz = a.z + ez * t - z;
      final d = math.sqrt(dx * dx + dz * dz);
      if (d < least) {
        least = d;
        final k = turn / math.sqrt(l);
        way = V3(ez * k, 0, -ex * k);
      }
    }
    return inside ? (way, least) : null;
  }
}

/// Buildings by place, added and dropped with the ground they stand on.
class BlockMap {
  static const _cell = 64.0;
  final _cells = <(int, int), List<Block>>{};
  final _owned = <Object, List<Block>>{};

  int get length => _owned.values.fold(0, (n, l) => n + l.length);

  void add(Object owner, Block b) {
    (_owned[owner] ??= []).add(b);
    _each(b, (key) => (_cells[key] ??= []).add(b));
  }

  void drop(Object owner) {
    for (final b in _owned.remove(owner) ?? const <Block>[]) {
      _each(b, (key) {
        final cell = _cells[key];
        cell?.remove(b);
        if (cell != null && cell.isEmpty) _cells.remove(key);
      });
    }
  }

  void _each(Block b, void Function((int, int)) run) {
    for (
      var i = (b.left / _cell).floor();
      i <= (b.right / _cell).floor();
      i++
    ) {
      for (
        var j = (b.top / _cell).floor();
        j <= (b.bottom / _cell).floor();
        j++
      ) {
        run((i, j));
      }
    }
  }

  /// Blocks whose outline comes within [reach] of a point.
  Set<Block> near(double x, double z, double reach) {
    final found = <Block>{};
    for (
      var i = ((x - reach) / _cell).floor();
      i <= ((x + reach) / _cell).floor();
      i++
    ) {
      for (
        var j = ((z - reach) / _cell).floor();
        j <= ((z + reach) / _cell).floor();
        j++
      ) {
        for (final b in _cells[(i, j)] ?? const <Block>[]) {
          if (b.near(x, z, reach)) found.add(b);
        }
      }
    }
    return found;
  }
}
