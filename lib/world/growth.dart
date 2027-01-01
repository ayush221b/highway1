import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';
import '../core/solids.dart';
import 'clearance.dart';
import 'ground_tile.dart';
import 'patches.dart';
import 'regions.dart';
import 'town_cover.dart';
import 'trees.dart';
import 'tree_models.dart';
import 'work_queue.dart';

/// World-space proportions of the plants baked into rows 0..4 of plants.png.
const _aspect = [
  1.302,
  1.397,
  0.868,
  2.058,
  0.351,
  0.407,
  0.378,
  0.432,
  0.951,
  1.242,
  1.261,
  0.99,
  1.18, // wind-pruned Monterey cypress
  2.14, // low scrub mat
  0.575,
  0.56,
  1.96, 2.25, 1.74, 2.40, // bunchgrass, meadow, seed heads, ice plant
];

/// Distant billboard cells for low/tall scrub & fallback classes.
const _scrubLooks = [0, 1, 2, 3, 13, 13];

/// Unit cut-outs, used for camera-facing distant trees
/// and grass/ice-plant tufts.
MeshGeometry plantCards(int cards, {bool trees = false}) {
  final pos = <double>[], nor = <double>[], uv = <double>[], uv1 = <double>[];
  final idx = <int>[];
  for (var c = 0; c < cards; c++) {
    final a = math.pi * c / cards, x = math.cos(a), z = math.sin(a);
    final k = pos.length ~/ 3;
    for (final (sx, sy) in const [
      (-1.0, 0.0), (1.0, 0.0), (1.0, 1.0), (-1.0, 1.0), //
    ]) {
      pos.addAll([sx * x * .5, sy, sx * z * .5]);
      final n = vm.Vector3(sx * x * .8, .3 + sy * .8, sx * z * .8)..normalize();
      nor.addAll([n.x, n.y, n.z]);
      uv.addAll([(sx + 1) / 2, 1 - sy]);
      uv1.addAll(trees ? [4, 0] : [sx, sy]);
    }
    idx.addAll([k, k + 1, k + 2, k, k + 2, k + 3]);
  }
  return MeshGeometry.fromArrays(
    positions: Float32List.fromList(pos),
    normals: Float32List.fromList(nor),
    texCoords: Float32List.fromList(uv),
    texCoords1: Float32List.fromList(uv1),
    indices: idx,
  );
}

enum _CropKind { pumpkin, artichoke, brussels, flowers, strawberry }

class _Bed {
  _Bed(this.node, this.x, this.z);
  final Node node;
  final double x, z;
  bool dropped = false;
}

class _BirdOrbit {
  _BirdOrbit({
    required this.angle,
    required this.radius,
    required this.speed,
    required this.alt,
    required this.scale,
    required this.r,
    required this.g,
    required this.b,
  });
  final double angle, radius, speed, alt, scale, r, g, b;
}

// Each 512 m bed owns its 16 m cells. Publish and drop the whole index
// with the rendered bed, including when a queued tile is cancelled.
typedef _TrunkCells = Map<(int, int), List<Post>>;

/// Regional trees and distance-dependent vegetation,
/// agricultural crop rows, fences, farm props, ferns, sunbeams, wildlife,
/// and near-camera grass/scrub.
class Growth {
  Growth(
    this.root,
    this.material,
    this.work,
    this.tileAt,
    this.clearOf, {
    required this.library,
    this.solidMaterial,
    this.sunbeamMaterial,
  });

  final Node root;
  final Material material;
  final FmatMaterial? solidMaterial;
  final FmatMaterial? sunbeamMaterial;
  final WorkQueue work;
  final GroundTile? Function(double x, double z) tileAt;

  /// Metres from a point to the nearest pavement edge, or a large number.
  final double Function(double x, double z) clearOf;
  Clearance? clearance;
  BlockMap? obstacles;

  bool _plantFits(double x, double y, double z, double radius, double height) =>
      clearance?.plant(V3(x, y, z), radius, height) ?? true;

  bool _farmProp(GroundTile tile, String name, Block b, {bool solid = true}) {
    if (clearance != null &&
        clearance!.place(name, Footprint.polygon(b), solid: solid) == null) {
      return false;
    }
    if (solid) obstacles?.add(tile, b);
    return true;
  }

  /// Shop paving can cross a tile boundary after the neighbouring bed
  /// has already grown. Only replace affected grass and scrub, never trees.
  double Function(double x, double z)? shopClearance;
  void refreshCell(int i, int j) {
    for (var layer = 0; layer < 3; layer++) {
      final cell = layer == 2 ? tileKey(i >> 1, j >> 1) : tileKey(i, j);
      final bed = _near.remove(cell * 3 + layer);
      if (bed == null) continue;
      bed.dropped = true;
      if (bed.node.parent != null) root.remove(bed.node);
      _last = null;
    }
  }

  /// Everything grown so far, for measuring without it.
  Iterable<Node> get beds => [
    ..._trees.values.expand((e) => e),
    ..._near.values,
  ].map((bed) => bed.node);

  double reach = 240;

  /// Whether groves are drawn with the redwoods of High. Between those grow
  /// sword ferns, not the tufts of grass of the other levels.
  bool get fine => _fine;
  bool _fine = false;
  set fine(bool value) {
    if (value == _fine) return;
    _fine = value;
    _clearNear();
    if (value) {
      for (final t in _stands.keys) {
        if (!_brakes.containsKey(t)) _brake(t);
      }
    }
  }

  void _brake(GroundTile t, {bool urgent = false}) => work.add(
    _growBrakes(t),
    urgent: urgent,
    keep: () => _stands.containsKey(t),
  );

  final _brakes = <GroundTile, List<_Bed>>{};
  static const _brakeSize = 64.0, _brakeReach = 56.0;
  final _beams = <GroundTile, Node>{};
  double _thickness = 1;
  double get thickness => _thickness;
  set thickness(double value) {
    if (value == _thickness) return;
    _thickness = value;
    _clearNear();
  }

  void _clearNear() {
    for (final bed in _near.values) {
      bed.dropped = true;
      if (bed.node.parent != null) root.remove(bed.node);
    }
    _near.clear();
    _last = null;
  }

  final TreeLibrary library;
  final _stands = <GroundTile, TreeStand>{};
  final _pictures = plantCards(1, trees: true);

  TreeStand? standFor(GroundTile tile) => _stands[tile];

  late final LandPropMeshes _props = LandPropMeshes();
  final _three = plantCards(3), _two = plantCards(2), _blade = plantCards(1);
  final _near = <int, _Bed>{};
  (int, int, double, int?, int?)? _last;
  final _trees = <GroundTile, List<_Bed>>{};
  final _ferns = <GroundTile, List<_Bed>>{};
  static const _fernSize = 128.0, _fernReach = 95.0;
  final _townCovers = <GroundTile, TownCover>{};
  static const _bedSize = 512.0;
  static const _cellSize = 16.0;
  final _trunkBeds = <(int, int), _TrunkCells>{};
  V3 _origin = V3.zero;

  // Sparingly animated soaring birds orbiting overhead around the camera.
  Node? _birdNode;
  InstancedMesh? _birdMesh;
  List<_BirdOrbit>? _birds;
  V3 _birdAnchor = V3.zero;

  /// World-space trunks whose centres are within [reach] metres of (x, z).
  /// Coordinates don't change when the rendering origin moves.
  Iterable<Post> trunks(double x, double z, double reach) sync* {
    final minX = ((x - reach) / _cellSize).floor();
    final maxX = ((x + reach) / _cellSize).floor();
    final minZ = ((z - reach) / _cellSize).floor();
    final maxZ = ((z + reach) / _cellSize).floor();
    final limit = reach * reach;
    for (var j = minZ; j <= maxZ; j++) {
      final row = (j * _cellSize / _bedSize).floor();
      for (var i = minX; i <= maxX; i++) {
        final col = (i * _cellSize / _bedSize).floor();
        final cell = _trunkBeds[(col, row)]?[(i, j)];
        if (cell == null) continue;
        for (final trunk in cell) {
          final dx = trunk.x - x, dz = trunk.z - z;
          if (dx * dx + dz * dz <= limit) yield trunk;
        }
      }
    }
  }

  (int, int) _bedKey(_Bed b) =>
      ((b.x / _bedSize).floor(), (b.z / _bedSize).floor());

  void recentre(V3 origin) {
    _origin = origin;
    for (final b in _near.values.followedBy(_trees.values.expand((e) => e))) {
      b.node.position = vm.Vector3(b.x - origin.x, 0, b.z - origin.z);
    }
    if (_birdNode != null) {
      _birdNode!.position = vm.Vector3(
        _birdAnchor.x - origin.x,
        0,
        _birdAnchor.z - origin.z,
      );
    }
  }

  _Bed _bed(double x, double z) => _Bed(
    Node()..position = vm.Vector3(x - _origin.x, 0, z - _origin.z),
    x,
    z,
  );

  void addTile(GroundTile t, {bool urgent = false}) {
    _last = null;
    final data = t.plants;
    final hasSt = t.streetData != null && t.streetData!.isNotEmpty;
    if ((data == null || data.isEmpty) && !hasSt && t.cover == null) return;
    // 4 distant 512 m beds + 1 tile-wide hero/farm/wildlife bed at index 4.
    final beds = [
      for (var i = 0; i < 4; i++)
        _bed(t.x0 + (i % 2) * _bedSize, t.z0 + (i ~/ 2) * _bedSize),
      _bed(t.x0, t.z0),
    ];
    _trees[t] = beds;
    _stands[t] = TreeStand(
      library,
      beds.last.node,
      t.x0,
      t.z0,
      _pictures,
      clearance: clearance,
    );
    work.add(
      _plant(t, data, beds),
      urgent: urgent,
      keep: () => !beds.first.dropped,
    );
    if (fine) _brake(t, urgent: urgent);
  }

