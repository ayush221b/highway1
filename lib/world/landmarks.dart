import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/contracts.dart';
import '../core/road_bed.dart';
import '../core/features.dart';
import '../core/lamps.dart';
import '../core/solids.dart';
import 'landmark_blocks.dart';
import 'clearance.dart';
import 'roadside/geometry.dart' show speck;
import 'thin.dart';
import 'work_queue.dart';

export 'landmark_blocks.dart';

const _dir = 'assets/world/landmarks';

/// Distances are to the footprint, so approaching either end of a long bridge
/// requests its railings before the driver reaches them.
int? landmarkLevel(double distance, double reach, int? previous) {
  if (distance > reach + (previous == null ? 0 : 120)) return null;
  if (distance <
      math.min(
        reach * (previous == 0 ? .58 : .49),
        previous == 0 ? 820 : 710,
      )) {
    return 0;
  }
  if (distance < math.min(reach * .71, previous == 1 ? 4000 : 3700)) return 1;
  return 2;
}

/// The far DEM samples the bay at 64 m. Slopes interpolated across the
/// shoreline can project well past the cliffs in the finer island mesh.
/// Lower just the overlapping coarse samples, retaining deeper seabed.
void fitIslandRelief(HeightGrid tile, V3 centre, double radius) {
  final x = centre.x - tile.x0, z = centre.z - tile.z0;
  if (x < -radius ||
      x > tile.size + radius ||
      z < -radius ||
      z > tile.size + radius) {
    return;
  }

  final step = tile.cell;
  final last = tile.samples - 1;
  final i0 = math.max(0, ((x - radius) / step).ceil());
  final i1 = math.min(last, ((x + radius) / step).floor());
  final j0 = math.max(0, ((z - radius) / step).ceil());
  final j1 = math.min(last, ((z + radius) / step).floor());
  for (var j = j0; j <= j1; j++) {
    for (var i = i0; i <= i1; i++) {
      final dx = i * step - x, dz = j * step - z;
      if (dx * dx + dz * dz > radius * radius) continue;
      final k = j * tile.samples + i;
      tile.heights[k] = math.min(tile.heights[k], -4.0);
    }
  }
}

class _Site extends LandmarkSite {
  _Site(super.name, super.data);
  Node? active;
  Node? beacon;
  int? wanted, visible;
  bool grounded = false;
  int generation = 0;

  /// Where the camera was when the thin parts were put in order, and for how
  /// long it has been looking back that way.
  V3 seenFrom = V3.zero;
  double turned = 0;

  void move(Node node, V3 origin) {
    final p = anchor - origin;
    node.position = vm.Vector3(p.x, p.y, p.z);
  }
}

/// Footprints load with the two shared texture sheets. Mesh requests have
/// generation numbers to handle fast travel.
class Landmarks {
  Landmarks._(
    this._root,
    this._work,
    this._height,
    this._blocks,
    this._material,
    this._strips,
    this._sites,
    this._features,
    this._clearance,
  );
  final Node _root;
  final Node _ready = Node(name: 'Landmark shaders');
  final WorkQueue _work;
  final double? Function(double, double) _height;
  final BlockMap _blocks;

  /// The paint, and the same paint on whatever is too thin for a mesh.
  final FmatMaterial _material, _strips;
  final PhysicallyBasedMaterial _beaconMat = PhysicallyBasedMaterial()
    ..baseColorFactor = vm.Vector4(1, .90, .62, .08)
    ..emissiveFactor = vm.Vector4(2.4, 2.0, 1.1, 1)
    ..alphaMode = AlphaMode.blend
    ..roughnessFactor = 1
    ..metallicFactor = 0
    ..doubleSided = true;
  late final MeshGeometry _beaconGeo = _buildBeacon();
  final List<_Site> _sites;
  final RoadFeatures _features;
  final Clearance _clearance;
  V3? _origin;
  V3 _eye = V3.zero;
  double _time = 0;
  double _night = -1;

  FmatMaterial? _fallMat;
  late final MeshGeometry _fallGeo = _buildFall();

