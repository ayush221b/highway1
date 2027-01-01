import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';
import 'clearance.dart';
import 'forest_trees.dart';
import 'tree_data.dart';
import 'tree_planting.dart';

export 'tree_data.dart' show TreeMesh, TreeModel;

extension on TreeMesh {
  MeshGeometry build() => MeshGeometry.fromArrays(
    positions: positions,
    normals: normals,
    texCoords: uv,
    texCoords1: metadata,
    indices: indices,
    retainCpuData: false,
  );
}

/// Cross sections of the redwood in cell 5 of plants.png, measured in
/// fractions of the original quad. Leave room for the filtered edge of
/// the needles. Most of the transparent area is either side of the trunk.
const riverOutline = [
  (0.0, .33, .60),
  (.212, .30, .62),
  (.33, .245, .83),
  (.43, 0.0, 1.0),
  (.72, 0.0, 1.0),
  (1.0, .335, .735),
];

MeshGeometry _riverPortrait() {
  final positions = <double>[], uv = <double>[], kinds = <double>[];
  final indices = <int>[];
  for (final (height, left, right) in riverOutline) {
    final i = positions.length ~/ 3;
    for (final x in [left, right]) {
      positions.addAll([x - .5, height, 0]);
      // Interpolate the original clamped endpoints in grove.fmat.
      uv.addAll([.018 + .964 * x, .996 - .984 * height]);
      kinds.addAll([4, 0]);
    }
    if (i != 0) indices.addAll([i - 2, i - 1, i + 1, i - 2, i + 1, i]);
  }
  return MeshGeometry.fromArrays(
    positions: Float32List.fromList(positions),
    texCoords: Float32List.fromList(uv),
    texCoords1: Float32List.fromList(kinds),
    indices: Uint16List.fromList(indices),
  );
}

class TreeLibrary {
  TreeLibrary._(this.material, this.models, this.bounds);
  final TreeBounds bounds;
  final FmatMaterial material;
  final List<MeshGeometry> models;
  late final MeshGeometry riverPortrait = _riverPortrait();

  /// The redwoods of a grove as High draws them.
  late final Forest forest;

  static Future<TreeLibrary> load(Texture2D distant) async {
    const sampling = TextureSampling(maxMipmapLevels: 6);
    final (data, material, bark, sprays) = await (
      rootBundle.load('assets/world/trees.bin'),
      loadFmatMaterial('assets/materials/grove.fmat'),
      Texture2D.fromAsset('assets/world/trunks.jpg', sampling: sampling),
      Texture2D.fromAsset('assets/world/sprays.png', sampling: sampling),
    ).wait;
    material.parameters
      ..setTextureSource('bark', bark)
      ..setTextureSource('sprays', sprays)
      ..setTextureSource('distant', distant);
    final bounds = TreeBounds();
    final models = <MeshGeometry>[];
    for (final mesh in TreeMesh.decode(data)) {
      bounds.include(mesh);
      models.add(mesh.build());
    }
    return TreeLibrary._(material, models, bounds)
      ..forest = await Forest.load();
  }
}

class _Tree {
  _Tree(
    this.x,
    this.z,
    this.index,
    this.picture,
    this.source, {
    required this.redwood,
  }) : variant = Forest.variantAt(x, z);
  final InstancedMesh source;
  final double x, z;
  final int index, picture;

  /// Whether High draws it as one of its own redwoods, and which kind.
  final bool redwood;
  final int variant;
}

/// Reuse the same instance buffers as the camera moves. The distant batch
/// already owns every transform and tint, so the grid only needs its indices.
class _Batch {
  _Batch(this.mesh, this.node);
  final InstancedMesh mesh;
  final Node node;
  final assigned = <_Tree>[];
  int used = 0;

  void finish({bool visible = true}) {
    while (assigned.length > used) {
      assigned.removeLast();
      mesh.removeInstanceAt(assigned.length);
    }
    node.visible = visible && used > 0;
    used = 0;
  }
}

/// One set per streamed tile, shared by street, survey and regional planting.
/// Only the baked pictures are resident across the entire tile. The two mesh
/// bands overlap by more than one update step. The shader handles the fade.
class TreeStand extends TreePlanting {
  TreeStand(
    this.library,
    this.node,
    this.x0,
    this.z0,
    MeshGeometry cards, {
    Clearance? clearance,
  }) : pictures = InstancedMesh(geometry: cards, material: library.material),
       super(library.bounds, clearance) {
    _backdrop
      ..shadowCastingMode = ShadowCastingMode.off
      ..addComponent(InstancedMeshComponent(pictures));
    node.add(_backdrop);
  }
  final TreeLibrary library;
  final Node node;
  final double x0, z0;
  final InstancedMesh pictures;
  final _backdrop = Node(name: 'Distant trees');
  late final InstancedMesh _redwoods = _addRedwoods();
  final _redwoodCards = Node(name: 'River redwoods');
  late final InstancedMesh _portraits = _addPortraits();
  final _portraitCards = Node(name: 'Distant redwoods');

