import 'dart:math' as math;
import 'dart:typed_data';

/// The redwoods of a grove at High, grown from a number. No Flutter here, so
/// that tool/plants/redwoods.dart can grow the same trees to photograph them
/// for the distance.
///
/// Heights are shares of the tree's height. Crowns are as wide as the tree's
/// width is 1, trunks in shares of the height: a wide crown has no thicker
/// trunk. redwood.fmat puts the two together.
class RedwoodMesh {
  final positions = <double>[], normals = <double>[];
  final uv = <double>[], metadata = <double>[];
  final indices = <int>[];

  int get count => positions.length ~/ 3;

  int _add(
    double x,
    double y,
    double z,
    double nx,
    double ny,
    double nz,
    double u,
    double v,
    double part,
    double open,
  ) {
    final l = math.max(1e-6, math.sqrt(nx * nx + ny * ny + nz * nz));
    positions.addAll([x, y, z]);
    normals.addAll([nx / l, ny / l, nz / l]);
    uv.addAll([u, v]);
    metadata.addAll([part, open]);
    return count - 1;
  }

  Float32List get p => Float32List.fromList(positions);
  Float32List get n => Float32List.fromList(normals);
  Float32List get t => Float32List.fromList(uv);
  Float32List get m => Float32List.fromList(metadata);
  Uint16List get i => Uint16List.fromList(indices);
}

/// Parts of a tree, added to four times its level: 0 near, 1 middle, 2 far.
abstract final class RedwoodPart {
  static const trunk = 0.0, leaf = 1.0, limb = 2.0, fern = 3.0;
}

/// A crown's width over its tree's height, where nothing else is known.
const redwoodWidth = .265;

class _Branch {
  _Branch(this.height, this.turn, this.length, this.rise, this.droop, this.k);
  final double height, turn, length, rise, droop;
  final int k;
}

class Redwood {
  Redwood(int variant)
    : _random = math.Random(977 + variant * 31),
      low = const [.30, .43, .36, .50][variant],
      full = const [1.0, .86, .94, .80][variant],
      blunt = const [.70, .52, .62, .44][variant] {
    final n = 156 - variant * 10;
    for (var i = 0; i < n; i++) {
      final f = (i + _random.nextDouble()) / n;
      final h = low + (.985 - low) * math.pow(f, .94);
      // Gaps and tufts: no real crown is a cone.
      final whim = .62 + .52 * _random.nextDouble();
      final gap = _random.nextDouble() < .10 ? .45 : 1.0;
      _branches.add(
        _Branch(
          h,
          i * 2.399963 + (_random.nextDouble() - .5) * 1.3,
          math.max(.045, reach(h) * whim * gap),
          // Young branches at the top point up, old ones hang.
          -.16 + .62 * math.pow(f, 1.5) + (_random.nextDouble() - .5) * .16,
          .26 + .34 * _random.nextDouble() - .16 * f,
          i,
        ),
      );
    }
    for (var i = 0; i < 3; i++) {
      _lobes.add(_random.nextDouble() * 2 * math.pi);
    }
  }

  static const variants = 4;
  final math.Random _random;
  final double low, full, blunt;
  final _branches = <_Branch>[];
  final _lobes = <double>[];

  double reach(double h) {
    final up = ((h - low) / (1 - low)).clamp(0.0, 1.0);
    return .5 * full * math.min(1, .55 + up * 2.4) * math.pow(1 - up, blunt) +
        .012;
  }

  /// Radius of the bark at a height, in shares of the tree's height. At
  /// breast height it is what `TreeModel.radius` says, since cars hit that.
  double _radius(double h, double a) {
    final up = h.clamp(0.0, 1.0);
    final taper = .0150 * math.pow(1 - up, .82) + .0007;
    final foot = math.exp(-math.max(0, h) * 74);
    final folds =
        .5 * math.sin(3 * a + _lobes[0]) +
        .34 * math.sin(5 * a + _lobes[1]) +
        .22 * math.sin(8 * a + _lobes[2]);
    final flutes = .035 * math.sin(11 * a + _lobes[1] + 9 * h);
    return taper *
        (1 + .035 * folds + flutes + foot * (.40 + .42 * folds)) *
        (h < 0 ? 1 - h * 9 : 1);
  }