  /// Sword ferns for High. They stand in brakes, close together, with bare
  /// duff between. A job of its own: no other level grows or keeps them, and
  /// they only ask for room, so every plant of the others stays where it is.
  Iterable<void> _growBrakes(GroundTile t) sync* {
    final stand = _stands[t], bed = _trees[t]?.last;
    if (stand == null || bed == null || _brakes.containsKey(t)) return;
    final beds = _brakes[t] = [];
    if (![
      for (final x in [t.x0, t.x0 + t.size / 2, t.x0 + t.size])
        for (final z in [t.z0, t.z0 + t.size / 2, t.z0 + t.size])
          RegionSample.at(x, z, 0),
    ].any((r) => r.redwoodCanyon > .28)) {
      return;
    }
    final town = _townCovers[t];
    final buildings = PlantingClearance.fromBytes(t.buildings, t.x0, t.z0);
    final brakes = <(int, int), InstancedMesh>{};
    for (var lz = 4.5; lz < t.size; lz += 9) {
      for (var lx = 4.5; lx < t.size; lx += 9) {
        final x = t.x0 + lx, z = t.z0 + lz;
        final cls = t.classAt(x, z), clear = clearOf(x, z);
        if (cls == 0 || cls == 7 || clear < 1.5 || clear > 24) continue;
        if (RegionSample.at(x, z, t.height(x, z)).redwoodCanyon < .30 ||
            buildings.hits(x, z, pad: 5) ||
            (town?.onStreet(lx, lz, margin: 5) ?? false)) {
          continue;
        }
        final own = math.Random(
          ((x * 8).floor() * 73856093) ^ ((z * 8).floor() * 19349663),
        );
        final thick =
            math.sin(x * .11 + 2 * math.sin(z * .07)) *
                math.sin(z * .13 + 1.4) +
            .30;
        final count = (thick * 27).clamp(2, 32).round();
        for (var f = 0; f < count; f++) {
          final fx = x + (own.nextDouble() - .5) * 9.4;
          final fz = z + (own.nextDouble() - .5) * 9.4;
          final sc = .70 + .70 * own.nextDouble() * own.nextDouble();
          if (fx < t.x0 ||
              fx >= t.x0 + t.size ||
              fz < t.z0 ||
              fz >= t.z0 + t.size ||
              clearOf(fx, fz) < .55 + sc * .7 ||
              t.normal(fx, fz).y < .60 ||
              stand.hasTreeNear(fx, fz, 1.1)) {
            continue;
          }
          final fy = t.height(fx, fz);
          // Only asked, not taken: the plants of other levels stand here
          // too, and must find the same room.
          if (!(clearance?.canStand(Footprint(V3(fx, fy, fz), sc * .6, sc)) ??
              true)) {
            continue;
          }
          final yaw = own.nextDouble() * math.pi * 2;
          final cf = math.cos(yaw) * sc, sf = math.sin(yaw) * sc;
          _m.setValues(
            cf,
            0,
            -sf,
            0,
            0,
            sc * (.8 + .4 * own.nextDouble()),
            0,
            0,
            sf,
            0,
            cf,
            0,
            fx - bed.x,
            fy - .04,
            fz - bed.z,
            1,
          );
          final v = .95 + own.nextDouble() * .45;
          _c.setValues(v * (.9 + .25 * own.nextDouble()), v, v * .85, 1);
          brakes
              .putIfAbsent(
                ((fx / _brakeSize).floor(), (fz / _brakeSize).floor()),
                () => InstancedMesh(
                  geometry: library.forest.fern,
                  material: library.forest.material,
                ),
              )
              .addInstance(_m, color: _c);
        }
      }
      yield null;
      if (bed.dropped) return;
    }
    for (final MapEntry(:key, :value) in brakes.entries) {
      final node = Node(name: 'Sword ferns')
        ..visible = false
        ..shadowCastingMode = ShadowCastingMode.off
        ..addComponent(InstancedMeshComponent(value));
      bed.node.add(node);
      beds.add(_Bed(node, key.$1 * _brakeSize, key.$2 * _brakeSize));
    }
  }

  void removeTile(GroundTile t) {
    obstacles?.drop(t);
    _stands.remove(t);
    _ferns.remove(t);
    _beams.remove(t);
    _brakes.remove(t);
    _townCovers.remove(t);
    for (final b in _trees.remove(t) ?? const <_Bed>[]) {
      _trunkBeds.remove(_bedKey(b));
      b.dropped = true;
      if (b.node.parent != null) root.remove(b.node);
    }
  }

  /// Updates soaring birds and sunbeam brightness each frame.
  void tick(V3 eye, double time, {double sunHeight = 0.5, V3? prepare}) {
    // Inside the river gorge the green haze closes in well before the
    // open hillside sightline. Fade the silhouettes into it continuously.
    final shade = RegionSample.at(eye.x, eye.z, eye.y).redwoodCanyon;
    final treeReach = 4096.0 / (1 + 15 * shade * shade);
    library.material.parameters
      ..setFloat('time', time)
      ..setFloat('reach', treeReach)
      ..setFloat('fine', fine ? 1 : 0);
    library.forest.material.parameters
      ..setFloat('time', time)
      ..setFloat('reach', treeReach)
      ..setFloat('day', ((sunHeight + .12) * 5).clamp(0.0, 1.0));
    for (final stand in _stands.values) {
      if (stand.node.parent != null) {
        stand
          ..deep = fine
          ..follow(eye, reach: treeReach, prepare: prepare);
      }
    }
    // The four small-plant beds contain only scrub now. All their cards
    // have shrunk to zero by 450 m, including the ones at the near edge.
    for (final group in _trees.values) {
      for (var i = 0; i < 4; i++) {
        final bed = group[i];
        final x = (eye.x - bed.x).clamp(0.0, _bedSize) + bed.x - eye.x;
        final z = (eye.z - bed.z).clamp(0.0, _bedSize) + bed.z - eye.z;
        bed.node.visible = x * x + z * z < 450 * 450;
      }
    }
    // A single river tile can contain thousands of sword ferns. Their
    // shader shrinks every frond to its root at 95 m. Reject whole beds
    // beyond that distance before submitting the mesh, even on a slope.
    for (final beds in _ferns.values) {
      for (final bed in beds) {
        final dx = eye.x - bed.x, dz = eye.z - bed.z;
        final x = dx - dx.clamp(0.0, _fernSize);
        final z = dz - dz.clamp(0.0, _fernSize);
        bed.node.visible = !fine && x * x + z * z < _fernReach * _fernReach;
      }
    }
    for (final beds in _brakes.values) {
      for (final bed in beds) {
        final dx = eye.x - bed.x, dz = eye.z - bed.z;
        final x = dx - dx.clamp(0.0, _brakeSize);
        final z = dz - dz.clamp(0.0, _brakeSize);
        bed.node.visible = fine && x * x + z * z < _brakeReach * _brakeReach;
      }
    }
    // At High the mist itself is lit, see ForestAir. Painted shafts would
    // lie across it at the wrong slant.
    for (final beam in _beams.values) {
      beam.visible = !fine;
    }
    final sb = sunbeamMaterial;
    if (sb != null) {
      sb.parameters
        ..setFloat('time', time)
        ..setFloat('strength', ((sunHeight - .02) * 12).clamp(0.0, 1.0));
    }
    _updateBirds(eye, time);
  }

  void _updateBirds(V3 eye, double time) {
    final solid = solidMaterial;
    if (solid == null || reach <= 0) return;
    final r = RegionSample.at(eye.x, eye.z, eye.y);
    // Hide overhead birds inside dense redwood canopy or at night.
    final active = r.redwoodCanyon < 0.7;
    if (_birdNode == null) {
      final rng = math.Random(9012);
      final list = <_BirdOrbit>[];
      for (var i = 0; i < 10; i++) {
        list.add(
          _BirdOrbit(
            angle: rng.nextDouble() * math.pi * 2,
            radius: 38.0 + rng.nextDouble() * 88.0,
            speed: (0.09 + rng.nextDouble() * 0.07) * (i.isEven ? 1 : -1),
            alt: 24.0 + rng.nextDouble() * 34.0,
            scale: 0.85 + rng.nextDouble() * 0.55,
            r: 0.82,
            g: 0.82,
            b: 0.80,
          ),
        );
      }
      _birds = list;
      final mesh = _birdMesh = InstancedMesh(
        geometry: _props.bird,
        material: solid,
      );
      for (var i = 0; i < list.length; i++) {
        mesh.addInstance(vm.Matrix4.identity());
      }
      _birdAnchor = V3(eye.x, 0, eye.z);
      final node = _birdNode = Node()
        ..shadowCastingMode = ShadowCastingMode.off
        ..frustumCulled = false
        ..position = vm.Vector3(eye.x - _origin.x, 0, eye.z - _origin.z)
        ..addComponent(InstancedMeshComponent(mesh));
      root.add(node);
    }
    _birdNode!.visible = active;
    if (!active) return;
    if ((eye.x - _birdAnchor.x).abs() > 140 ||
        (eye.z - _birdAnchor.z).abs() > 140) {
      _birdAnchor = V3(eye.x, 0, eye.z);
      _birdNode!.position = vm.Vector3(
        _birdAnchor.x - _origin.x,
        0,
        _birdAnchor.z - _origin.z,
      );
    }
    // Hawks (warm dark brown) over Big Sur & San Simeon hills; white coastal gulls elsewhere.
    final hawk = (r.bigSur * 0.6 + r.sanSimeon * 0.8).clamp(0.0, 1.0);
    final br = 0.86 * (1 - hawk) + 0.24 * hawk;
    final bg = 0.86 * (1 - hawk) + 0.17 * hawk;
    final bb = 0.84 * (1 - hawk) + 0.11 * hawk;
    final birds = _birds!;
    final mesh = _birdMesh!;
    final baseY = math.max(eye.y, 10.0);
    mesh.updateInstanceTransforms((transforms) {
      for (var i = 0; i < birds.length; i++) {
        final b = birds[i];
        final th = b.angle + time * b.speed;
        final x = math.cos(th) * b.radius;
        final z = math.sin(th) * b.radius;
        final y = baseY + b.alt + math.sin(time * 0.55 + i) * 3.5;
        final heading = th + (b.speed > 0 ? math.pi * 0.5 : -math.pi * 0.5);
        final c = math.cos(heading) * b.scale;
        final s = math.sin(heading) * b.scale;
        transforms[i].setValues(
          c,
          0,
          -s,
          0,
          0,
          b.scale,
          0,
          0,
          s,
          0,
          c,
          0,
          x,
          y,
          z,
          1,
        );
      }
    }, recomputeWinding: false);
    for (var i = 0; i < birds.length; i++) {
      // Vary gulls vs hawks subtly per bird.
      final dark = i % 3 == 0 ? 0.85 : 1.0;
      _c.setValues(br * dark, bg * dark, bb * dark, 1.0);
      mesh.setInstanceColor(i, _c);
    }
  }

