import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/gpu.dart' as gpu;
// ignore: implementation_imports
import 'package:scene_core/src/gpu/gpu.dart' show gpuHost;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';
import '../core/road_bed.dart';
import 'fetch.dart';
import 'slant.dart';
import 'work_queue.dart';

/// Lowers and lifts ground beside the road; see `RoadBed`.
typedef GradeGround = Iterable<void> Function(
  GroundTile tile,
  Float32List heights,
);

/// One square of real ground: heights, photo, and what grows there.
class GroundTile extends HeightGrid {
  GroundTile(this.ix, this.iz, this.size, this.samples, this.step, this.base);

  final int ix, iz;
  @override
  final int samples;
  @override
  final double size;
  final double step, base;

  @override
  double get x0 => ix * size;
  @override
  double get z0 => iz * size;

  @override
  late final Float32List heights;
  Texture2D? relief, photo, surf, coverWeights;

  /// Per 4 m: photo colour and ground class. Near tiles only.
  Uint8List? cover;
  Uint8List? plants;
  Uint8List? buildings;

  /// Optional town street JSON (`.st`) and building binary (`.bl`).
  Uint8List? streets;
  Uint8List? townBuildings;
  Uint8List? get streetData => streets;
  late final FmatMaterial ground;
  FmatMaterial? water;
  bool tidal = false;

  /// Still water on this tile, from its `.w` file.
  Uint8List? still;

  /// How near the shore is, as the surf map has it: 1 on land and at the
  /// water's edge, falling to 0 in the open. Kept where the photo's red would
  /// be, on squares of sea.
  double shut(double x, double z) {
    final c = cover;
    if (c == null) return 0;
    double one(int i, int j) {
      final k = (j.clamp(0, 255) * 256 + i.clamp(0, 255)) * 4;
      return c[k + 3] == 0 ? c[k] / 255 : 1;
    }

    final u = (x - x0) / size * 256 - .5, v = (z - z0) / size * 256 - .5;
    final i = u.floor(), j = v.floor(), fx = u - i, fz = v - j;
    final a = one(i, j) * (1 - fx) + one(i + 1, j) * fx;
    final b = one(i, j + 1) * (1 - fx) + one(i + 1, j + 1) * fx;
    return a * (1 - fz) + b * fz;
  }

  double low = 0, high = 0;

  /// Lowest and highest ground in each of 8 x 8 parts of the tile.
  final lows = Float32List(64), highs = Float32List(64);

  /// Lowest and highest ground in a square of this tile.
  (double, double) range(double x, double z, double side) {
    final n = math.max(1, (side / size * 8).round());
    final a = ((x - x0) / size * 8).round().clamp(0, 7);
    final b = ((z - z0) / size * 8).round().clamp(0, 7);
    var lo = double.infinity, hi = -double.infinity;
    for (var j = b; j < math.min(8, b + n); j++) {
      for (var i = a; i < math.min(8, a + n); i++) {
        lo = math.min(lo, lows[j * 8 + i]);
        hi = math.max(hi, highs[j * 8 + i]);
      }
    }
    return (lo, hi);
  }

  bool ready = false, dropped = false;

  /// Tunnel mouths to cut: both ends, half width and height. The shader has
  /// room for two, one for each direction. The last ones count.
  final holes = <(V3, V3, double, double)>[];

  /// Near tiles on the ocean come with a surf map. Low ground alone is not
  /// enough: pond beds are low too.
  bool get hasSea => size > 2000 ? low < .2 : surf != null;

  double at(int i, int j) =>
      heights[j.clamp(0, samples - 1) * samples + i.clamp(0, samples - 1)];

  /// Ground class under a point; see the `.c` files in docs/ROAD_DATA.md.
  int classAt(double x, double z) {
    final c = cover;
    if (c == null) return 3;
    final i = ((x - x0) / size * 256).floor().clamp(0, 255);
    final j = ((z - z0) / size * 256).floor().clamp(0, 255);
    return c[(j * 256 + i) * 4 + 3];
  }

  void place(V3 origin) {
    ground.parameters.setVec4(
      'tile',
      vm.Vector4(x0 - origin.x, z0 - origin.z, size, samples.toDouble()),
    );
    final cut = holes.reversed.take(2).toList();
    for (var i = 0; i < cut.length; i++) {
      final (a, b, wide, tall) = cut[i];
      ground.parameters
        ..setVec4('lift', vm.Vector4(step, base, 7, 1))
        ..setVec4(
          i == 0 ? 'hole_a' : 'hole_c',
          vm.Vector4(
            a.x - origin.x,
            a.z - origin.z, //
            b.x - origin.x,
            b.z - origin.z,
          ),
        )
        ..setVec4(
          i == 0 ? 'hole_b' : 'hole_d',
          vm.Vector4(a.y, b.y, wide, tall),
        );
    }
    water?.parameters.setVec4(
      'tile',
      vm.Vector4(
        x0 - origin.x,
        z0 - origin.z,
        size,
        surf == null
            ? 0
            : tidal
            ? 2
            : 1,
      ),
    );
  }