  void _trunk(RedwoodMesh mesh, int sides, List<double> heights, double level) {
    final rows = <int>[];
    for (final h in heights) {
      rows.add(mesh.count);
      // A trunk is never quite straight.
      final sx = .0035 * math.sin(h * 7 + _lobes[0]) * math.min(1, h * 6);
      final sz = .0035 * math.sin(h * 5 + _lobes[1]) * math.min(1, h * 6);
      for (var i = 0; i <= sides; i++) {
        final a = i * 2 * math.pi / sides;
        final r = _radius(h, a);
        final next = (_radius(h, a + .05) - _radius(h, a - .05)) / (.10 * r);
        final c = math.cos(a), s = math.sin(a);
        final spread = h < .05 ? .9 * math.exp(-h.abs() * 74) : .02;
        mesh._add(
          c * r + sx,
          h,
          s * r + sz,
          c + s * next,
          spread,
          s - c * next,
          i / sides,
          h,
          level * 4 + RedwoodPart.trunk,
          1,
        );
      }
    }
    for (var k = 1; k < rows.length; k++) {
      for (var i = 0; i < sides; i++) {
        final a = rows[k - 1] + i, b = rows[k] + i;
        mesh.indices.addAll([a, b, b + 1, a, b + 1, a + 1]);
      }
    }
  }

  /// One branch as a bent leaf of needles, folded along its stem, and maybe a
  /// second one hanging from it like a curtain.
  void _needles(
    RedwoodMesh mesh,
    _Branch b,
    int rows,
    double wide,
    double level, {
    bool curtain = false,
  }) {
    final c = math.cos(b.turn), s = math.sin(b.turn);
    final random = math.Random(b.k * 7 + (curtain ? 3 : 0));
    final roll = curtain
        ? 1.15 + .4 * random.nextDouble()
        : (random.nextDouble() - .5) * .9;
    final from = curtain ? .22 : 0.0, length = b.length * (curtain ? .86 : 1);
    final half = length * wide * (curtain ? .40 : .5);
    final picture = b.k.isEven ? 0.0 : .4, flip = random.nextBool();
    final up = ((b.height - low) / (1 - low)).clamp(0.0, 1.0);
    final start = mesh.count;
    for (var r = 0; r <= rows; r++) {
      final t = r / rows, d = from * b.length + t * length;
      final along = d / b.length;
      final y =
          b.height +
          redwoodWidth * b.length * (b.rise * along - b.droop * along * along);
      final slope = b.rise - 2 * b.droop * along;
      for (var e = -1; e <= 1; e++) {
        // The two halves sag from the stem.
        final off = e * half, sag = e == 0 ? 0.0 : half * .30;
        final ox = -s * off * math.cos(roll), oz = c * off * math.cos(roll);
        final oy = (off * math.sin(roll) - sag) * redwoodWidth;
        final light = e == 0 ? .82 : 1.0;
        mesh._add(
          c * d + ox,
          y + oy - (curtain ? t * half * .35 * redwoodWidth : 0),
          s * d + oz,
          // Lit as part of a round crown more than as a flat card.
          c * (.62 - .5 * slope) - s * (e * .45 + math.sin(roll) * .3),
          .74 + .2 * up,
          s * (.62 - .5 * slope) + c * (e * .45 + math.sin(roll) * .3),
          picture + .4 * (flip ? .5 - e * .5 : .5 + e * .5),
          1 - t * .985,
          level * 4 + RedwoodPart.leaf,
          // Dark next to the trunk and low in the crown.
          ((.20 + .80 * math.pow(along.clamp(0, 1), .85)) *
                  (.58 + .42 * up) *
                  light)
              .clamp(0.0, 1.0),
        );
      }
    }
    for (var r = 0; r < rows; r++) {
      for (var e = 0; e < 2; e++) {
        final a = start + r * 3 + e;
        mesh.indices.addAll([a, a + 1, a + 4, a, a + 4, a + 3]);
      }
    }
  }