  Iterable<void> _plant(GroundTile t, Uint8List? data, List<_Bed> beds) sync* {
    final cells = List<_TrunkCells>.generate(4, (_) => {});
    final distantSets = [
      for (var i = 0; i < 4; i++)
        InstancedMesh(geometry: _three, material: material),
    ];
    final heroBed = beds[4];
    final solid = solidMaterial;

    final stand = _stands[t]!;

    void recordTrunk(Post? post) {
      if (post == null) return;
      final x = post.x, z = post.z;
      final lx = (x - t.x0).clamp(0.0, t.size - 0.01);
      final lz = (z - t.z0).clamp(0.0, t.size - 0.01);
      final b = (lz ~/ _bedSize) * 2 + (lx ~/ _bedSize);
      final key = ((x / _cellSize).floor(), (z / _cellSize).floor());
      (cells[b][key] ??= []).add(post);
    }

    void addHeroTree(
      TreeSpecies sp,
      double x,
      double y,
      double z,
      double tall,
      double angle,
      double breadth,
      double shade,
      double hue,
      double warm,
    ) {
      final site = RegionSample.at(x, z, y);
      if (sp != TreeSpecies.coastalScrub && site.redwoodCanyon > .30) {
        sp = TreeSpecies.coastRedwood;
        tall = tall.clamp(35.0, 60.0);
      } else if (sp == TreeSpecies.montereyCypress &&
          site.halfMoonBay > .3 &&
          clearOf(x, z) < tall) {
        // The cypress crown extends mainly along its local +Z. Face the
        // long side into the field, leaving the surveyed foot where it is.
        final east = clearOf(x + 2, z) - clearOf(x - 2, z);
        final south = clearOf(x, z + 2) - clearOf(x, z - 2);
        if (east * east + south * south > 1) {
          angle = math.atan2(east, south) - .30 + .25 * math.sin(angle);
        }
      }
      final model = TreeModel.of(sp);
      recordTrunk(
        stand.plant(
          model,
          x,
          y,
          z,
          tall,
          angle,
          tall * breadth * model.width,
          shade,
          hue,
          warm,
          river: site.redwoodCanyon > .30,
        ),
      );
    }

    // Parse `.st` town/farm/fence/tree data up front so `.p` scrub & trees
    // respect real city tree positions, parks, playgrounds, and side streets.
    final town = TownCover.parse(t.streetData);
    if (town != null) _townCovers[t] = town;
    final hasDenseStTrees = (town?.trees.length ?? 0) > 150;
    final buildings = PlantingClearance.fromBytes(t.buildings, t.x0, t.z0);

    // In Golden Gate Park reserve the tree wells and inventory positions
    // first. There are dense blocks and sparse woodland in the same tile.
    Iterable<void> inventory() sync* {
      if (town != null && solid != null) {
        for (var i = 0; i < town.trees.length; i++) {
          final tr = town.trees[i];
          final x = t.x0 + tr.x, z = t.z0 + tr.z;
          final clear = clearOf(x, z);
          if (town.onStreet(tr.x, tr.z, margin: 0.4)) continue;
          if (buildings.hits(x, z, pad: 0.6)) continue;
          final y = t.height(x, z);
          final region = RegionSample.at(x, z, y);
          // On town streets, clearOf already subtracts 3 m for the sidewalk, so
          // -1.6 m is still 1.4 m behind the asphalt curb (real sidewalk tree
          // well). On open rural highways (e.g. Devil's Slide), stay off the
          // asphalt.
          final minClear =
              region.sf > 0.35 ||
                  region.halfMoonBay > 0.35 ||
                  region.montereyCarmel > 0.35
              ? -1.6
              : 0.5;
          if (clear < minClear) continue;
          recordTrunk(stand.inventory(town, i, t.ix, x, y, z));
          if (i % 180 == 179) {
            yield null;
            if (beds[0].dropped) return;
          }
        }
      }
    }

    final hasPark = town != null && town.goldenGatePark.isNotEmpty;
    if (hasPark) {
      yield* inventory();
      if (beds[0].dropped) return;
    }

    // Process mapped `.p` plants (survey trees & scrub).
    if (data != null && data.isNotEmpty) {
      final d = ByteData.sublistView(data), n = data.length ~/ 12;
      for (var i = 0; i < n; i++) {
        final o = i * 12;
        final lx = d.getUint16(o, Endian.little) / 64;
        final lz = d.getUint16(o + 2, Endian.little) / 64;
        var tall = d.getUint16(o + 4, Endian.little) / 100;
        final kind = math.min(6, d.getUint8(o + 6)), turn = d.getUint8(o + 7);
        final x = t.x0 + lx, z = t.z0 + lz;
        final b = (lz ~/ _bedSize) * 2 + (lx ~/ _bedSize);
        final breadth = .84 + (turn * 11 % 31) * .014;
        final clear = clearOf(x, z);
        if (kind == 2 && clear < tall * _aspect[16] * breadth * .5 + .24) {
          continue;
        }
        if (kind >= 3 && clear < 0.6) continue;
        final y = t.height(x, z);
        final angle = turn / 255 * math.pi * 2;
        final region = RegionSample.at(x, z, y);
        // Seen from above, a crown over a cliff edge looks like a tree on the
        // wall below it. Trees hold on to about 45 degrees, redwoods to more.
        if (kind >= 3 &&
            t.normal(x, z).y < (region.redwoodCanyon > .3 ? .62 : .7)) {
          continue;
        }

        // In San Francisco / Half Moon Bay, suppress desert scrub in mapped `.p`
        // and let real `.st` trees take priority near urban avenues.
        if (kind <= 1 && (region.sf > 0.35 || region.halfMoonBay > 0.35)) {
          continue;
        }
        // Survey samples in a redwood grove represent patches of canopy.
        // Space these inferred stems around each other and reserve the
        // centre of a dense inventory for the precise .st positions below.
        if (kind >= 3 &&
            region.redwoodCanyon > .3 &&
            (clear < 2 ||
                stand.hasTreeNear(x, z, 5.8) ||
                buildings.hits(x, z, pad: 1.3))) {
          continue;
        }
        // Keep the open lawn beside the road. Farther back, use the
        // measured survey points where the street inventory has gaps.
        final inPark =
            kind >= 3 &&
            hasPark &&
            clear < 125 &&
            town.inGoldenGatePark(lx, lz);
        if (inPark) {
          if (clear < 11 ||
              stand.hasTreeNear(x, z, 6.5) ||
              town.isParkClearing(lx, lz) ||
              buildings.hits(x, z)) {
            continue;
          }
        } else if (kind >= 3 && hasDenseStTrees && clear < 55.0) {
          continue;
        }
        if (town != null && town.onStreet(lx, lz, margin: 1.0)) {
          continue;
        }

        if (kind <= 1) {
          final look = _scrubLooks[turn % _scrubLooks.length];
          final group = ((_coverBank(x, z) - .24) * 2.0).clamp(0.0, 1.0);
          final dry = _dryness(d, o + 8);
          final light = .63 + d.getUint8(o + 9) / 320;
          final rCol = (.084 + .082 * dry + region.sanSimeon * 0.04) * light;
          final gCol = (.119 + .031 * dry + region.sanMateo * 0.025) * light;
          final bCol = (.073 + .011 * dry) * light;
          final hScrub = tall * (.28 + .78 * group);
          if (clear < 58.0 &&
              hScrub > 1.0 &&
              solid != null &&
              (turn % 3 == 0)) {
            addHeroTree(
              TreeSpecies.coastalScrub,
              x,
              y,
              z,
              hScrub,
              angle,
              breadth,
              light * 1.1,
              (turn % 17) / 17.0,
              dry - 0.5,
            );
          } else {
            if (!_plantFits(
              x,
              y,
              z,
              hScrub * _aspect[look] * breadth * .5,
              hScrub,
            )) {
              continue;
            }
            _add(
              distantSets[b],
              look,
              x - beds[b].x,
              y,
              z - beds[b].z,
              hScrub,
              angle,
              rCol,
              gCol,
              bCol,
              breadth: breadth,
              fadeAt: 450,
            );
          }
          if (group > .79) {
            final px = x + math.cos(angle) * tall;
            final pz = z - math.sin(angle) * tall;
            if (px >= t.x0 &&
                px < t.x0 + t.size &&
                pz >= t.z0 &&
                pz < t.z0 + t.size &&
                t.classAt(px, pz) == 4 &&
                clearOf(px, pz) > tall * .75 + .25 &&
                _plantFits(px, t.height(px, pz), pz, tall * .65, tall * .6)) {
              _add(
                distantSets[b],
                13,
                px - beds[b].x,
                t.height(px, pz),
                pz - beds[b].z,
                tall * .60,
                angle + .8,
                rCol,
                gCol,
                bCol,
                fadeAt: 450,
              );
            }
          }
        } else {
          final sp = inPark
              ? TreeSpecies.parkTree(kind, turn)
              : TreeSpecies.fromSurvey(region, kind, turn, x, y, z);
          tall = sp.surveyHeight(tall, turn, region);
          final hue = (turn * 37 % 251) / 251;
          final value = d.getUint8(o + 9) / 255;
          final warm = ((d.getUint8(o + 8) - d.getUint8(o + 10)) / 180).clamp(
            -.18,
            .22,
          );
          final shade =
              (sp == TreeSpecies.coastRedwood ? .88 : 1.0) *
              (.84 + value * .62);

          addHeroTree(sp, x, y, z, tall, angle, breadth, shade, hue, warm);
        }
        if (i % 220 == 219) {
          yield null;
          if (beds[0].dropped) return;
        }
      }
    }

    if (!hasPark) {
      yield* inventory();
      if (beds[0].dropped) return;
    }

    // Regional roadside hero accents, farm fields, parks, gardens, fences,
    //    wildlife & sunbeams (full polish in Corridor A, Corridor B, and Hearst).
    if (solid != null && t.cover != null) {
      yield* _buildRegionalFeatures(t, heroBed, town, buildings, addHeroTree);
      if (beds[0].dropped) return;
    }

    // Publish distant beds + trunk collision index.
    for (var b = 0; b < 4; b++) {
      if (beds[b].dropped) return;
      if (distantSets[b].instanceCount > 0) {
        final m = distantSets[b];
        beds[b].node.add(
          Node()
            ..shadowCastingMode = ShadowCastingMode.off
            ..addComponent(InstancedMeshComponent(m)),
        );
      }
      root.add(beds[b].node);
      yield null;
    }

    // The shared tree mesh and all four collision cells go live together.
    if (heroBed.dropped) return;
    root.add(heroBed.node);
    for (var b = 0; b < 4; b++) {
      if (cells[b].isNotEmpty) _trunkBeds[_bedKey(beds[b])] = cells[b];
    }
  }