  /// Sends the heights to the picture again after they were changed.
  Iterable<void> redraw() sync* {
    final out = Uint8List(samples * samples * 4);
    yield* _measure();
    yield* _encode(out);
    if (dropped) return;
    relief?.gpuTexture.overwrite(ByteData.sublistView(out));
  }

  Iterable<void> _measure() sync* {
    final n = samples, h = heights, part = (n - 1) ~/ 8;
    for (var c = 0; c < 64; c++) {
      var lo = double.infinity, hi = -double.infinity;
      final i0 = (c % 8) * part, j0 = (c ~/ 8) * part;
      for (var j = j0; j <= j0 + part; j++) {
        for (var i = i0; i <= i0 + part; i++) {
          final v = h[j * n + i];
          if (v < lo) lo = v;
          if (v > hi) hi = v;
        }
      }
      lows[c] = lo;
      highs[c] = hi;
      if (c % 16 == 15) yield null;
    }
  }

  /// Height in the first two bytes, the slope in the others.
  Iterable<void> _encode(Uint8List out) sync* {
    final n = samples, h = heights, run = 2 * cell;
    for (var j = 0; j < n; j++) {
      final up = math.max(0, j - 1) * n, down = math.min(n - 1, j + 1) * n;
      final zs = (j == 0 || j == n - 1) ? 2.0 : 1.0;
      for (var i = 0; i < n; i++) {
        final k = j * n + i;
        final v = ((h[k] - base) / step).round().clamp(0, 65535);
        final xs = (i == 0 || i == n - 1) ? 2.0 : 1.0;
        final nx =
            (h[j * n + math.max(0, i - 1)] -
                h[j * n + math.min(n - 1, i + 1)]) *
            xs;
        final nz = (h[up + i] - h[down + i]) * zs;
        final l = 127.5 / math.sqrt(nx * nx + run * run + nz * nz);
        out[k * 4] = v >> 8;
        out[k * 4 + 1] = v & 255;
        out[k * 4 + 2] = (nx * l + 127.5).round();
        out[k * 4 + 3] = (nz * l + 127.5).round();
      }
      if (j % 48 == 47) yield null;
    }
  }

  void release() {
    if (dropped) return;
    dropped = true;
    for (final t in [?relief, ?photo, ?surf, ?coverWeights]) {
      final g = t.gpuTexture;
      gpuHost.releaseTexture(g);
    }
  }
}

/// Textures every ground tile shares.
class GroundKit {
  GroundKit(this.scrub, this.rock, this.rockBump, this.waves, this.verge);
  final Texture2D scrub, rock, rockBump, waves, verge;

  static Future<GroundKit> load() async {
    Future<Texture2D> t(String f, {bool data = false}) => Texture2D.fromAsset(
      'assets/world/ground/$f',
      content: data ? TextureContent.data : TextureContent.color,
    );
    final all = await Future.wait([
      t('scrub.jpg', data: true), t('rock_col.jpg'), //
      t('rock_nor.jpg', data: true), t('waves.png', data: true),
      t('verge.jpg', data: true),
    ]);
    all.forEach(Slant.add);
    return GroundKit(all[0], all[1], all[2], all[3], all[4]);
  }
}

const _edge = TextureSampling(addressMode: gpu.SamplerAddressMode.clampToEdge);
const _smooth = TextureSampling(
  mipmaps: false,
  addressMode: gpu.SamplerAddressMode.clampToEdge,
);

class GroundLoader {
  GroundLoader(this.files, this.kit, this.work, this.grade);
  final RouteFiles files;
  final GroundKit kit;
  final WorkQueue work;
  final GradeGround grade;
  bool mappedBuildings = false;

  Future<Uint8List?> _buildings(String path) async {
    if (mappedBuildings) {
      final mapped = await files.tryBytes('$path.bl');
      if (mapped != null) return mapped;
    }
    return files.tryBytes('$path.hs');
  }

  /// Let a surveyed island replace its low-resolution relief before normals
  /// and patch bounds are computed. The near driving surface is unaffected.
  void Function(HeightGrid)? fitFarRelief;

  Future<GroundTile?> near(
    int ix,
    int iz,
    bool Function() wanted, {
    bool hasSt = false,
  }) => _load(
    GroundTile(ix, iz, 1024, 513, .025, -60),
    'n/${ix}_$iz',
    true,
    wanted,
    hasSt: hasSt,
  );

  Future<GroundTile?> far(int ix, int iz, bool Function() wanted) => _load(
    GroundTile(ix, iz, 8192, 129, .03, -60),
    'f/${ix}_$iz',
    false,
    wanted,
  );

  Future<GroundTile?> _load(
    GroundTile t,
    String path,
    bool near,
    bool Function() wanted, {
    bool hasSt = false,
  }) async {
    try {
      return await _prepare(t, path, near, wanted, hasSt: hasSt);
    } finally {
      // A later decode can fail after an earlier texture was uploaded.
      if (!t.ready) t.release();
    }
  }