  /// The bare inner part of a branch, or a dead stub.
  void _limb(RedwoodMesh mesh, _Branch b, double to, double thick) {
    final c = math.cos(b.turn), s = math.sin(b.turn);
    final start = mesh.count;
    for (var r = 0; r < 3; r++) {
      final along = to * r / 2, d = along * b.length;
      final y =
          b.height +
          redwoodWidth * b.length * (b.rise * along - b.droop * along * along);
      final w = thick * (1 - .4 * r);
      for (var i = 0; i < 3; i++) {
        final a = i * 2 * math.pi / 3;
        mesh._add(
          c * d - s * w * math.cos(a),
          y + redwoodWidth * w * math.sin(a),
          s * d + c * w * math.cos(a),
          -s * math.cos(a),
          math.sin(a),
          c * math.cos(a),
          i / 9,
          b.height + d,
          RedwoodPart.limb,
          .45 + .4 * along,
        );
      }
    }
    for (var r = 0; r < 2; r++) {
      for (var i = 0; i < 3; i++) {
        final j = (i + 1) % 3, a = start + r * 3;
        mesh.indices.addAll([
          a + i,
          a + j,
          a + 3 + j,
          a + i,
          a + 3 + j,
          a + 3 + i,
        ]);
      }
    }
  }

  RedwoodMesh near() {
    final mesh = RedwoodMesh();
    _trunk(mesh, 30, const [
      -.055, -.012, 0, .003, .007, .013, .022, .036, .06, .10, //
      .16, .24, .34, .46, .60, .75, .90, 1,
    ], 0);
    final random = math.Random(5);
    for (var i = 0; i < 13; i++) {
      final h =
          .10 + (low - .06) * math.pow((i + random.nextDouble()) / 13, .7);
      _limb(
        mesh,
        _Branch(
          h,
          i * 2.1 + random.nextDouble(),
          .09 + .10 * random.nextDouble(),
          -.1 - .5 * random.nextDouble(),
          .3,
          i,
        ),
        1,
        .0045,
      );
    }
    for (final b in _branches) {
      if (b.length > .10) _limb(mesh, b, .5, .0062);
      _needles(mesh, b, 4, .60, 0);
      if (b.length > .12) _needles(mesh, b, 3, .60, 0, curtain: true);
    }
    return mesh;
  }

  RedwoodMesh middle() {
    final mesh = RedwoodMesh();
    _trunk(mesh, 9, const [-.05, 0, .006, .02, .06, .2, .45, .75, 1], 1);
    for (final b in _branches) {
      if (b.k % 3 == 1) continue;
      _needles(mesh, b, 2, .76, 1);
      if (b.length > .14 && b.k.isEven) {
        _needles(mesh, b, 2, .70, 1, curtain: true);
      }
    }
    return mesh;
  }
}

/// A sword fern a metre tall: fronds that rise from one point and arch over.
RedwoodMesh swordFern(int seed) {
  final mesh = RedwoodMesh();
  final random = math.Random(seed);
  const fronds = 15, rows = 3;
  for (var i = 0; i < fronds; i++) {
    final a = i * 2.399963 + random.nextDouble() * .6;
    final c = math.cos(a), s = math.sin(a);
    // Young fronds stand up in the middle, old ones lie down round them.
    final age = i / (fronds - 1);
    final long = .80 + .42 * random.nextDouble();
    final out = long * (.48 + .52 * age), top = long * (.70 - .36 * age);
    final half = .100 + .026 * random.nextDouble();
    final twist = (random.nextDouble() - .5) * .7;
    final start = mesh.count;
    for (var r = 0; r <= rows; r++) {
      final t = r / rows;
      final far = out * (.35 * t + .65 * t * t);
      final y = top * (1.75 * t - (.75 + .45 * age) * t * t);
      for (var e = -1; e <= 1; e++) {
        final off = e * half * (1 + .2 * t);
        mesh._add(
          c * far - s * off,
          y - (e == 0 ? 0 : half * .35) + off * twist * t,
          s * far + c * off,
          c * (.25 + .5 * t) - s * e * .5,
          .8,
          s * (.25 + .5 * t) + c * e * .5,
          .8 + .2 * (.5 + e * .49),
          1 - t * .97,
          RedwoodPart.fern,
          (.16 + .84 * t) * (e == 0 ? .85 : 1),
        );
      }
    }
    for (var r = 0; r < rows; r++) {
      for (var e = 0; e < 2; e++) {
        final k = start + r * 3 + e;
        mesh.indices.addAll([k, k + 1, k + 4, k, k + 4, k + 3]);
      }
    }
  }
  return mesh;
}