  /// Builds regional roadside features for one 1024 m tile:
  /// - Big Sur River redwoods, sword ferns and sunbeams
  /// - Golden Gate Park tree ferns & Monterey cypress/pine groves
  /// - San Mateo & Monterey Bay farm fields in 3D rows (from `.st` `areas` or real flat terraces),
  ///   wooden fences (from `.st` `fences` or parcel edges), windbreaks, tractors & crates
  /// - Santa Cruz coastal palms
  /// - San Simeon golden oak savanna, ranch fences, grazing cattle & Hearst Ranch zebras
  Iterable<void> _buildRegionalFeatures(
    GroundTile t,
    _Bed heroBed,
    TownCover? town,
    PlantingClearance buildings,
    void Function(
      TreeSpecies sp,
      double x,
      double y,
      double z,
      double tall,
      double angle,
      double breadth,
      double shade,
      double hue,
      double warm,
    )
    addHeroTree,
  ) sync* {
    final solid = solidMaterial!;
    final cx = t.x0 + t.size * 0.5, cz = t.z0 + t.size * 0.5;
    final cy = t.height(cx, cz);
    final region = RegionSample.at(cx, cz, cy);
    final rng = math.Random((t.ix * 73856093) ^ (t.iz * 19349663) & 0x3fffffff);

    final woodFences = InstancedMesh(
      geometry: _props.fenceWood,
      material: solid,
    );
    final wireFences = InstancedMesh(
      geometry: _props.fenceWire,
      material: solid,
    );
    final cropBeds = InstancedMesh(geometry: _props.cropBed, material: solid);
    final cropPlants = InstancedMesh(
      geometry: _props.cropTuft,
      material: material,
    );
    final pumpkins = InstancedMesh(geometry: _props.pumpkin, material: solid);
    final tractors = InstancedMesh(geometry: _props.tractor, material: solid);
    final crates = InstancedMesh(geometry: _props.crates, material: solid);
    final cows = InstancedMesh(geometry: _props.cow, material: solid);
    final zebras = InstancedMesh(geometry: _props.zebra, material: solid);
    final ferns = <(int, int), InstancedMesh>{};
    final lawnPatches = InstancedMesh(
      geometry: _props.lawnPatch,
      material: solid,
    );
    final stand = _stands[t]!;
    final sunbeams = sunbeamMaterial == null
        ? null
        : InstancedMesh(geometry: _props.sunbeam, material: sunbeamMaterial!);

    void addFenceRun(
      double x0,
      double z0,
      double x1,
      double z1,
      bool wire,
      double heightScale,
    ) {
      final dx = x1 - x0, dz = z1 - z0;
      final len = math.sqrt(dx * dx + dz * dz);
      if (len < 3.5) return;
      final steps = (len / 4.0).floor();
      final ux = dx / len, uz = dz / len;
      final yaw = math.atan2(-uz, ux);
      final cyaw = math.cos(yaw), syaw = math.sin(yaw);
      final mesh = wire ? wireFences : woodFences;
      for (var i = 0; i < steps; i++) {
        final px = x0 + ux * (i * 4.0);
        final pz = z0 + uz * (i * 4.0);
        final qx = px + ux * 4.0, qz = pz + uz * 4.0;
        if (px < t.x0 ||
            px >= t.x0 + t.size ||
            pz < t.z0 ||
            pz >= t.z0 + t.size) {
          continue;
        }
        if (clearOf(px, pz) < 4.5 || clearOf(qx, qz) < 4.5) continue;
        final y0 = t.height(px, pz);
        final y1 = t.height(
          qx.clamp(t.x0, t.x0 + t.size - 0.1),
          qz.clamp(t.z0, t.z0 + t.size - 0.1),
        );
        if (y0 < 2.2) continue;
        final dy = (y1 - y0) / 4.0;
        if (dy.abs() > 0.65) continue;
        if (!_farmProp(
          t,
          'fence',
          boxAt(
            V3((px + qx) * .5, y0, (pz + qz) * .5),
            V3(ux, 0, uz),
            2,
            .10,
            math.min(y0, y1) - .12,
            math.max(y0, y1) + heightScale * 1.3,
          ),
        )) {
          continue;
        }
        _m.setValues(
          cyaw,
          dy,
          -syaw,
          0,
          0,
          heightScale,
          0,
          0,
          syaw,
          0,
          cyaw,
          0,
          px - heroBed.x,
          y0 - 0.04,
          pz - heroBed.z,
          1,
        );
        final wTone = 0.25 + (i % 5) * 0.014;
        _c.setValues(wTone * 1.05, wTone * 0.90, wTone * 0.72, 1.0);
        mesh.addInstance(_m, color: _c);
      }
    }

    // A. Explicit `.st` fences & hedges (CONTRACT.md).
    if (town != null) {
      for (final f in town.fences) {
        final isHedge = f.kind == 'hedge';
        final wire = f.kind == 'wire';
        final hs = (f.height / 1.2).clamp(0.6, 1.8);
        for (var i = 0; i + 1 < f.points.length; i++) {
          final a = f.points[i], b = f.points[i + 1];
          final ax = t.x0 + a.$1, az = t.z0 + a.$2;
          final bx = t.x0 + b.$1, bz = t.z0 + b.$2;
          if (isHedge) {
            stand.hedge(t, ax, az, bx, bz, f.height, rng);
          } else {
            addFenceRun(ax, az, bx, bz, wire, hs);
          }
        }
      }
    }

    // B. Explicit `.st` areas: parks, playgrounds/pitches, farms, orchards (CONTRACT.md).
    var builtStFarms = false;
    if (town != null) {
      for (final area in town.areas) {
        if (area.kind == 'park' ||
            area.kind == 'pitch' ||
            area.kind == 'cemetery' ||
            area.kind == 'golf') {
          // Drape smooth warm tan/terracotta court surfaces ONLY over flat
          // small urban playground/basketball courts (ground.fmat already paints
          // parks & athletic fields seamlessly green without floating seams!).
          final isPitch = area.kind == 'pitch';
          final x0 = area.minX.clamp(0.0, t.size - 6.0);
          final x1 = area.maxX.clamp(0.0, t.size);
          final z0 = area.minZ.clamp(0.0, t.size - 6.0);
          final z1 = area.maxZ.clamp(0.0, t.size);
          final areaW = x1 - x0, areaH = z1 - z0;
          final smallCourt = isPitch && areaW < 28 && areaH < 28;
          for (var lz = z0 + 3.0; lz < z1; lz += 6.0) {
            for (var lx = x0 + 3.0; lx < x1; lx += 6.0) {
              if (!area.contains(lx, lz)) continue;
              final wx = t.x0 + lx, wz = t.z0 + lz;
              final clear = clearOf(wx, wz);
              if (clear < 1.2 || clear > 135.0) continue;
              if (town.onStreet(lx, lz, margin: 0.6)) continue;
              if (buildings.hits(wx, wz, pad: 0.5)) continue;
              final wy = t.height(wx, wz);
              final n = t.normal(wx, wz);
              if (smallCourt && n.y > 0.992) {
                final gx = -n.x / n.y, gz = -n.z / n.y;
                _m.setValues(
                  1,
                  gx,
                  0,
                  0,
                  0,
                  1,
                  0,
                  0,
                  0,
                  gz,
                  1,
                  0,
                  lx,
                  wy,
                  lz,
                  1,
                );
                final v = 0.94 + rng.nextDouble() * 0.12;
                _c.setValues(0.32 * v, 0.25 * v, 0.18 * v, 1.0);
                lawnPatches.addInstance(_m, color: _c);
              }

              // Scatter park trees in mapped parks that don't have dense `.st` trees.
              if (area.kind == 'park' &&
                  town.trees.length < 150 &&
                  clear > 4.0 &&
                  rng.nextDouble() < 0.055) {
                final sp = RegionSample.at(wx, wz, wy).redwoodCanyon > .3
                    ? TreeSpecies.coastRedwood
                    : rng.nextBool()
                    ? TreeSpecies.montereyCypress
                    : (rng.nextBool()
                          ? TreeSpecies.coastLiveOak
                          : TreeSpecies.sfLondonPlane);
                addHeroTree(
                  sp,
                  wx,
                  wy,
                  wz,
                  9.5 + rng.nextDouble() * 7.5,
                  rng.nextDouble() * math.pi * 2,
                  1.0,
                  1.0,
                  rng.nextDouble(),
                  0.0,
                );
              }
            }
          }
          continue;
        }
        if (area.kind != 'farm' && area.kind != 'orchard') continue;
        builtStFarms = true;
        final crop = _cropFromName(area.crop, region, area.name.hashCode);
        // Align rows to the longest polygon edge.
        var rowAngle = 0.2;
        var bestLen = 0.0;
        for (var i = 0; i < area.polygon.length; i++) {
          final a = area.polygon[i];
          final b = area.polygon[(i + 1) % area.polygon.length];
          final dx = b.$1 - a.$1, dz = b.$2 - a.$2;
          final l = math.sqrt(dx * dx + dz * dz);
          if (l > bestLen) {
            bestLen = l;
            rowAngle = math.atan2(b.$2 - a.$2, b.$1 - a.$1);
          }
        }
        final planted = _populateCropRows(
          t,
          heroBed,
          area.minX,
          area.maxX,
          area.minZ,
          area.maxZ,
          rowAngle,
          crop,
          cropBeds,
          cropPlants,
          pumpkins,
          rng,
          minClear: 2.2,
          allowUrbanClass: true,
          town: town,
          buildings: buildings,
          insideTest: area.contains,
        );
        // Frame mapped farm polygons near the road with wooden ranch fences
        // and tall eucalyptus / Monterey cypress windbreaks!
        if (planted > 4) {
          for (var i = 0; i < area.polygon.length; i++) {
            final a = area.polygon[i];
            final b = area.polygon[(i + 1) % area.polygon.length];
            final ax = t.x0 + a.$1, az = t.z0 + a.$2;
            final bx = t.x0 + b.$1, bz = t.z0 + b.$2;
            if (clearOf((ax + bx) * 0.5, (az + bz) * 0.5) > 140.0) continue;
            addFenceRun(ax, az, bx, bz, false, 1.0);
            if (i % 2 == 0) {
              final dx = bx - ax, dz = bz - az;
              final len = math.sqrt(dx * dx + dz * dz);
              final treesN = (len / 18.0).floor().clamp(0, 8);
              final wbSp = (area.name.hashCode + i).isEven
                  ? TreeSpecies.eucalyptus
                  : TreeSpecies.montereyCypress;
              for (var k = 1; k < treesN; k++) {
                final u = k / treesN;
                final wx = ax + dx * u, wz = az + dz * u;
                final c = clearOf(wx, wz);
                if (c < 5.5 || c > 135.0) continue;
                if (town.onStreet(wx - t.x0, wz - t.z0, margin: 1.5)) continue;
                if (buildings.hits(wx, wz, pad: 2.0)) continue;
                final wy = t.height(wx, wz);
                if (wy < 3.0) continue;
                addHeroTree(
                  wbSp,
                  wx,
                  wy,
                  wz,
                  15.0 + rng.nextDouble() * 10.0,
                  rng.nextDouble() * math.pi * 2,
                  0.96,
                  0.98,
                  rng.nextDouble(),
                  0.0,
                );
              }
            }
          }
        }
      }
      yield null;
      if (heroBed.dropped) return;
    }

    // C. Corridor A (San Mateo Coast: Half Moon Bay to Pigeon Point):
    //    supplement flat coastal terraces with crop rows right up to the road,
    //    wooden fences, windbreaks, tractors & crates (no hand work outside A/B).
    // Track parcels populated with crop rows so C2 hedges don't drop into beds.
    final farmParcels = <(int, int)>{};
    if (region.sanMateoFarms > 0.30) {
      const parcelSize = 128.0;
      const parcelsPerSide = 8;
      var tractorCount = 0;
      var crateCount = 0;
      for (var pj = 0; pj < parcelsPerSide; pj++) {
        for (var pi = 0; pi < parcelsPerSide; pi++) {
          final px0 = pi * parcelSize + 4.0;
          final pz0 = pj * parcelSize + 4.0;
          final px1 = (pi + 1) * parcelSize - 4.0;
          final pz1 = (pj + 1) * parcelSize - 4.0;
          final midX = t.x0 + (px0 + px1) * 0.5;
          final midZ = t.z0 + (pz0 + pz1) * 0.5;
          if (clearOf(midX, midZ) > 155.0) continue;
          final my = t.height(midX, midZ);
          if (my < 3.2 || my > 95.0) continue;
          final mReg = RegionSample.at(midX, midZ, my);
          if (mReg.sanMateoFarms < 0.25) continue;
          final n = t.normal(midX, midZ);
          if (n.y < 0.95) continue;
          // Skip parcels already covered by mapped `.st` farms or parks/pitches.
          if (builtStFarms &&
              town != null &&
              town.areas.any(
                (a) => a.contains((px0 + px1) * 0.5, (pz0 + pz1) * 0.5),
              )) {
            continue;
          }
          final cls = t.classAt(midX, midZ);
          if (cls == 0 || cls == 2 || cls == 7) continue;
          if (cls == 6 && mReg.halfMoonBay < 0.3) continue;

          final hash =
              ((t.ix * 8 + pi) * 73856093) ^ ((t.iz * 8 + pj) * 19349663);
          final crop = _cropForRegion(mReg, hash);
          final rowAngle = (hash & 1) == 0 ? 0.18 : 1.75;
          final planted = _populateCropRows(
            t,
            heroBed,
            px0,
            px1,
            pz0,
            pz1,
            rowAngle,
            crop,
            cropBeds,
            cropPlants,
            pumpkins,
            rng,
            minClear: 2.5,
            allowUrbanClass: mReg.halfMoonBay > 0.3,
            town: town,
            buildings: buildings,
            insideTest: town == null
                ? null
                : (lx, lz) => !town.areas.any(
                    (a) =>
                        (a.kind == 'park' ||
                            a.kind == 'pitch' ||
                            a.kind == 'lot' ||
                            a.kind == 'water') &&
                        a.contains(lx, lz),
                  ),
          );
          if (planted > 5) {
            farmParcels.add((pi, pj));
            addFenceRun(
              t.x0 + px0,
              t.z0 + pz0,
              t.x0 + px1,
              t.z0 + pz0,
              false,
              1.0,
            );
            addFenceRun(
              t.x0 + px0,
              t.z0 + pz0,
              t.x0 + px0,
              t.z0 + pz1,
              false,
              1.0,
            );
            final windbreakSp = (hash & 2) == 0
                ? TreeSpecies.montereyCypress
                : TreeSpecies.eucalyptus;
            for (var k = 0; k < 7; k++) {
              final wx = t.x0 + px0 + 8.0 + k * 17.0;
              final wz = t.z0 + pz1;
              if (clearOf(wx, wz) < 6.5 || clearOf(wx, wz) > 130.0) continue;
              if (town != null &&
                  town.onStreet(wx - t.x0, wz - t.z0, margin: 1.5)) {
                continue;
              }
              if (buildings.hits(wx, wz, pad: 2.0)) continue;
              final wy = t.height(wx, wz);
              if (wy < 3.5 || t.normal(wx, wz).y < 0.92) continue;
              final clsW = t.classAt(wx, wz);
              if (clsW == 0 || clsW == 7) continue;
              addHeroTree(
                windbreakSp,
                wx,
                wy,
                wz,
                15.0 + rng.nextDouble() * 9.0,
                rng.nextDouble() * math.pi * 2,
                0.96,
                0.98,
                rng.nextDouble(),
                0.0,
              );
            }
            final edgeX = t.x0 + px0 + 10.0, edgeZ = t.z0 + pz0 + 8.0;
            final edgeClear = clearOf(edgeX, edgeZ);
            if (edgeClear > 6.5 &&
                edgeClear < 75.0 &&
                !buildings.hits(edgeX, edgeZ, pad: 3.0) &&
                (town == null ||
                    !town.onStreet(edgeX - t.x0, edgeZ - t.z0, margin: 2.0)) &&
                t.normal(edgeX, edgeZ).y > 0.96) {
              final ey = t.height(edgeX, edgeZ);
              if (tractorCount < 2 && (hash & 7) == 0) {
                tractorCount++;
                final yaw = rng.nextDouble() * math.pi * 2;
                final cyw = math.cos(yaw), syw = math.sin(yaw);
                _m.setValues(
                  cyw,
                  0,
                  -syw,
                  0,
                  0,
                  1,
                  0,
                  0,
                  syw,
                  0,
                  cyw,
                  0,
                  edgeX - heroBed.x,
                  ey,
                  edgeZ - heroBed.z,
                  1,
                );
                if ((hash & 8) == 0) {
                  _c.setValues(0.46, 0.08, 0.06, 1.0);
                } else {
                  _c.setValues(0.08, 0.30, 0.10, 1.0);
                }
                if (_farmProp(
                  t,
                  'tractors',
                  boxAt(
                    V3(edgeX, ey, edgeZ),
                    V3(cyw, 0, -syw),
                    1.4,
                    2.3,
                    ey,
                    ey + 2.8,
                  ),
                )) {
                  tractors.addInstance(_m, color: _c);
                }
              } else if (crateCount < 4 && (hash & 3) == 1) {
                crateCount++;
                final yaw = rng.nextDouble() * math.pi * 2;
                final cyw = math.cos(yaw), syw = math.sin(yaw);
                _m.setValues(
                  cyw,
                  0,
                  -syw,
                  0,
                  0,
                  1,
                  0,
                  0,
                  syw,
                  0,
                  cyw,
                  0,
                  edgeX - heroBed.x,
                  ey,
                  edgeZ - heroBed.z,
                  1,
                );
                _c.setValues(0.42, 0.31, 0.19, 1.0);
                if (_farmProp(
                  t,
                  'crates',
                  boxAt(
                    V3(edgeX, ey, edgeZ),
                    V3(cyw, 0, -syw),
                    1.5,
                    1.5,
                    ey,
                    ey + 1.5,
                  ),
                )) {
                  crates.addInstance(_m, color: _c);
                }
              }
            }
          }
        }
        yield null;
        if (heroBed.dropped) return;
      }
    }

    // C2. Half Moon Bay town street trees, coastal cottage gardens, hedges &
    //     eucalyptus/cypress windbreaks between buildings (?go=47884, ?go=48600)!
    if (region.halfMoonBay > 0.30) {
      const gardenColors = [
        (0.32, 0.15, 0.42), // coastal lavender
        (0.56, 0.40, 0.05), // golden marigold
        (0.54, 0.16, 0.18), // coastal rose
        (0.11, 0.21, 0.08), // lush garden shrub
        (0.52, 0.48, 0.34), // white coastal daisy
      ];
      var rowHmb = 0;
      for (var lz = 10.0; lz < t.size - 10.0; lz += 11.5) {
        rowHmb++;
        for (var lx = 10.0; lx < t.size - 10.0; lx += 11.5) {
          final x = t.x0 + lx + (rng.nextDouble() - 0.5) * 4.5;
          final z = t.z0 + lz + (rng.nextDouble() - 0.5) * 4.5;
          final clear = clearOf(x, z);
          if (clear < 0.7 || clear > 68.0) continue;
          final locX = x - t.x0, locZ = z - t.z0;
          if (town != null && town.onStreet(locX, locZ, margin: 1.0)) continue;
          if (buildings.hits(x, z, pad: 1.6)) continue;
          final y = t.height(x, z);
          if (y < 2.8) continue;
          final locR = RegionSample.at(x, z, y);
          if (locR.halfMoonBay < 0.30) continue;
          final n = t.normal(x, z);
          if (n.y < 0.90) continue;
          final inMappedArea =
              town != null && town.areas.any((a) => a.contains(locX, locZ));
          if (inMappedArea) continue;
          final inFarmParcel = farmParcels.contains((
            (locX / 128.0).floor(),
            (locZ / 128.0).floor(),
          ));

          // 1. Coastal street trees right along Highway 1 & side-street verges!
          if (clear < 7.0 && rng.nextDouble() < 0.48) {
            final u = rng.nextDouble();
            final sp = u < 0.35
                ? TreeSpecies.montereyCypress
                : (u < 0.65
                      ? TreeSpecies.eucalyptus
                      : (u < 0.85
                            ? TreeSpecies.sfLondonPlane
                            : TreeSpecies.coastLiveOak));
            addHeroTree(
              sp,
              x,
              y,
              z,
              sp == TreeSpecies.eucalyptus
                  ? 14.5 + rng.nextDouble() * 8.0
                  : 8.0 + rng.nextDouble() * 5.5,
              rng.nextDouble() * math.pi * 2,
              0.92,
              1.02,
              rng.nextDouble(),
              0.0,
            );
          } else if (clear >= 7.0 &&
              clear < 58.0 &&
              !inFarmParcel &&
              rng.nextDouble() < 0.14) {
            // Tall eucalyptus & Monterey cypress windbreak trees behind lots!
            final sp = rng.nextBool()
                ? TreeSpecies.eucalyptus
                : TreeSpecies.montereyCypress;
            addHeroTree(
              sp,
              x,
              y,
              z,
              13.5 + rng.nextDouble() * 10.0,
              rng.nextDouble() * math.pi * 2,
              0.96,
              1.0,
              rng.nextDouble(),
              0.0,
            );
          }

          // 2. Lush coastal cottage gardens between buildings & along sidewalks:
          //    organic leafy hedges and vibrant coastal flower borders (ground.fmat
          //    already carries the seamless green turf underneath).
          if (clear >= 0.9 && clear < 52.0 && !inFarmParcel) {
            // Organic leafy coastal garden hedge (rosemary/escallonia/boxwood)
            if (clear >= 1.8 && rng.nextDouble() < 0.28) {
              final yaw = rng.nextBool() ? 0.0 : math.pi * 0.5;
              stand.plant(
                TreeModel.shrub,
                x,
                y,
                z,
                .85 + rng.nextDouble() * .35,
                yaw,
                3.1,
                1,
                rng.nextDouble(),
                0,
                depth: 1.2,
              );
            }

            // Colorful coastal garden flower & herb clusters right beside sidewalks
            for (var g = 0; g < 3; g++) {
              final fx = x + (rng.nextDouble() - 0.5) * 6.5;
              final fz = z + (rng.nextDouble() - 0.5) * 6.5;
              if (fx < t.x0 ||
                  fx >= t.x0 + t.size ||
                  fz < t.z0 ||
                  fz >= t.z0 + t.size) {
                continue;
              }
              if (clearOf(fx, fz) < 1.1) continue;
              if (town != null &&
                  town.onStreet(fx - t.x0, fz - t.z0, margin: 0.8)) {
                continue;
              }
              if (buildings.hits(fx, fz, pad: 1.0)) continue;
              final fy = t.height(fx, fz);
              if (!_plantFits(fx, fy, fz, 1.35, 1.5)) continue;
              final sc = 0.65 + rng.nextDouble() * 0.45;
              final yaw = rng.nextDouble() * math.pi * 2;
              final cf = math.cos(yaw) * sc * 1.25;
              final sf = math.sin(yaw) * sc * 1.25;
              _m.setValues(
                cf,
                0,
                -sf,
                0,
                0,
                sc,
                0,
                0,
                sf,
                0,
                cf,
                0,
                fx - heroBed.x,
                fy + 0.02,
                fz - heroBed.z,
                1,
              );
              final (gr, gg, gb) =
                  gardenColors[rng.nextInt(gardenColors.length)];
              _c.setValues(gr, gg, gb, (23 + 95.0 / 512.0) / 32.0);
              cropPlants.addInstance(_m, color: _c);
            }
          }
        }
        if (rowHmb % 4 == 0) {
          yield null;
          if (heroBed.dropped) return;
        }
      }
    }

    // D. Fill the river corridor out to the slope behind the first trunks.
    // Test the corners too. At the edge of the valley the tile centre may
    // lie hundreds of metres uphill and miss the entire bottom of the canyon.
    if (region.redwoodCanyon > .28 ||
        [
          for (final x in [t.x0, t.x0 + t.size])
            for (final z in [t.z0, t.z0 + t.size]) RegionSample.at(x, z, 0),
        ].any((r) => r.redwoodCanyon > .28)) {
      const step = 9.0;
      var sunbeamCount = 0;
      for (var lz = 4.5; lz < t.size - 2; lz += step) {
        for (var lx = 4.5; lx < t.size - 2; lx += step) {
          final x = t.x0 + lx + (rng.nextDouble() - .5) * 6.2;
          final z = t.z0 + lz + (rng.nextDouble() - .5) * 6.2;
          final cls = t.classAt(x, z);
          if (cls == 0 || cls == 7 || t.normal(x, z).y < .51) continue;
          final clear = clearOf(x, z);
          if (clear < 2.3 || clear > 116) continue;
          final y = t.height(x, z);
          final locR = RegionSample.at(x, z, y);
          if (locR.redwoodCanyon < .30 ||
              buildings.hits(x, z, pad: 2.0) ||
              (town?.onStreet(x - t.x0, z - t.z0, margin: 1.2) ?? false)) {
            continue;
          }
          if (rng.nextDouble() < .87 * locR.redwoodCanyon &&
              !stand.hasTreeNear(x, z, 5.8)) {
            addHeroTree(
              TreeSpecies.coastRedwood,
              x,
              y,
              z,
              35 + rng.nextDouble() * 25,
              rng.nextDouble() * math.pi * 2,
              .83 + rng.nextDouble() * .34,
              .88 + rng.nextDouble() * .25,
              rng.nextDouble(),
              0,
            );
          }

          // Sword ferns occupy the gaps between trunks along the verge.
          if (clear < 26.0 && clear > 1.8) {
            for (var f = 0; f < 4; f++) {
              final fx = x + (rng.nextDouble() - 0.5) * 8.5;
              final fz = z + (rng.nextDouble() - 0.5) * 8.5;
              if (fx < t.x0 ||
                  fx >= t.x0 + t.size ||
                  fz < t.z0 ||
                  fz >= t.z0 + t.size) {
                continue;
              }
              if (clearOf(fx, fz) < 1.15 || t.normal(fx, fz).y < .83) continue;
              final fy = t.height(fx, fz);
              if (!_plantFits(fx, fy, fz, 1.35, 1.5)) continue;
              final sc = 0.53 + rng.nextDouble() * 0.58;
              final yaw = rng.nextDouble() * math.pi * 2;
              final cf = math.cos(yaw) * sc, sf = math.sin(yaw) * sc;
              _m.setValues(
                cf,
                0,
                -sf,
                0,
                0,
                sc,
                0,
                0,
                sf,
                0,
                cf,
                0,
                fx - heroBed.x,
                fy - 0.05,
                fz - heroBed.z,
                1,
              );
              final v = 0.92 + rng.nextDouble() * 0.30;
              _c.setValues(
                0.035 * v,
                0.091 * v,
                0.026 * v,
                (22 + _fernReach / 512.0) / 32.0,
              );
              final key = ((fx / _fernSize).floor(), (fz / _fernSize).floor());
              final bed = ferns.putIfAbsent(
                key,
                () => InstancedMesh(
                  geometry: _props.swordFern,
                  material: material,
                ),
              );
              bed.addInstance(_m, color: _c);
            }
          }

          // Slanted shafts through gaps in the canopy.
          if (sunbeams != null &&
              clear < 18.0 &&
              sunbeamCount < 56 &&
              rng.nextDouble() < 0.17 * locR.redwoodCanyon) {
            sunbeamCount++;
            final tiltX = 0.34 + (rng.nextDouble() - 0.5) * 0.08;
            final tiltZ = 0.18 + (rng.nextDouble() - 0.5) * 0.08;
            final sc = 0.92 + rng.nextDouble() * 0.48;
            _m.setValues(
              sc,
              0,
              0,
              0,
              tiltX,
              1.0,
              tiltZ,
              0,
              0,
              0,
              sc,
              0,
              x - heroBed.x,
              y - 1.5,
              z - heroBed.z,
              1,
            );
            _c.setValues(1.05, 0.98, 0.66, 0.115 + rng.nextDouble() * 0.065);
            sunbeams.addInstance(_m, color: _c);
          }
        }
        // Spread the slope and clearance tests across work slices.
        yield null;
        if (heroBed.dropped) return;
      }
    }

    // E. Golden Gate Park tree ferns & SF Sunset street trees!
    if (region.goldenGatePark > 0.35) {
      for (var lz = 16.0; lz < t.size - 16.0; lz += 22.0) {
        for (var lx = 16.0; lx < t.size - 16.0; lx += 22.0) {
          final x = t.x0 + lx + (rng.nextDouble() - 0.5) * 9.0;
          final z = t.z0 + lz + (rng.nextDouble() - 0.5) * 9.0;
          final cls = t.classAt(x, z);
          if (cls == 0 || cls == 6 || cls == 7) continue;
          final clear = clearOf(x, z);
          if (clear < 2.8 || clear > 34.0) continue;
          final y = t.height(x, z);
          if (RegionSample.at(x, z, y).goldenGatePark < 0.4) continue;
          if (rng.nextDouble() < 0.52) {
            addHeroTree(
              TreeSpecies.treeFern,
              x,
              y,
              z,
              2.8 + rng.nextDouble() * 2.6,
              rng.nextDouble() * math.pi * 2,
              1.05,
              1.05,
              rng.nextDouble(),
              0.0,
            );
          }
        }
        yield null;
        if (heroBed.dropped) return;
      }
    }

    if (region.sunsetDistrict > 0.35 &&
        (town == null || town.trees.length < 150)) {
      // Fallback SF Sunset street trees only when `.st` trees are absent.
      for (var lz = 12.0; lz < t.size - 12.0; lz += 22.0) {
        for (var lx = 12.0; lx < t.size - 12.0; lx += 22.0) {
          final x = t.x0 + lx + (rng.nextDouble() - 0.5) * 6.0;
          final z = t.z0 + lz + (rng.nextDouble() - 0.5) * 6.0;
          final cls = t.classAt(x, z);
          if (cls == 0 || cls == 6 || cls == 7) continue;
          final clear = clearOf(x, z);
          if (clear < 1.0 || clear > 6.5) continue;
          if (buildings.hits(x, z, pad: 1.5)) continue;
          final y = t.height(x, z);
          if (RegionSample.at(x, z, y).sunsetDistrict < 0.35) continue;
          if (rng.nextDouble() < 0.68) {
            final u = rng.nextDouble();
            final sp = u < 0.48
                ? TreeSpecies.sfPohutukawa
                : (u < 0.80
                      ? TreeSpecies.sfLondonPlane
                      : TreeSpecies.montereyCypress);
            addHeroTree(
              sp,
              x,
              y,
              z,
              5.8 + rng.nextDouble() * 3.8,
              rng.nextDouble() * math.pi * 2,
              0.88,
              1.02,
              rng.nextDouble(),
              0.0,
            );
          }
        }
      }
      yield null;
      if (heroBed.dropped) return;
    }

    // E2. Corridor B (Carmel to Point Lobos / Carmel Highlands):
    //     wind-sculpted Monterey cypress & pine groves (skip Monterey north of Carmel).
    if (region.montereyCarmel > 0.35 && cz > -47500) {
      for (var lz = 16.0; lz < t.size - 16.0; lz += 26.0) {
        for (var lx = 16.0; lx < t.size - 16.0; lx += 26.0) {
          final x = t.x0 + lx + (rng.nextDouble() - 0.5) * 11.0;
          final z = t.z0 + lz + (rng.nextDouble() - 0.5) * 11.0;
          final cls = t.classAt(x, z);
          if (cls == 0 || cls == 6 || cls == 7) continue;
          final clear = clearOf(x, z);
          if (clear < 5.5 || clear > 54.0) continue;
          if (town != null && town.onStreet(x - t.x0, z - t.z0, margin: 1.5)) {
            continue;
          }
          if (buildings.hits(x, z, pad: 1.8)) continue;
          final y = t.height(x, z);
          if (y < 3.5 || t.normal(x, z).y < 0.76) continue;
          if (RegionSample.at(x, z, y).montereyCarmel < 0.35) continue;
          if (rng.nextDouble() < 0.45) {
            final cypress = rng.nextDouble() < 0.58;
            addHeroTree(
              cypress ? TreeSpecies.montereyCypress : TreeSpecies.montereyPine,
              x,
              y,
              z,
              cypress
                  ? 10.5 + rng.nextDouble() * 7.5
                  : 14.0 + rng.nextDouble() * 10.0,
              rng.nextDouble() * math.pi * 2,
              1.02,
              0.98,
              rng.nextDouble(),
              0.0,
            );
          }
        }
        yield null;
        if (heroBed.dropped) return;
      }
    }

    // G. Arrival at Hearst Castle / San Simeon (miles 207-213):
    //    golden oak savanna, ranch fences, cattle & Hearst Ranch zebras!
    if (region.hearstRanch > 0.25) {
      var zebraPlaced = false;
      var cattleHerds = 0;
      var ranchFences = 0;
      for (var lz = 20.0; lz < t.size - 20.0; lz += 28.0) {
        for (var lx = 20.0; lx < t.size - 20.0; lx += 28.0) {
          final x = t.x0 + lx + (rng.nextDouble() - 0.5) * 14.0;
          final z = t.z0 + lz + (rng.nextDouble() - 0.5) * 14.0;
          final cls = t.classAt(x, z);
          if (cls == 0 || cls == 6 || cls == 7) continue;
          final clear = clearOf(x, z);
          if (clear < 7.5 || clear > 135.0) continue;
          final y = t.height(x, z);
          if (y < 5.0) continue;
          final n = t.normal(x, z);
          if (n.y < 0.85) continue;

          // Stately Valley Oaks & Coast Live Oaks dotting the golden hills!
          if (clear > 10.0 && rng.nextDouble() < 0.24) {
            addHeroTree(
              rng.nextBool() ? TreeSpecies.valleyOak : TreeSpecies.coastLiveOak,
              x,
              y,
              z,
              10.0 + rng.nextDouble() * 9.0,
              rng.nextDouble() * math.pi * 2,
              1.12 + rng.nextDouble() * 0.24,
              1.0,
              rng.nextDouble(),
              0.14,
            );
          }

          // Wooden ranch pasture fences bordering the highway!
          if (clear > 7.5 &&
              clear < 22.0 &&
              ranchFences < 10 &&
              rng.nextDouble() < 0.22) {
            ranchFences++;
            final ang = rng.nextDouble() * math.pi;
            addFenceRun(
              x,
              z,
              x + math.cos(ang) * 72.0,
              z + math.sin(ang) * 72.0,
              false,
              1.0,
            );
          }

          // Grazing cattle and Hearst Ranch zebras on gentle golden pastures!
          if (clear > 12.0 && clear < 78.0 && n.y > 0.92) {
            final locR = RegionSample.at(x, z, y);
            if (locR.hearstRanch > 0.35 &&
                !zebraPlaced &&
                rng.nextDouble() < 0.30) {
              zebraPlaced = true;
              for (var a = 0; a < 8; a++) {
                final ax = x + (rng.nextDouble() - 0.5) * 24.0;
                final az = z + (rng.nextDouble() - 0.5) * 24.0;
                if (ax < t.x0 ||
                    ax >= t.x0 + t.size ||
                    az < t.z0 ||
                    az >= t.z0 + t.size) {
                  continue;
                }
                if (clearOf(ax, az) < 10.0) continue;
                final ay = t.height(ax, az);
                if (ay < 4.5 || t.normal(ax, az).y < 0.88) continue;
                final yaw = rng.nextDouble() * math.pi * 2;
                final sc = 0.96 + rng.nextDouble() * 0.16;
                final ca = math.cos(yaw) * sc, sa = math.sin(yaw) * sc;
                _m.setValues(
                  ca,
                  0,
                  -sa,
                  0,
                  0,
                  sc,
                  0,
                  0,
                  sa,
                  0,
                  ca,
                  0,
                  ax - heroBed.x,
                  ay - 0.04,
                  az - heroBed.z,
                  1,
                );
                _c.setValues(0.82, 0.80, 0.76, 1.0);
                zebras.addInstance(_m, color: _c);
              }
            } else if (cattleHerds < 3 && rng.nextDouble() < 0.14) {
              cattleHerds++;
              for (var a = 0; a < 6; a++) {
                final ax = x + (rng.nextDouble() - 0.5) * 26.0;
                final az = z + (rng.nextDouble() - 0.5) * 26.0;
                if (ax < t.x0 ||
                    ax >= t.x0 + t.size ||
                    az < t.z0 ||
                    az >= t.z0 + t.size) {
                  continue;
                }
                if (clearOf(ax, az) < 10.0) continue;
                final ay = t.height(ax, az);
                if (ay < 4.5 || t.normal(ax, az).y < 0.88) continue;
                final yaw = rng.nextDouble() * math.pi * 2;
                final sc = 0.96 + rng.nextDouble() * 0.18;
                final ca = math.cos(yaw) * sc, sa = math.sin(yaw) * sc;
                _m.setValues(
                  ca,
                  0,
                  -sa,
                  0,
                  0,
                  sc,
                  0,
                  0,
                  sa,
                  0,
                  ca,
                  0,
                  ax - heroBed.x,
                  ay - 0.04,
                  az - heroBed.z,
                  1,
                );
                if (a % 3 == 0) {
                  _c.setValues(0.32, 0.16, 0.08, 1.0);
                } else {
                  _c.setValues(0.062, 0.058, 0.056, 1.0);
                }
                cows.addInstance(_m, color: _c);
              }
            }
          }
        }
        yield null;
        if (heroBed.dropped) return;
      }
    }

    // Attach all populated regional meshes to heroBed.
    void attach(InstancedMesh? m, {bool shadows = true}) {
      if (m == null || m.instanceCount == 0) return;
      heroBed.node.add(
        Node()
          ..shadowStatic = shadows
          ..shadowCastingMode = shadows
              ? ShadowCastingMode.on
              : ShadowCastingMode.off
          ..addComponent(InstancedMeshComponent(m)),
      );
    }

    attach(woodFences);
    attach(wireFences, shadows: false);
    attach(lawnPatches, shadows: false);
    attach(cropBeds, shadows: false);
    attach(cropPlants, shadows: false);
    attach(pumpkins);
    attach(tractors);
    attach(crates);
    attach(cows);
    attach(zebras);
    if (ferns.isNotEmpty) {
      final beds = _ferns[t] = [];
      for (final entry in ferns.entries) {
        final (i, j) = entry.key;
        // Child transforms stay tile-relative. The visibility bounds are in
        // world coordinates and survive a change of the local origin.
        final child = Node()
          ..shadowCastingMode = ShadowCastingMode.off
          ..addComponent(InstancedMeshComponent(entry.value));
        heroBed.node.add(child);
        beds.add(_Bed(child, i * _fernSize, j * _fernSize));
      }
    }
    if (sunbeams != null && sunbeams.instanceCount > 0) {
      attach(sunbeams, shadows: false);
      _beams[t] = heroBed.node.children.last;
    }
  }