  /// A sheet of moving water over the modelled fall at McWay, on the same
  /// curve as tool/landmarks/south.py, with mist where it meets the sand.
  static MeshGeometry _buildFall() {
    final pos = <double>[], nor = <double>[], uv = <double>[];
    final tint = <double>[], idx = <int>[];
    void quad(List<V3> p, List<(double, double)> at, double alpha) {
      final base = pos.length ~/ 3;
      for (final (i, v) in p.indexed) {
        pos.addAll([v.x, v.y, v.z]);
        nor.addAll([0, 0, 1]);
        uv.addAll([at[i].$1, at[i].$2]);
        tint.addAll([1, 1, 1, alpha]);
      }
      idx.addAll([base, base + 1, base + 2, base + 1, base + 3, base + 2]);
    }

    // Two sheets at an angle, so it has body from every side.
    for (final turn in const [-.35, .5]) {
      final c = math.cos(turn), s = math.sin(turn);
      V3 at(double t, double u) {
        final half = .62 + 1.1 * t * t;
        final across = (u * 2 - 1) * half;
        return V3(
          across * c,
          26.35 - 24.5 * t * t,
          -(8.13 - 9.9 * t) + across * s + .16,
        );
      }

      const steps = 20;
      for (var i = 0; i < steps; i++) {
        final a = i / steps, b = (i + 1) / steps;
        quad(
          [at(a, 0), at(a, 1), at(b, 0), at(b, 1)],
          [(0, a), (1, a), (0, b), (1, b)],
          1,
        );
      }
    }
    for (var k = 0; k < 3; k++) {
      final a = k * math.pi / 3, c = math.cos(a) * 4.6, s = math.sin(a) * 4.6;
      quad(
        [
          V3(-c, 5.2, 1.9 - s),
          V3(c, 5.2, 1.9 + s),
          V3(-c, 1.4, 1.9 - s),
          V3(c, 1.4, 1.9 + s),
        ],
        const [(0, 0), (1, 0), (0, 1), (1, 1)],
        0,
      );
    }
    return MeshGeometry.fromArrays(
      positions: Float32List.fromList(pos),
      normals: Float32List.fromList(nor),
      texCoords: Float32List.fromList(uv),
      colors: Float32List.fromList(tint),
      indices: idx,
      retainCpuData: false,
    );
  }

  /// Soft misty opposing cones sweeping from the Fresnel lens.
  static MeshGeometry _buildBeacon() {
    final pos = <double>[], nor = <double>[], idx = <int>[];
    const segs = 14;
    for (final (len, r0, r1, drop) in const [
      (145.0, .55, 10.0, 3.6),
      (80.0, .38, 4.2, 1.5),
    ]) {
      for (final dir in const [-1.0, 1.0]) {
        final base = pos.length ~/ 3;
        for (var i = 0; i < segs; i++) {
          final a = 2 * math.pi * i / segs;
          final c = math.cos(a), s = math.sin(a);
          pos.addAll([c * r0, s * r0, 0]);
          nor.addAll([c, s, 0]);
          pos.addAll([c * r1, s * r1 - drop, dir * len]);
          nor.addAll([c, s, 0]);
        }
        for (var i = 0; i < segs; i++) {
          final j = (i + 1) % segs;
          final a = base + i * 2, b = base + i * 2 + 1;
          final c = base + j * 2, d = base + j * 2 + 1;
          idx.addAll([a, b, c, b, d, c]);
        }
      }
    }
    return MeshGeometry.fromArrays(
      positions: Float32List.fromList(pos),
      normals: Float32List.fromList(nor),
      indices: idx,
      retainCpuData: false,
    );
  }

