import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';

import 'redwood_model.dart';
import 'slant.dart';

/// The redwoods of a grove at High: fluted trunks with furrowed bark, and
/// crowns of thin hanging branches. Only the tall trees by the Big Sur River
/// use them; every other level keeps the lighter ones.
class Forest {
  Forest._(this.material);
  final FmatMaterial material;

  /// What lies on the ground under them; see ground.fmat and pavement.fmat.
  late final Texture2D floor;
  late final MeshGeometry fern = _geometry(swordFern(3));
  final _meshes = <MeshGeometry>[], _shades = <MeshGeometry>[];
  static final _unseen = UnlitMaterial()..doubleSided = true;

  static Future<Forest> load() async =>
      Forest._(await loadFmatMaterial('assets/materials/redwood.fmat'));

  /// Whether the pictures and meshes are here. Only High needs them, so the
  /// other levels neither download nor keep them.
  bool get ready => _ready;
  bool _ready = false;
  Future<void>? _filling;
  bool get filling => _filling != null && !_ready;
  Future<void> fill() => _filling ??= _fill();

  Future<void> _fill() async {
    const dir = 'assets/world/forest';
    const few = TextureSampling(maxMipmapLevels: 6);
    final (bark, spray, distant, ground) = await (
      Texture2D.fromAsset('$dir/bark.jpg', content: TextureContent.data),
      Texture2D.fromAsset('$dir/spray.webp'),
      Texture2D.fromAsset('$dir/distant.webp', sampling: few),
      Texture2D.fromAsset('$dir/floor.webp', sampling: few),
    ).wait;
    Slant.add(floor = ground);
    material.parameters
      ..setTextureSource('bark', bark)
      ..setTextureSource('spray', spray)
      ..setTextureSource('distant', distant);
    for (var i = 0; i < Redwood.variants; i++) {
      final tree = Redwood(i);
      _meshes
        ..add(_geometry(tree.near()))
        ..add(_geometry(tree.middle()));
      _shades.add(redwoodShade(40 + i));
      // One kind a frame.
      await Future<void>.delayed(const Duration(milliseconds: 4));
    }
    _ready = true;
  }

  static MeshGeometry _geometry(RedwoodMesh mesh) => MeshGeometry.fromArrays(
    positions: mesh.p,
    normals: mesh.n,
    texCoords: mesh.t,
    texCoords1: mesh.m,
    indices: mesh.i,
    retainCpuData: false,
  );

  /// Seen from afar: one of four pictures, on a sheet that turns to the eye.
  late final MeshGeometry portrait = () {
    final positions = <double>[], uv = <double>[], parts = <double>[];
    for (final (x, y) in const [
      (-1.0, 0.0),
      (1.0, 0.0),
      (1.0, 1.0),
      (-1.0, 1.0),
    ]) {
      positions.addAll([.56 * x, 1.02 * y - .01, 0]);
      uv.addAll([.5 + .5 * x, 1 - y]);
      parts.addAll([8, 0]);
    }
    return MeshGeometry.fromArrays(
      positions: Float32List.fromList(positions),
      texCoords: Float32List.fromList(uv),
      texCoords1: Float32List.fromList(parts),
      // Wound to face the eye once redwood.fmat has turned it. The other way
      // round the engine takes it as seen edge-on, and lays the sky over it.
      indices: Uint16List.fromList(const [0, 2, 1, 0, 3, 2]),
    );
  }();

  static int variantAt(double x, double z) =>
      ((x * 13).floor() * 31 + (z * 11).floor() * 17) & 3;

  /// An empty batch for one kind of tree: 0 its shade, 1 near, 2 middle.
  (InstancedMesh, Node) batch(int index) {
    final kind = index ~/ 3, level = index % 3;
    final mesh = InstancedMesh(
      geometry: level == 0 ? _shades[kind] : _meshes[kind * 2 + level - 1],
      material: level == 0 ? _unseen : material,
      cullInstances: true,
    );
    return (
      mesh,
      Node(name: const ['Shade', 'Near redwoods', 'Middle redwoods'][level])
        ..shadowCastingMode = level == 0
            ? ShadowCastingMode.shadowsOnly
            : ShadowCastingMode.off
        ..addComponent(InstancedMeshComponent(mesh)),
    );
  }
}

/// What a redwood at High throws on the ground, the mist and its neighbours.
/// The tree people see is far too fine to draw into the sun's picture for a
/// whole grove. This one has the same trunk and as many gaps, in a hundredth
/// of the triangles. Model space is a tree's: 1 tall, 1 wide, foot at zero.
MeshGeometry redwoodShade(int seed) {
  final random = math.Random(seed);
  final positions = <double>[], indices = <int>[];
  int at(double x, double y, double z) {
    positions.addAll([x, y, z]);
    return positions.length ~/ 3 - 1;
  }

  void face(int a, int b, int c) => indices.addAll([a, b, c]);
  const sides = 5;
  // A little inside the real bark, or a trunk would shade itself.
  final rings = [
    for (final (h, r) in const [
      (-.03, .058),
      (.02, .046),
      (.5, .030),
      (.97, .004),
    ])
      [
        for (var i = 0; i < sides; i++)
          at(
            r * math.cos(i * 2 * math.pi / sides),
            h,
            r * math.sin(i * 2 * math.pi / sides),
          ),
      ],
  ];
  for (var k = 1; k < rings.length; k++) {
    for (var i = 0; i < sides; i++) {
      final j = (i + 1) % sides;
      face(rings[k - 1][i], rings[k - 1][j], rings[k][j]);
      face(rings[k - 1][i], rings[k][j], rings[k][i]);
    }
  }
  const branches = 84;
  for (var i = 0; i < branches; i++) {
    final h = .40 + .57 * math.pow((i + random.nextDouble()) / branches, 1.05);
    final turn = i * 2.399963 + random.nextDouble() * .9;
    final far = redwoodReach(h) * (.62 + .5 * random.nextDouble());
    final c = math.cos(turn), s = math.sin(turn);
    final droop = .035 + .05 * random.nextDouble();
    // Slivers with light between them, not one broad blade.
    for (var j = 0; j < 3; j++) {
      final from = far * (.10 + .30 * j), to = far * (.46 + .27 * j);
      final wide = far * (.15 - .025 * j) * (.7 + .6 * random.nextDouble());
      final off = (random.nextDouble() - .5) * far * .30;
      final y = h - droop * (j + .5) * .4, m = (from + to) / 2;
      final a = at(c * from, y + .006, s * from);
      final b = at(c * to - s * off, y - .012, s * to + c * off);
      final l = at(c * m - s * (off + wide), y, s * m + c * (off + wide));
      final r = at(c * m - s * (off - wide), y, s * m + c * (off - wide));
      face(a, l, r);
      face(l, b, r);
    }
  }
  return MeshGeometry.fromArrays(
    positions: Float32List.fromList(positions),
    indices: Uint16List.fromList(indices),
  );
}

/// How far the branches of a redwood reach at a height, both 0 to 1: a long
/// narrow crown, widest a third of the way up it.
double redwoodReach(double h) {
  final up = ((h - .36) / .64).clamp(0.0, 1.0);
  return .5 * math.min(1, .45 + up * 2.2) * math.pow(1 - up, .72) * 1.12;
}