  InstancedMesh _addPortraits() {
    final mesh = InstancedMesh(
      geometry: library.forest.portrait,
      material: library.forest.material,
    );
    _backdrop.add(
      _portraitCards
        ..visible = _deep
        ..shadowCastingMode = ShadowCastingMode.off
        ..addComponent(InstancedMeshComponent(mesh)),
    );
    return mesh;
  }

  InstancedMesh _addRedwoods() {
    final mesh = InstancedMesh(
      geometry: library.riverPortrait,
      material: library.material,
    );
    _backdrop.add(
      _redwoodCards
        ..visible = !_deep
        ..shadowCastingMode = ShadowCastingMode.off
        ..addComponent(InstancedMeshComponent(mesh)),
    );
    return mesh;
  }

  double _left = double.infinity, _right = double.negativeInfinity;
  double _front = double.infinity, _back = double.negativeInfinity;
  final _cells = <(int, int), List<_Tree>>{};
  final _batches = <int, _Batch>{};
  final _transform = vm.Matrix4.zero();
  final _color = vm.Vector4.zero();
  double _x = double.infinity, _z = double.infinity;
  static const _cell = 48.0;

  @override
  void drawTree(
    TreeModel model,
    double x,
    double y,
    double z,
    double height,
    double yaw,
    double width,
    double shade,
    double hue,
    double warm, {
    double? depth,
    bool river = false,
  }) {
    final lx = x - x0, lz = z - z0;
    final c = math.cos(yaw), s = math.sin(yaw);
    if (model == TreeModel.cypress ||
        model == TreeModel.plane ||
        model == TreeModel.pine ||
        model == TreeModel.ornamental) {
      warm += (hue - .5) * .94;
      shade *= 1 + .095 * s;
    }
    _color.setValues(
      model.r * shade * (.88 + .24 * hue + .18 * warm),
      model.g * shade * (.90 + .20 * hue),
      model.b * shade * (.97 - .14 * warm),
      model.cell / 16.0,
    );
    final variant = ((x * 17).floor() ^ (z * 19).floor()) & 1;
    final key = ((lx / _cell).floor(), (lz / _cell).floor());
    _transform.setValues(
      c * width,
      0,
      -s * width,
      0,
      0,
      height,
      0,
      0,
      s * (depth ?? width),
      0,
      c * (depth ?? width),
      0,
      lx,
      y,
      lz,
      1,
    );
    _left = math.min(_left, x);
    _right = math.max(_right, x);
    _front = math.min(_front, z);
    _back = math.max(_back, z);
    final source = river && model == TreeModel.redwood ? _redwoods : pictures;
    final picture = source.addInstance(_transform, color: _color);
    final redwood = model == TreeModel.redwood;
    if (redwood) {
      final cell = _color.a;
      _color.a = (Forest.variantAt(lx, lz) + .5) / 4;
      _portraits.addInstance(_transform, color: _color);
      _color.a = cell;
    }
    (_cells[key] ??= []).add(
      _Tree(
        lx,
        lz,
        model.index * 4 + variant * 2,
        picture,
        source,
        redwood: redwood,
      ),
    );
    _x = double.infinity;
  }

  bool hasTreeNear(double x, double z, double radius) {
    final lx = x - x0, lz = z - z0;
    for (
      var i = ((lx - radius) / _cell).floor();
      i <= ((lx + radius) / _cell).floor();
      i++
    ) {
      for (
        var j = ((lz - radius) / _cell).floor();
        j <= ((lz + radius) / _cell).floor();
        j++
      ) {
        final entries = _cells[(i, j)];
        if (entries == null) continue;
        for (final tree in entries) {
          final dx = tree.x - lx, dz = tree.z - lz;
          if (dx * dx + dz * dz < radius * radius) return true;
        }
      }
    }
    return false;
  }

  /// At High the redwoods of a grove shade the ground, the mist and each other
  /// as far as the sun's picture reaches, not only the nearest ones.
  bool get deep => _deep;
  bool _deep = false;
  set deep(bool value) {
    if (value == _deep) return;
    _deep = value;
    _x = double.infinity;
    _redwoodCards.visible = !value;
    _portraitCards.visible = value;
  }