  static Future<Landmarks> load(
    Node root,
    WorkQueue work,
    RoadModel road,
    double? Function(double, double) height,
    BlockMap blocks,
    RoadFeatures features,
    Clearance clearance,
  ) async {
    final (table, index, color, light, material, strips) = await (
      rootBundle.loadString('$_dir/sites.json'),
      rootBundle.load('$_dir/streets.idx'),
      Texture2D.fromAsset('$_dir/paint.jpg'),
      Texture2D.fromAsset('$_dir/night.png'),
      loadFmatMaterial('assets/materials/landmark.fmat'),
      loadFmatMaterial('assets/materials/wire.fmat'),
    ).wait;
    final data = jsonDecode(table) as Map<String, dynamic>;
    reserveLandmarks(index, data, road, features, clearance);
    for (final paint in [material, strips].map(Thin.watch)) {
      paint.parameters
        ..setTextureSource('paint', color)
        ..setTextureSource('lights', light);
    }
    final sites = [
      for (final e in data.entries) _Site(e.key, e.value)..align(road),
    ];
    final marks = Landmarks._(
      root,
      work,
      height,
      blocks,
      material,
      strips,
      sites,
      features,
      clearance,
    ).._fallMat = await loadFmatMaterial('assets/materials/fall.fmat');
    root.add(marks._ready..addAll([material, strips].map(speck)));
    for (final site in sites) {
      final rings = data[site.name]['footprints'] as List?;
      if (rings == null) continue;
      for (final ring in rings.cast<List>()) {
        marks._footprints.add(
          site,
          Block(
            [
              for (var i = 0; i < ring.length; i += 2)
                site.anchor +
                    site.point(
                      (ring[i] as num).toDouble(),
                      0,
                      (ring[i + 1] as num).toDouble(),
                    ),
            ],
            0,
            0,
          ),
        );
      }
    }
    return marks;
  }

  /// The lamps on the deck of the Golden Gate Bridge.
  Iterable<Lamp> get lamps =>
      _sites.firstWhere((s) => s.name == 'gate').gate?.lamps ?? const [];

  final _footprints = BlockMap();
  late final _island = _sites.firstWhere((s) => s.name == 'alcatraz');

  void fitFarRelief(HeightGrid tile) {
    fitIslandRelief(tile, _island.anchor, _island.radius + tile.cell);
  }

  /// The older .hs tiles can contain a generic house for the same building.
  /// Only replace an extrusion centred inside a modelled structure.
  bool replaces(List<V3> ring) {
    final p = ring.reduce((a, b) => a + b) * (1 / ring.length);
    return _footprints.near(p.x, p.z, 0).any((b) => b.out(p.x, p.z) != null);
  }

  void update(
    V3 eye,
    V3 origin,
    double night, {
    V3? prepare,
    double time = 0,
    V3 looking = V3.zero,
  }) {
    final passed = (time - _time).clamp(0.0, .1);
    _time = time;
    _eye = eye;
    if (_fallMat?.parameters case final fall?) {
      fall
        ..setFloat('time', time % 600)
        ..setFloat('light', 1 - .88 * night);
    }
    if ((night - _night).abs() > .004) {
      _night = night;
      for (final paint in [_material, _strips]) {
        paint.parameters.setFloat('glow', night * night * 5.5);
      }
      final beam = .30 + .70 * night;
      _beaconMat
        ..baseColorFactor = vm.Vector4(1, .90, .62, .055 + .075 * beam)
        ..emissiveFactor = vm.Vector4(2.6 * beam, 2.1 * beam, 1.1 * beam, 1);
    }
    if (_ready.visible && time > .3) _ready.visible = false;
    for (final site in _sites) {
      double dist(V3 p) {
        final x = site.anchor.x - p.x, z = site.anchor.z - p.z;
        return math.sqrt(x * x + z * z) - site.radius;
      }

      var d = dist(eye);
      if (prepare != null) d = math.min(d, dist(prepare));
      final level = landmarkLevel(d, site.reach, site.wanted);
      if (site.ground == 'land' && !site.grounded && d < 2400) {
        final h = _height(site.anchor.x, site.anchor.z);
        if (h != null) {
          site.grounded = true;
          site.anchor = V3(site.anchor.x, h, site.anchor.z);
          // Rebuild absolute collision heights if terrain arrived late.
          if (site.active case final node?) {
            site.move(node, origin);
          }
          if (site.wanted == 0) {
            site.visible = null;
            site.wanted = null;
          }
        }
      }
      if (_origin != origin && site.active != null) {
        site.move(site.active!, origin);
      }
      if (site.beacon case final beam?) {
        beam.localTransform = vm.Matrix4.translationValues(0, 32.1, 0)
          ..rotateY(time * .85);
      }
      if (level == site.wanted) {
        // Driving on keeps the order right. Turning round on the bridge puts
        // the near ropes behind the far ones: do it again from here.
        final back = site.seenFrom - eye;
        final turned = back.length > 80 && looking.dot(back.unit) > .5;
        site.turned = turned ? site.turned + passed : 0;
        if (site.turned > 1 && level != null && level == site.visible) {
          site.turned = 0;
          unawaited(_request(site, level, ++site.generation));
        }
        continue;
      }
      site.wanted = level;
      final ticket = ++site.generation;
      if (level == null) {
        _drop(site);
      } else if (level != site.visible) {
        unawaited(_request(site, level, ticket));
      }
    }
    _origin = origin;
  }