  _CropKind _cropForRegion(RegionSample r, int hash) {
    final idx = hash.abs() % 100;
    if (r.montereyBayFarms > r.sanMateoFarms) {
      return idx < 52 ? _CropKind.strawberry : _CropKind.artichoke;
    }
    // San Mateo Coast: pumpkins, artichokes, brussels sprouts, coastal flowers.
    if (idx < 30) return _CropKind.pumpkin;
    if (idx < 56) return _CropKind.artichoke;
    if (idx < 78) return _CropKind.brussels;
    return _CropKind.flowers;
  }

  _CropKind _cropFromName(String crop, RegionSample r, int hash) {
    final c = crop.toLowerCase();
    if (c.contains('pump')) return _CropKind.pumpkin;
    if (c.contains('arti')) return _CropKind.artichoke;
    if (c.contains('brus') || c.contains('cabb')) return _CropKind.brussels;
    if (c.contains('flow') || c.contains('nurs')) return _CropKind.flowers;
    if (c.contains('straw') || c.contains('berr')) return _CropKind.strawberry;
    return _cropForRegion(r, hash);
  }

  int _populateCropRows(
    GroundTile t,
    _Bed heroBed,
    double minX,
    double maxX,
    double minZ,
    double maxZ,
    double rowAngle,
    _CropKind crop,
    InstancedMesh cropBeds,
    InstancedMesh cropPlants,
    InstancedMesh pumpkins,
    math.Random rng, {
    double minClear = 2.5,
    bool allowUrbanClass = false,
    TownCover? town,
    PlantingClearance? buildings,
    bool Function(double lx, double lz)? insideTest,
  }) {
    final rowSpacing = switch (crop) {
      _CropKind.pumpkin => 3.4,
      _CropKind.artichoke => 2.8,
      _CropKind.brussels => 2.4,
      _CropKind.flowers => 2.2,
      _CropKind.strawberry => 2.0,
    };
    final dx = math.cos(rowAngle), dz = math.sin(rowAngle);
    final px = -dz, pz = dx;
    final cx = (minX + maxX) * 0.5, cz = (minZ + maxZ) * 0.5;
    final spanX = maxX - minX, spanZ = maxZ - minZ;
    final halfSpan = math.sqrt(spanX * spanX + spanZ * spanZ) * 0.52;
    final rows = (halfSpan * 2 / rowSpacing).floor().clamp(1, 36);
    var placed = 0;

    // Flower strips cycle through Half Moon Bay floriculture hues per row!
    const flowerPalette = [
      (0.58, 0.44, 0.04), // marigold gold
      (0.56, 0.22, 0.06), // coastal orange poppy
      (0.46, 0.09, 0.14), // crimson
      (0.32, 0.14, 0.42), // lavender purple
      (0.54, 0.50, 0.36), // cream daisy
    ];

    for (var rIdx = -rows ~/ 2; rIdx <= rows ~/ 2; rIdx++) {
      final off = rIdx * rowSpacing;
      final flowerRow = flowerPalette[(rIdx.abs() ~/ 2) % flowerPalette.length];
      for (var along = -halfSpan; along <= halfSpan; along += 10.0) {
        final lx = cx + px * off + dx * along;
        final lz = cz + pz * off + dz * along;
        if (lx < minX || lx > maxX || lz < minZ || lz > maxZ) continue;
        if (insideTest != null && !insideTest(lx, lz)) continue;
        final wx = t.x0 + lx, wz = t.z0 + lz;
        final clear = clearOf(wx, wz);
        if (clear < minClear || clear > 125.0) continue;
        if (town != null && town.onStreet(lx, lz, margin: 1.4)) continue;
        if (buildings != null && buildings.hits(wx, wz, pad: 2.0)) continue;
        // Check both ends of the 10 m crop bed so angled rows never poke onto
        // the highway, side streets, or buildings.
        final ex0 = wx - dx * 4.6, ez0 = wz - dz * 4.6;
        final ex1 = wx + dx * 4.6, ez1 = wz + dz * 4.6;
        if (clearOf(ex0, ez0) < minClear - 0.5 ||
            clearOf(ex1, ez1) < minClear - 0.5) {
          continue;
        }
        if (town != null &&
            (town.onStreet(ex0 - t.x0, ez0 - t.z0, margin: 1.0) ||
                town.onStreet(ex1 - t.x0, ez1 - t.z0, margin: 1.0))) {
          continue;
        }
        if (buildings != null &&
            (buildings.hits(ex0, ez0, pad: 1.2) ||
                buildings.hits(ex1, ez1, pad: 1.2))) {
          continue;
        }
        final wy = t.height(wx, wz);
        if (wy < 2.8) continue;
        final n = t.normal(wx, wz);
        if (n.y < 0.94) continue;
        final cls = t.classAt(wx, wz);
        if (cls == 0 ||
            cls == 2 ||
            cls == 7 ||
            (!allowUrbanClass && cls == 6)) {
          continue;
        }

        final width = rowSpacing * 1.075;
        final startY = t.height(wx - dx * 5, wz - dz * 5);
        final endY = t.height(wx + dx * 5, wz + dz * 5);
        if (!_farmProp(
          t,
          'crop',
          boxAt(
            V3(wx, wy, wz),
            V3(dx, 0, dz),
            5.25,
            math.max(1.2, width * .5),
            math.min(wy, math.min(startY, endY)) - .5,
            math.max(wy, math.max(startY, endY)) + 1.8,
          ),
          solid: false,
        )) {
          continue;
        }
        placed++;
        // Sample the ground at both ends of each short section instead
        // of balancing a rigid ten-metre ridge on one height sample.
        if (crop == _CropKind.strawberry) {
          _c.setValues(0.055, 0.052, 0.054, 1.0);
        } else {
          _c.setValues(0.143, 0.088, 0.047, 1.0);
        }
        var y0 = startY;
        for (var k = 0; k < 4; k++) {
          final end = (k + 1) * 2.5 - 5;
          final y1 = t.height(wx + dx * end, wz + dz * end);
          final mid = end - 1.25;
          final mx = wx + dx * mid, mz = wz + dz * mid;
          final crossRise =
              t.height(mx + dz * width * .5, mz - dx * width * .5) -
              t.height(mx - dz * width * .5, mz + dx * width * .5);
          _m.setValues(
            dz * width,
            crossRise,
            -dx * width,
            0,
            0,
            1,
            0,
            0,
            dx,
            (y1 - y0) / 2.5,
            dz,
            0,
            mx - heroBed.x,
            (y0 + y1) * .5,
            mz - heroBed.z,
            1,
          );
          cropBeds.addInstance(_m, color: _c);
          y0 = y1;
        }

        // 3D crop foliage plants spaced along the 10 m bed.
        final plantStep = crop == _CropKind.pumpkin ? 3.2 : 2.5;
        for (var s = -3.8; s <= 3.8; s += plantStep) {
          final sx = wx + dx * s;
          final sz = wz + dz * s;
          final syH = t.height(
            sx.clamp(t.x0, t.x0 + t.size - 0.1),
            sz.clamp(t.z0, t.z0 + t.size - 0.1),
          );
          final hPlant = switch (crop) {
            _CropKind.pumpkin => 0.55 + rng.nextDouble() * 0.18,
            _CropKind.artichoke => 0.95 + rng.nextDouble() * 0.25,
            _CropKind.brussels => 0.85 + rng.nextDouble() * 0.20,
            _CropKind.flowers => 0.62 + rng.nextDouble() * 0.18,
            _CropKind.strawberry => 0.38 + rng.nextDouble() * 0.10,
          };
          final wPlant = switch (crop) {
            _CropKind.pumpkin => 1.35,
            _CropKind.artichoke => 1.15,
            _CropKind.brussels => 0.72,
            _CropKind.flowers => 0.88,
            _CropKind.strawberry => 0.72,
          };
          final pYaw = rng.nextDouble() * math.pi * 2;
          final cp = math.cos(pYaw) * wPlant, sp = math.sin(pYaw) * wPlant;
          _m.setValues(
            cp,
            0,
            -sp,
            0,
            0,
            hPlant,
            0,
            0,
            sp,
            0,
            cp,
            0,
            sx - heroBed.x,
            syH + 0.12,
            sz - heroBed.z,
            1,
          );
          final jitter = 0.88 + rng.nextDouble() * 0.24;
          final (cr, cg, cb) = switch (crop) {
            _CropKind.pumpkin => (0.085, 0.175, 0.048),
            _CropKind.artichoke => (0.125, 0.185, 0.128),
            _CropKind.brussels => (0.068, 0.165, 0.062),
            _CropKind.flowers => flowerRow,
            _CropKind.strawberry => (0.095, 0.195, 0.052),
          };
          // Cell 23 (ruffled crop/flower cluster) with smooth 115 m distance fade.
          _c.setValues(
            cr * jitter,
            cg * jitter,
            cb * jitter,
            (23 + 115.0 / 512.0) / 32.0,
          );
          cropPlants.addInstance(_m, color: _c);

          // Bright 3D ribbed orange pumpkins nestled along San Mateo pumpkin rows!
          if (crop == _CropKind.pumpkin &&
              clear < 80.0 &&
              rng.nextDouble() < 0.72) {
            final ox = sx + px * (rng.nextDouble() - 0.5) * 0.85;
            final oz = sz + pz * (rng.nextDouble() - 0.5) * 0.85;
            final pSc = 0.95 + rng.nextDouble() * 0.55;
            _m.setValues(
              pSc,
              0,
              0,
              0,
              0,
              pSc,
              0,
              0,
              0,
              0,
              pSc,
              0,
              ox - heroBed.x,
              t.height(ox, oz) + .17,
              oz - heroBed.z,
              1,
            );
            _c.setValues(0.76, 0.28, 0.022, 1.0);
            pumpkins.addInstance(_m, color: _c);
          }
        }
      }
    }
    return placed;
  }