  Future<GroundTile?> _prepare(
    GroundTile t,
    String path,
    bool near,
    bool Function() wanted, {
    bool hasSt = false,
  }) async {
    final got = await Future.wait([
      files.tryBytes('$path.h'),
      files.tryBytes('$path.jpg'),
      if (near) ...[
        files.tryBytes('$path.s.png'),
        files.tryBytes('$path.c'),
        files.tryBytes('$path.p'),
        _buildings(path),
        if (hasSt) files.tryBytes('$path.st'),
      ],
    ]);
    if (got[0] == null || got[1] == null || !wanted()) return null;
    final materials = await Future.wait([
      loadFmatMaterial('assets/materials/ground.fmat'),
      loadFmatMaterial('assets/materials/water.fmat'),
    ]);
    if (!wanted()) return null;
    if (near) {
      t.cover = got[3];
      t.plants = got[4];
      t.buildings = got[5];
      if (hasSt && got.length > 6) t.streets = got[6];
      t.townBuildings = mappedBuildings ? got[5] : null;
    }
    final raw = got[0]!;
    final pixels = Uint8List(t.samples * t.samples * 4);
    await work.finish(_shape(t, raw, pixels, near), keep: wanted);
    if (!wanted()) return null;
    await Future<void>.delayed(Duration.zero);
    if (!wanted()) return null;
    t.relief = Texture2D.fromData(
      pixels,
      t.samples,
      t.samples,
      sampling: _smooth,
    );
    await Future<void>.delayed(Duration.zero);
    if (!wanted()) return null;
    t.photo = await Texture2D.fromEncodedBytes(got[1]!, sampling: _edge);
    Slant.add(t.photo!);
    if (!wanted()) return null;
    if (near && got[2] != null) {
      t.surf = await Texture2D.fromEncodedBytes(
        got[2]!,
        content: TextureContent.data,
        sampling: _smooth,
      );
    }
    if (!wanted()) return null;
    if (t.cover case final cover?) {
      await Future<void>.delayed(Duration.zero);
      if (!wanted()) return null;
      // Encode independent bare soil, rock, scrub and hardscape weights.
      // Filtering class numbers directly would turn a road edge into forest.
      const weights = <int>[
        0x000000ff, 0x000000ff, 0x0000ff00, 0, //
        0x00bc0000, 0x00ff0000, 0xff0000ff, 0x000000ff,
      ];
      final pixels = Uint32List(256 * 256);
      for (var i = 0; i < pixels.length; i++) {
        final kind = cover[4 * i + 3];
        pixels[i] = kind < weights.length ? weights[kind] : 0;
      }
      t.coverWeights = Texture2D.fromData(pixels, 256, 256, sampling: _smooth);
    }
    final nearest = gpu.SamplerOptions(
      minFilter: gpu.MinMagFilter.nearest,
      magFilter: gpu.MinMagFilter.nearest,
      widthAddressMode: gpu.SamplerAddressMode.clampToEdge,
      heightAddressMode: gpu.SamplerAddressMode.clampToEdge,
    );
    t.ground = materials[0]
      ..parameters.setVec4('lift', vm.Vector4(t.step, t.base, near ? 7 : 90, 0))
      ..parameters.setVec4(
        'world_km',
        vm.Vector4(t.x0 * 0.001, t.z0 * 0.001, t.size * 0.001, 0),
      )
      ..parameters.setFloat('detail', t.coverWeights == null ? 0 : 1)
      ..parameters.setTextureSource('relief_v', t.relief!, sampler: nearest)
      ..parameters.setTextureSource('land', t.photo!)
      ..parameters.setTextureSource('classes', t.coverWeights ?? t.photo!)
      ..parameters.setTextureSource('verge', kit.verge)
      ..parameters.setTextureSource('scrub', kit.scrub)
      ..parameters.setTextureSource('rock_col', kit.rock)
      ..parameters.setTextureSource('rock_nor', kit.rockBump);
    if (t.surf != null) {
      t.water = materials[1]
        ..parameters.setTextureSource('waves', kit.waves)
        ..parameters.setTextureSource('surf', t.surf!)
        ..parameters.setTextureSource('surf_v', t.surf!);
    }
    t.ready = true;
    return t;
  }

  Iterable<void> _shape(
    GroundTile t,
    Uint8List raw,
    Uint8List out,
    bool near,
  ) sync* {
    final n = t.samples, src = ByteData.sublistView(raw);
    final h = t.heights = Float32List(n * n);
    var low = double.infinity, high = -double.infinity;
    for (var j = 0; j < n; j++) {
      for (var i = 0; i < n; i++) {
        final k = j * n + i;
        final v = src.getUint16(k * 2, Endian.little) * t.step + t.base;
        h[k] = v;
        if (v < low) low = v;
        if (v > high) high = v;
      }
      if (j % 96 == 95) yield null;
    }
    t
      ..low = low
      ..high = high;
    if (near) {
      yield* grade(t, h);
    } else {
      fitFarRelief?.call(t);
    }
    yield* t._measure();
    yield* t._encode(out);
  }
}