  void _drop(_Site site) {
    if (site.active case final node?) {
      _blocks.drop(node);
      _root.remove(node);
      site.active = null;
      site.beacon = null;
      site.visible = null;
    }
  }

  Future<void> _request(_Site site, int level, int ticket) async {
    bool keep() => site.generation == ticket;
    try {
      final bytes = await rootBundle.load('$_dir/${site.name}$level.bin');
      if (!keep()) return;
      final node = Node(name: site.name);
      final blocks = <Block>[];
      final eye = site.seenFrom = _eye;
      await _work.finish(
        _decode(site, level, node, blocks, bytes, eye),
        keep: keep,
      );
      if (!keep()) return;
      _drop(site);
      if (node.children.isEmpty) return;
      if (site.name == 'pigeon' && level <= 1) {
        final beam =
            Node(name: 'pigeon_beacon', mesh: Mesh(_beaconGeo, _beaconMat))
              ..shadowCastingMode = ShadowCastingMode.off
              ..localTransform = vm.Matrix4.translationValues(0, 32.1, 0);
        node.add(beam);
        site.beacon = beam;
      }
      if (site.name == 'mcway' && level <= 1 && _fallMat != null) {
        node.add(
          Node(name: 'mcway_fall', mesh: Mesh(_fallGeo, _fallMat!))
            ..shadowCastingMode = ShadowCastingMode.off
            ..localTransform = vm.Matrix4.rotationY(-site.turn),
        );
      }
      site.move(node, _origin!);
      _root.add(node);
      site.active = node;
      site.visible = level;
      for (final block in blocks) {
        _blocks.add(node, block);
      }
    } catch (e) {
      debugPrint('Landmark ${site.name} level $level failed: $e');
      if (keep()) site.wanted = site.visible;
    }
  }