  // A continuous field shared by mapped and local plants. The long waves
  // group neighbouring crowns, the short ones break up the margins.
  static double _coverBank(double x, double z) =>
      .5 +
      .22 * math.sin(x * .126 + z * .077 + math.sin(z * .23)) +
      .17 * math.sin(z * .289 - x * .102) +
      .11 * math.sin(x * .61 + z * .36);

  // Both .p and .c carry the measured ground RGB. Use the same green
  // excess and exposure as the meadow palette in ground.fmat.
  static double _dryness(ByteData rgb, int k) {
    final r = rgb.getUint8(k), g = rgb.getUint8(k + 1), b = rgb.getUint8(k + 2);
    final light = (.33 * r + .53 * g + .14 * b) / 255;
    final green = ((g - r + 10.2) / 31.875).clamp(0.0, 1.0);
    return (.73 - .78 * green * green * (3 - 2 * green) + .95 * (light - .38))
        .clamp(0.0, 1.0);
  }

  final _m = vm.Matrix4.zero();
  final _c = vm.Vector4(1, 1, 1, 1);
  void _add(
    InstancedMesh mesh,
    int look,
    double x,
    double y,
    double z,
    double tall,
    double turn,
    double r,
    double g,
    double b, {
    double breadth = 1,
    double fadeAt = 0,
    double dx = 0,
    double dz = 0,
    double? aspectOverride,
  }) {
    final wide = tall * (aspectOverride ?? _aspect[look]) * breadth;
    final c = math.cos(turn) * wide, s = math.sin(turn) * wide;
    final sink = switch (look) {
      >= 16 => .13,
      < 4 || 13 => .12,
      _ => .035,
    };
    _m.setValues(
      c,
      dx * wide,
      -s,
      0,
      0,
      tall,
      0,
      0,
      s,
      dz * wide,
      c,
      0,
      x,
      y - tall * sink,
      z,
      1,
    );
    _c.setValues(r, g, b, (look + fadeAt / 512) / 32);
    mesh.addInstance(_m, color: _c);
  }