  static const _shadeReach = 168.0;
  double get _span => _deep ? _shadeReach : 114;

  void follow(V3 eye, {double reach = 4096, V3? prepare}) {
    // Whole batches past the shader fade don't need a draw. Test the
    // planted bounds since a sidewalk can extend past its parent tile.
    final bx = math.max(0.0, math.max(_left - eye.x, eye.x - _right));
    final bz = math.max(0.0, math.max(_front - eye.z, eye.z - _back));
    final distance2 = bx * bx + bz * bz;
    _backdrop.visible = distance2 < reach * reach;
    var focus = eye;
    var showBatches = true;
    if (distance2 > _span * _span) {
      if (prepare != null) {
        final px = math.max(
          0.0,
          math.max(_left - prepare.x, prepare.x - _right),
        );
        final pz = math.max(
          0.0,
          math.max(_front - prepare.z, prepare.z - _back),
        );
        if (px * px + pz * pz <= _span * _span) {
          focus = prepare;
          showBatches = false;
        }
      }
      if (showBatches && _batches.isEmpty) return;
    }
    final x = focus.x - x0, z = focus.z - z0;
    final dx = x - _x, dz = z - _z;
    if (dx * dx + dz * dz < 9) {
      for (final batch in _batches.values) {
        batch.node.visible = showBatches && batch.assigned.isNotEmpty;
      }
      return;
    }
    _x = x;
    _z = z;
    // World coordinates survive floating-origin changes. Use planar distance
    // here and in grove.fmat so an uphill tree doesn't vanish early.
    final cx = (x / _cell).floor(), cz = (z / _cell).floor();
    final cells = _deep ? 4 : 3;
    for (var i = cx - cells; i <= cx + cells; i++) {
      for (var j = cz - cells; j <= cz + cells; j++) {
        final trees = _cells[(i, j)];
        if (trees == null) continue;
        for (final t in trees) {
          final a = t.x - x, b = t.z - z, d = a * a + b * b;
          // Extend each shader band by four metres, just beyond one
          // update step. A grove has many overlapping crowns overhead.
          if (_deep && t.redwood) {
            if (d > _shadeReach * _shadeReach) continue;
            final which = _forest + 3 * t.variant;
            _place(t, which);
            if (d < 50 * 50) _place(t, which + 1);
            if (d > 36 * 36 && d < 138 * 138) _place(t, which + 2);
            continue;
          }
          final redwood = t.index ~/ 4 == TreeModel.redwood.index;
          if (d > (redwood ? 84 * 84 : 114 * 114)) continue;
          if (d < (redwood ? 30 * 30 : 44 * 44)) _place(t, t.index);
          if (d > (redwood ? 12 * 12 : 24 * 24)) _place(t, t.index + 1);
        }
      }
    }
    for (final batch in _batches.values) {
      batch.finish(visible: showBatches);
    }
  }

  /// Batches of the redwoods at High: for each kind their shade, near, middle.
  static final _forest = TreeModel.values.length * 4;

  void _place(_Tree tree, int index) {
    final deep = index >= _forest;
    final batch = _batches.putIfAbsent(index, () {
      if (deep) {
        final (mesh, child) = library.forest.batch(index - _forest);
        node.add(child);
        return _Batch(mesh, child);
      }
      final mesh = InstancedMesh(
        geometry: library.models[index],
        material: library.material,
        cullInstances: true,
      );
      final child = Node(name: index.isEven ? 'Near trees' : 'Middle trees')
        ..shadowCastingMode = index.isEven
            ? ShadowCastingMode.on
            : ShadowCastingMode.off
        ..addComponent(InstancedMeshComponent(mesh));
      node.add(child);
      return _Batch(mesh, child);
    });
    final at = batch.used++;
    if (at < batch.assigned.length && batch.assigned[at] == tree) {
      return;
    }
    final model = deep ? null : TreeModel.values[index ~/ 4];
    tree.source.instanceTransformAt(tree.picture, _transform);
    tree.source.instanceColorAt(tree.picture, _color);
    final scale = model == null ? 1.0 : 1.0 / model.width;
    _transform.scaleByDouble(scale, 1, scale, 1);
    if (at == batch.assigned.length) {
      batch.assigned.add(tree);
      batch.mesh.addInstance(_transform, color: _color);
    } else {
      batch.assigned[at] = tree;
      batch.mesh.setInstanceTransform(at, _transform);
      batch.mesh.setInstanceColor(at, _color);
    }
  }
}