  Iterable<void> _decode(
    _Site site,
    int level,
    Node node,
    List<Block> blocks,
    ByteData data,
    V3 eye,
  ) sync* {
    const le = Endian.little;
    var cursor = 0;
    int u8() => data.getUint8(cursor++);
    int u16() {
      cursor += 2;
      return data.getUint16(cursor - 2, le);
    }

    int u32() {
      cursor += 4;
      return data.getUint32(cursor - 4, le);
    }

    double f32() {
      cursor += 4;
      return data.getFloat32(cursor - 4, le);
    }

    if (u32() != 0x31304d4c) throw const FormatException('Expected LM01');
    final x0 = f32(),
        y0 = f32(),
        z0 = f32(),
        dx = f32(),
        dy = f32(),
        dz = f32();
    final stream = LandmarkBlocks(data);
    var remaining = data.getUint32(32, le);
    for (final block in stream.read(
      site.worldPoint,
      gate: site.gate,
      clearance: _clearance,
      features: _features,
    )) {
      blocks.add(block);
      if (blocks.length % 32 == 0) yield null;
    }
    final excluded = <Block>[];
    if (!site.fit(_clearance, blocks, omitted: excluded)) return;
    cursor = stream.cursor;
    final thin = <Bar>[], thinPaint = <int>[];
    while (remaining > 0) {
      final n = u16(), faces = u16();
      if (faces == 0 || faces > 1536 || faces > remaining) {
        throw const FormatException('Invalid mesh batch');
      }
      final points = <V3>[];
      final omitted = <bool>[];
      for (var i = 0; i < n; i++) {
        final x = x0 + dx * u16(), y = y0 + dy * u16(), z = z0 + dz * u16();
        points.add(site.point(x, y, z));
        if (site.gate != null) omitted.add(stream.omitted(x, z));
        if (i % 384 == 383) yield null;
      }
      final corners = Uint16List(faces * 4), paints = Uint8List(faces);
      for (var i = 0; i < faces; i++) {
        for (var k = 0; k < 4; k++) {
          corners[i * 4 + k] = u16();
        }
        paints[i] = u8();
      }
      final bars = Bars.find(points, corners, level: level);
      yield null;
      // A few posts are not worth one more thing to draw.
      final fine = bars.all.length >= 8;
      final done = <Bar>{};
      final pos = Float32List(faces * 12), nor = Float32List(faces * 12);
      final uv = Float32List(faces * 8);
      final inward = fine ? Float32List(faces * 16) : null;
      final indices = Uint32List(faces * 6);
      int used = 0, vertex = 0;
      for (var i = 0; i < faces; i++) {
        final a = corners[i * 4], b = corners[i * 4 + 1];
        final c = corners[i * 4 + 2], d = corners[i * 4 + 3];
        final paint = paints[i];
        if (omitted.isNotEmpty &&
            omitted[a] &&
            omitted[b] &&
            omitted[c] &&
            omitted[d]) {
          continue;
        }
        if (excluded.isNotEmpty) {
          final centre =
              (points[a] + points[b] + points[c] + points[d]) * .25 +
              site.anchor;
          if (excluded.any(
            (b) =>
                b.near(centre.x, centre.z, .25) &&
                centre.y >= b.low - .4 &&
                centre.y <= b.high + 1,
          )) {
            continue;
          }
        }
        final normal = (points[b] - points[a])
            .cross(points[c] - points[a])
            .unit;
        final u = (paint % 8) / 8, v = (paint ~/ 8) / 12;
        final bar = fine ? bars.of(i) : null;
        if (bar != null && !bar.collar && done.add(bar)) {
          thin.add(bar);
          thinPaint.add(paint);
        }
        void put(int j, double s, double t) {
          final p = points[j], k = vertex * 3;
          pos[k] = p.x;
          pos[k + 1] = p.y;
          pos[k + 2] = p.z;
          nor[k] = normal.x;
          nor[k + 1] = normal.y;
          nor[k + 2] = normal.z;
          uv[vertex * 2] = u + s / 1024;
          uv[vertex * 2 + 1] = v + t / 1536;
          if (bar != null) {
            final to = bars.middle(bar, j) - p;
            inward!.setAll(vertex * 4, [
              to.x,
              to.y,
              to.z,
              bar.flat ? -bar.wide : bar.wide,
            ]);
          }
          vertex++;
        }

        final first = vertex;
        put(a, 9, 119);
        put(b, 119, 119);
        put(c, 119, 9);
        indices[used++] = first;
        indices[used++] = first + 1;
        indices[used++] = first + 2;
        if (c != d) {
          put(d, 9, 9);
          indices[used++] = first;
          indices[used++] = first + 2;
          indices[used++] = first + 3;
        }
        if (i % 256 == 255) yield null;
      }
      if (used == 0) {
        remaining -= faces;
        continue;
      }
      final geometry = MeshGeometry.fromArrays(
        positions: Float32List.sublistView(pos, 0, vertex * 3),
        normals: Float32List.sublistView(nor, 0, vertex * 3),
        texCoords: Float32List.sublistView(uv, 0, vertex * 2),
        tangents: inward == null
            ? null
            : Float32List.sublistView(inward, 0, vertex * 4),
        indices: Uint32List.sublistView(indices, 0, used),
        retainCpuData: false,
      );
      node.add(Node(mesh: Mesh(geometry, _material))..shadowStatic = true);
      remaining -= faces;
      yield null;
    }
    // One mesh after another, the farthest strips first.
    final order = Strips.farthestFirst([
      for (final bar in thin) bar.middle,
    ], eye - site.anchor);
    yield null;
    const most = 6000;
    for (var from = 0; from < order.length; from += most) {
      final to = math.min(from + most, order.length);
      final strips = Strips(capacity: to - from);
      for (var i = from; i < to; i++) {
        final bar = thin[order[i]], paint = thinPaint[order[i]];
        strips.add(
          bar.a,
          bar.b,
          round: bar.round,
          u: (paint % 8 + .5) / 8,
          v: (paint ~/ 8 + .5) / 12,
        );
        if (i % 1024 == 1023) yield null;
      }
      node.add(
        strips.node('${site.name} cables', _strips)..renderOrder = from / most,
      );
      yield null;
    }
    if (cursor != data.lengthInBytes) {
      throw const FormatException('Trailing mesh data');
    }
  }
}