  /// Build just outside the fade distances. A second, sparse grass layer
  /// extends beyond the dense patches without streaming a 120 m lawn.
  void follow(V3 eye, {V3? prepare}) {
    final here = (
      (eye.x / 12).floor(),
      (eye.z / 12).floor(),
      reach,
      prepare == null ? null : (prepare.x / 24).floor(),
      prepare == null ? null : (prepare.z / 24).floor(),
    );
    if (here == _last) return;
    _last = here;
    final live = <int>{};
    void growAround(V3 center, double maxReach) {
      if (maxReach <= 0) return;
      for (var layer = 0; layer < 3; layer++) {
        final size = layer == 2 ? 64.0 : 32.0;
        final radius = switch (layer) {
          0 => math.min(82.0, maxReach),
          1 => math.min(122.0, maxReach),
          _ => maxReach,
        };
        final cx = (center.x / size).floor(), cz = (center.z / size).floor();
        final limit = radius + size * .71 + 18;
        final n = (limit / size).ceil();
        // On a jump or first load, fill the verge nearest the lens first.
        for (var ring = 0; ring <= n; ring++) {
          for (var j = -ring; j <= ring; j++) {
            for (var i = -ring; i <= ring; i++) {
              if (i.abs() != ring && j.abs() != ring) continue;
              final x = (cx + i) * size, z = (cz + j) * size;
              final dx = x + size / 2 - center.x, dz = z + size / 2 - center.z;
              if (dx * dx + dz * dz > limit * limit) continue;
              final key = tileKey(cx + i, cz + j) * 3 + layer;
              live.add(key);
              if (_near.containsKey(key)) continue;
              final t = tileAt(x + size / 2, z + size / 2);
              if (t == null || !t.ready || t.cover == null) continue;
              final bed = _near[key] = _bed(x, z);
              work.add(
                _grow(t, bed, key, layer, size, radius),
                keep: () => !bed.dropped,
              );
            }
          }
        }
      }
    }

    growAround(eye, reach);
    if (prepare != null && (prepare - eye).length > reach) {
      growAround(prepare, math.min(reach, 130));
    }
    _near.removeWhere((key, bed) {
      if (live.contains(key)) return false;
      bed.dropped = true;
      if (bed.node.parent != null) root.remove(bed.node);
      return true;
    });
  }

  Iterable<void> _grow(
    GroundTile t,
    _Bed bed,
    int seed,
    int layer,
    double size,
    double radius,
  ) sync* {
    final rng = math.Random(seed & 0x3fffffff);
    final bush = layer == 2;
    final mesh = InstancedMesh(
      geometry: bush ? _two : _blade,
      material: material,
    );
    final density = switch (layer) {
      0 => 2.18,
      1 => .41,
      _ => .32,
    };
    final tries = (size * size * density * thickness).round();
    final cover = t.cover!;
    final rgb = ByteData.sublistView(cover);
    final bedRegion = RegionSample.at(
      bed.x + size * 0.5,
      bed.z + size * 0.5,
      30,
    );
    final town = _townCovers[t];
    final urbanLawn = math.max(bedRegion.sf, bedRegion.halfMoonBay);
    // Clean mowed SF / GGP lawns & Half Moon Bay yards: no desert scrub or
    // dark speckled wild-grass tufts on top of ground.fmat's crisp micro turf.
    if (urbanLawn > 0.45 || bedRegion.goldenGatePark > 0.45) return;
    // A closed canopy has duff and sword fern, little meadow grass.
    if (bedRegion.redwoodCanyon > .5 && (layer != 0 || fine)) return;

    for (var i = 0; i < tries; i++) {
      if (i % 100 == 99) yield null;
      final lx = rng.nextDouble() * size, lz = rng.nextDouble() * size;
      final x = bed.x + lx, z = bed.z + lz;
      final u = x - t.x0, v = z - t.z0;
      if (u < 0 || u >= t.size || v < 0 || v >= t.size) continue;
      if (town != null && town.onStreet(u, v, margin: 0.7)) continue;
      final k = ((v ~/ 4) * 256 + (u ~/ 4)) * 4, kind = cover[k + 3];
      if (kind < 1 || kind > 5) continue;
      final bank =
          .73 * _coverBank(x, z) + .135 * (1 + math.sin(x * 1.57 + z * 1.16));
      final chance = bush
          ? switch (kind) {
              4 => .87,
              5 => .65,
              3 => .34,
              1 => .22,
              _ => .15,
            }
          : switch (kind) {
              3 => 1.0,
              4 => .78,
              5 => .36,
              1 => .61,
              _ => .44,
            };
      // Suppress wild scrub on SF lawns, Half Moon Bay yards, and San Simeon pastures.
      final regionChance = bush
          ? (1.0 -
                bedRegion.goldenGatePark * 0.85 -
                urbanLawn * 0.85 -
                bedRegion.sanSimeon * 0.55)
          : 1.0;
      final group = bush
          ? (bank * 2.6 - .82).clamp(.018, 1.0)
          : .18 + 1.3 * bank;
      if (rng.nextDouble() >
          chance * group * regionChance * (1 - .77 * bedRegion.redwoodCanyon)) {
        continue;
      }
      final y = t.height(x, z);
      if (y < 2.3 || kind == 1 && y < 5.8 && bedRegion.montereyDunes < 0.3) {
        continue;
      }
      final normal = t.normal(x, z);
      final dx = -normal.x / normal.y, dz = -normal.z / normal.y;
      final slope = dx * dx + dz * dz;
      if (slope > 1.65 || slope > .67 && rng.nextDouble() < .7) continue;
      final clear = math.min(clearOf(x, z), shopClearance?.call(x, z) ?? 1e9);
      if (clear < (bush ? 1.4 : .54)) continue;
      final pick = rng.nextDouble(), shade = .79 + rng.nextDouble() * .42;
      final light = cover[k + 1] / 255;
      final dry =
          (_dryness(rgb, k) +
                  .42 * (.5 - bank) +
                  .22 * (rng.nextDouble() - .5) +
                  bedRegion.sanSimeon * 0.34 -
                  urbanLawn * 0.45 -
                  bedRegion.goldenGatePark * 0.30 -
                  bedRegion.redwoodCanyon * 0.32)
              .clamp(0.0, 1.0);
      if (bush) {
        final look = _scrubLooks[rng.nextInt(_scrubLooks.length)];
        final windCut = 1.0 - bedRegion.marin * 0.35;
        final tall =
            (.48 + pick * pick * (kind >= 4 ? 1.68 : 1.10)) *
            (.74 + bank * .46) *
            windCut;
        final breadth = .94 + rng.nextDouble() * .55;
        if (tall * _aspect[look] * breadth * .5 + .16 > clear ||
            !_plantFits(x, y, z, tall * _aspect[look] * breadth * .5, tall)) {
          continue;
        }
        // Late-spring yellow bush lupine blooms on Marin & San Mateo headlands!
        final lupine =
            (bedRegion.marin + bedRegion.sanMateo) > 0.4 &&
            bank > 0.62 &&
            pick > 0.78;
        _add(
          mesh,
          look,
          lx,
          y,
          lz,
          tall,
          rng.nextDouble() * 6.283,
          (lupine ? .28 : .101 + .081 * dry) * shade,
          (lupine ? .24 : .139 + .024 * dry) * shade,
          (lupine ? .05 : .068 + .042 * rng.nextDouble()) * shade,
          breadth: breadth,
          fadeAt: radius * (.74 + rng.nextDouble() * .26),
        );
      } else {
        // Abundant coastal ice plant on Marina/Seaside dunes and coastal bluffs;
        // never ice plant inside urban SF / Half Moon Bay lawns!
        final iceChance = urbanLawn > 0.35
            ? 0.0
            : (bedRegion.montereyDunes > 0.35 ? 0.72 : 0.44);
        final ice =
            ((kind == 2 || kind == 1) && bank > .50 && pick < iceChance) ||
            (bedRegion.montereyDunes > 0.45 && kind <= 3 && pick < 0.55);
        final look = ice ? 19 : (rng.nextBool() ? 17 : 16 + rng.nextInt(3));
        final lawnTrim =
            1.0 - math.max(bedRegion.goldenGatePark * 0.60, urbanLawn * 0.55);
        final tall = ice
            ? .24 + .28 * pick
            : (.32 + .41 * pick) * (.76 + .46 * bank) * lawnTrim;
        final spread = (1.18 - slope * .62).clamp(.54, 1.10);
        final width = math.min(
          (clear - .24) * 1.75,
          tall * _aspect[look] * spread,
        );
        final verge = .38 + (1.0 - bank) * 1.85;
        if (clear < .54 + verge && rng.nextDouble() * verge > clear - .54) {
          continue;
        }
        final tone = shade * (.69 + light * .59) * (1.0 - .12 * slope);
        final life = .56 + .20 * bank + .24 * rng.nextDouble();
        // Regional late-spring grass hues: emerald SF/HMB lawns & redwoods,
        // mustard-gold San Mateo headlands, golden-amber San Simeon savanna.
        final goldBoost =
            bedRegion.sanSimeon * 0.14 +
            bedRegion.sanMateo * (1.0 - bedRegion.halfMoonBay) * 0.06;
        final greenBoost =
            urbanLawn * 0.08 +
            bedRegion.goldenGatePark * 0.06 +
            bedRegion.redwoodCanyon * 0.04;
        if (!_plantFits(x, y, z, width * .5, tall)) continue;
        _add(
          mesh,
          look,
          lx,
          y,
          lz,
          tall,
          0,
          (ice ? .16 : .129 + .162 * dry + goldBoost - greenBoost * 0.65) *
              tone,
          (ice ? .17 : .150 + .071 * dry + goldBoost * 0.5 + greenBoost) * tone,
          (ice ? .13 : .093 + .034 * dry - goldBoost * 0.2 - greenBoost * 0.2) *
              tone,
          breadth: width / (tall * _aspect[look]),
          dx: dx,
          dz: dz,
          fadeAt: radius * life,
        );
      }
    }
    if (mesh.instanceCount == 0) return;
    bed.node
      ..shadowStatic = true
      ..shadowCastingMode = bush ? ShadowCastingMode.on : ShadowCastingMode.off
      ..addComponent(InstancedMeshComponent(mesh));
    root.add(bed.node);
  }
}
