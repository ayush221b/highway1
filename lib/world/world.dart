import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../core/beaches.dart';
import '../core/contracts.dart';
import '../core/sea.dart';
import '../core/drive_surface.dart';
import '../core/features.dart';
import '../core/road_bed.dart';
import '../core/road_line.dart';
import '../core/ribbon_data.dart';
import 'fetch.dart';
import 'ground_tile.dart';
import 'growth.dart';
import 'patches.dart';
import 'ponds.dart';
import 'road_ribbon.dart';
import 'regions.dart';
import 'roadside/tunnel.dart' show tunnelCeiling;
import 'slant.dart';
import 'tree_models.dart';
import 'work_queue.dart';

/// Extra scenery for a stretch of road, built in small steps.
typedef BuildScenery = Iterable<void> Function(
  RoadLine road,
  double s0,
  double s1,
  V3 origin,
  Node into,
);

class _Section {
  _Section(this.node, this.origin, this.road, this.s0);
  final Node node;
  final V3 origin;
  final RoadLine road;
  final double s0;
  bool dropped = false, paved = false;

  /// Kerb and sidewalk mesh, rebuilt when town street crossing gaps arrive.
  Node? walk;

  /// Rails, signs, bridges and tunnels, only while close enough to see.
  Node? dress;

  /// The dress is complete, not just started.
  bool dressed = false;
}

/// Everything you drive through, loaded around the car and dropped behind it.
class World implements OpenGround, WaterBody {
  World._(this.scene, this.files, this.south, this.norths, this.kit);

  static Future<World> load(Scene scene, {String base = 'route/'}) async {
    final files = RouteFiles(base);
    final about = await files.json('road.json');
    final data = await files.bytes('road.bin');
    final south = RoadLine.parse(
      data.buffer.asByteData(data.offsetInBytes),
      about,
    );
    final other = await files.tryBytes('north.bin');
    final norths = other == null
        ? const <RoadLine>[]
        : RoadLine.parseNorth(
            other.buffer.asByteData(other.offsetInBytes),
            about,
          );
    RoadLine.join(south, norths);
    final w = World._(scene, files, south, norths, await GroundKit.load());
    // Only ask for tiles that were built.
    final index = await files.tryBytes('index.json');
    if (index != null) {
      final known = jsonDecode(utf8.decode(index)) as Map<String, dynamic>;
      Set<int> keys(Object? v) => {
        for (final name in v is Map ? v.keys : v as List)
          tileKey(
            int.parse((name as String).split('_')[0]),
            int.parse(name.split('_')[1]),
          ),
      };
      w
        .._nearThere = keys(known['near'])
        .._farThere = keys(known['far']);
      if (known['near'] case final Map<String, dynamic> near) {
        near.forEach((name, v) {
          if (v case {'tidal': true}) w._tidal.add(name);
          if (v case {'ponds': final num n} when n > 0) w._pondsThere.add(name);
          if (v case {'st': final Object s} when s != false && s != 0) {
            w._stThere.add(name);
          }
        });
      }
    }
    if (await files.tryBytes('beaches.json') case final file?) {
      w.beaches = Beaches.fromJson(jsonDecode(utf8.decode(file)) as List);
    }
    w._hasTownData = (await files.tryBytes('towns.json')) != null;
    await w._prepare();
    return w;
  }

  final Scene scene;
  final RouteFiles files;
  final RoadLine south;
  final List<RoadLine> norths;
  final GroundKit kit;
  Beaches beaches = Beaches.none();
  final work = WorkQueue();
  final root = Node();

  late final FmatMaterial openSea,
      pavement,
      concrete,
      sidewalk,
      plants,
      pond,
      landSolid,
      sunbeam;
  late final Texture2D asphaltCol, asphaltNor;
  late final PatchField patches;
  late final Growth growth;
  late final GroundLoader loader;
  late final DriveSurface surface = DriveSurface([south, ...norths], this);
  BuildScenery? scenery;
  void Function(Node)? onUndress;

  /// Whether a stretch holds something seen from far off, such as a bridge.
  bool Function(RoadLine road, double s0, double s1)? landmark;

  /// Builds what stands on one near tile, such as houses.
  Iterable<void> Function(GroundTile tile, V3 origin, Node into)? settle;
  final _settled = <GroundTile, Node>{};
  Iterable<Node> get houses => _settled.values;

  /// Tiles whose houses are still being built.
  final _unsettled = <GroundTile>{};

  /// Called when a tile that was settled has gone.
  void Function(GroundTile tile)? unsettle;

  /// Optional hooks for streamed town streets (`.st` / `.bl`).
  void Function(GroundTile tile, bool urgent)? onStreetTile;
  void Function(GroundTile tile)? onDropStreetTile;
  void Function(V3 origin)? onRecentre;

  /// Cross-street openings where Highway 1's sidewalk curb is cut open.
  bool Function(double s, int side, RoadLine road)? walkGap;

  /// True when (x, z) lies on a paved side street or sidewalk (keeps plants off).
  bool Function(double x, double z)? onSideStreet;

  /// Bored lengths of road, each as start and end distances on its own line.
  List<(RoadLine, RoadRange)> tunnels = const [];

  final _near = <int, GroundTile>{}, _far = <int, GroundTile>{};
  final _absent = <int>{}, _asked = <int>{};
  Set<int>? _nearThere, _farThere;
  final _tidal = <String>{};
  final _pondsThere = <String>{};
  final _stThere = <String>{};
  bool _hasTownData = false;
  final _ponds = <GroundTile, Node>{};
  final _sections = <int, _Section>{};
  var _loading = 0;

  /// Grow plants here instead of around the camera, ahead of a cut.
  V3? lushAt;

  /// Second place prepared in the background ahead of a distant film cut.
  V3? prepare;
  V3? _preparedAt;
  double? _prepareS;
  double prepareNearReach = 1050, prepareFarReach = 12000;
  bool gentleStreaming = false;
  double _lastSecondaryTime = -1;
  double _now = 0;

  /// Where the drawn scene is centred. Moves with the car so that 32-bit
  /// positions stay exact.
  V3 origin = V3.zero;
  double nearReach = 2300, farReach = 19000, sectionReach = 1900;
  double dressReach = 850;
  static const sectionLength = RoadSection.length;

  int get pending =>
      _loading + work.length + (growth.library.forest.filling ? 12 : 0);

  /// Grows with every step of building and every file that arrives.
  int get built => work.steps + _arrived;
  int _arrived = 0;

  /// Whether the pavement at [s] on the south line has been drawn.
  bool hasRoad(double s) =>
      _sections[(s / sectionLength).floor()]?.paved ?? false;

  /// Whether everything beside the car is finished: its stretch of road with
  /// the tunnel or bridge it may be in, a little of the way ahead, and the
  /// houses around it. Building slows to a trickle once the cover lifts, so
  /// whatever is missing then stays missing in plain sight.
  bool finishedAround(double s, V3 at) {
    if (scenery != null) {
      final last = ((s + 450) / sectionLength).floor();
      for (var k = ((s - 60) / sectionLength).floor(); k <= last; k++) {
        final section = _sections[k];
        if (section != null && !section.dressed) return false;
      }
    }
    return !_unsettled.any((t) => _inReach(at, t.x0, t.z0, t.size, 150));
  }

  int get tileCount => _near.length + _far.length;

  /// How high the sun stands: the sine of its angle, below 0 at night.
  double sunHeight = .5;

  /// Whether redwood groves get the trees, the floor and the road of High.
  bool get fine => growth.fine;
  set fine(bool value) {
    if (value == growth.fine) return;
    final forest = growth.library.forest;
    if (value && !forest.ready) {
      unawaited(forest.fill());
      return;
    }
    growth.fine = value;
    if (value) {
      pavement.parameters.setTextureSource('floor_col', forest.floor);
    }
    pavement.parameters.setFloat('fine', value ? 1 : 0);
    for (final t in _near.values) {
      if (t.ready) _floor(t);
    }
  }

  void _floor(GroundTile t) {
    t.ground.parameters.setFloat('fine', fine ? 1 : 0);
    if (fine) {
      t.ground.parameters.setTextureSource(
        'floor_col',
        growth.library.forest.floor,
      );
    }
  }

  double _wet = 0;

  /// 0 dry .. 1 standing water, on everything outdoors.
  set wetness(double v) {
    if ((v - _wet).abs() < .004 && (v > 0 || _wet == 0)) return;
    _wet = v;
    for (final m in [pavement, concrete, sidewalk]) {
      m.parameters.setFloat('wetness', v);
    }
    for (final t in _near.values.followedBy(_far.values)) {
      if (t.ready) t.ground.parameters.setFloat('wetness', v);
    }
  }

  Future<void> _prepare() async {
    scene.add(root);
    const dir = 'assets/materials';
    final m = await Future.wait([
      loadFmatMaterial('$dir/water.fmat'),
      loadFmatMaterial('$dir/pavement.fmat'),
      loadFmatMaterial('$dir/concrete.fmat'),
      loadFmatMaterial('$dir/plant.fmat'),
      loadFmatMaterial('$dir/concrete.fmat'),
      loadFmatMaterial('$dir/pond.fmat'),
      loadFmatMaterial('$dir/bark.fmat'),
      loadFmatMaterial('$dir/sunbeam.fmat'),
    ]);
    Future<Texture2D> t(
      String f, {
      bool data = false,
      TextureSampling s = const TextureSampling(),
    }) => Texture2D.fromAsset(
      f,
      content: data ? TextureContent.data : TextureContent.color,
      sampling: s,
    );
    final tex = await Future.wait([
      t('assets/world/ground/asphalt_col.jpg'), //
      t('assets/world/ground/asphalt_nor.jpg', data: true),
      t('assets/world/ground/concrete_col.jpg'),
      t('assets/world/ground/concrete_nor.jpg', data: true),
      t(
        'assets/world/plants.png',
        s: const TextureSampling(maxMipmapLevels: 7),
      ),
    ]);
    tex.take(4).forEach(Slant.add);
    openSea = m[0]
      ..parameters.setTextureSource('waves', kit.waves)
      ..parameters.setVec4('tile', vm.Vector4(0, 0, 1024, 0));
    asphaltCol = tex[0];
    asphaltNor = tex[1];
    pavement = m[1]
      ..parameters.setTextureSource('asphalt_col', tex[0])
      ..parameters.setTextureSource('asphalt_nor', tex[1]);
    concrete = m[2]
      ..parameters.setTextureSource('concrete_col', tex[2])
      ..parameters.setTextureSource('concrete_nor', tex[3]);
    plants = m[3]..parameters.setTextureSource('atlas', tex[4]);
    pond = m[5]..parameters.setTextureSource('waves', kit.waves);
    landSolid = m[6];
    sunbeam = m[7];
    sidewalk = m[4]
      ..parameters.setFloat('tone', .15)
      ..parameters.setTextureSource('concrete_col', tex[2])
      ..parameters.setTextureSource('concrete_nor', tex[3]);
    patches = PatchField(root, openSea);
    growth = Growth(
      root,
      plants,
      work,
      tileAt,
      clearOf,
      library: await TreeLibrary.load(tex[4]),
      solidMaterial: landSolid,
      sunbeamMaterial: sunbeam,
    );
    loader = GroundLoader(files, kit, work, RoadBed([south, ...norths]).grade);
  }

  /// For measuring the ground without its close texture.
  void groundDetail(double value) {
    for (final t in _near.values) {
      if (t.ready) t.ground.parameters.setFloat('detail', value);
    }
  }

  GroundTile? tileAt(double x, double z) =>
      _near[tileKey((x / 1024).floor(), (z / 1024).floor())];

  /// A missing tile is different from one still on its way.
  bool groundMissing(V3 at) {
    final key = tileKey((at.x / 1024).floor(), (at.z / 1024).floor());
    return _nearThere?.contains(key) == false || _absent.contains(key * 2 + 1);
  }

  double? _hint;

  /// Metres from the pavement edge, for keeping plants off the road.
  double clearOf(double x, double z) {
    if (onSideStreet?.call(x, z) ?? false) return 0;
    var least = beaches.clearOf(x, z);
    for (final r in [south, ...norths]) {
      if (!r.passesNear(x, z)) continue;
      final s = r.project(x, z), p = r.at(s), pave = Pavement.of(p);
      final off =
          (x - p.position.x) * p.right.x + (z - p.position.z) * p.right.z;
      final far = math.sqrt(
        math.pow(x - p.position.x, 2) + math.pow(z - p.position.z, 2),
      );
      if (p.kind == RoadKind.tunnel) {
        final groundY = height(x, z);
        if (groundY == null || groundY > p.position.y + 9) continue;
      }
      final edge = far - (off < 0 ? -pave.left : pave.right);
      // Nothing grows through a sidewalk.
      least = math.min(least, edge - (p.isStreet ? 3 : 0));
    }
    return least;
  }

  @override
  double? height(double x, double z) {
    final t = tileAt(x, z);
    return t == null || !t.ready ? null : t.height(x, z);
  }

  @override
  V3 normal(double x, double z) {
    final t = tileAt(x, z);
    return t == null || !t.ready ? const V3(0, 1, 0) : t.normal(x, z);
  }

  @override
  SurfaceKind kind(double x, double z) {
    final t = tileAt(x, z);
    if (t == null || !t.ready) return SurfaceKind.grass;
    return switch (t.classAt(x, z)) {
      // The shallows are firm sand. Mud, rock and weed lie further out.
      0 => t.height(x, z) > -1.6 ? SurfaceKind.wetSand : SurfaceKind.water,
      7 => SurfaceKind.water,
      1 => switch (t.height(x, z)) {
        < .75 when t.hasSea => SurfaceKind.wetSand,
        < 6 => SurfaceKind.sand,
        _ => SurfaceKind.dirt,
      },
      2 => SurfaceKind.rock,
      6 => SurfaceKind.asphalt,
      _ => SurfaceKind.grass,
    };
  }

  @override
  double? waterAt(double x, double z) {
    final t = tileAt(x, z);
    if (t == null || !t.ready) return null;
    if (t.still case final file?) {
      final y = stillWaterAt(file, t.step, t.base, x - t.x0, z - t.z0);
      if (y != null) return y;
    }
    if (!t.hasSea) return null;
    return Sea.height(x, z, _now, t.shut(x, z), tidal: t.tidal);
  }

  /// Low bare ground within a hundred metres of the surf.
  bool openSand(double x, double z) {
    final t = tileAt(x, z);
    if (t == null || !t.hasSea || t.tidal || t.classAt(x, z) > 1) return false;
    if (t.height(x, z) > 5) return false;
    for (final d in const [22.0, 55.0, 95.0]) {
      for (var k = 0; k < 8; k++) {
        final a = k * math.pi / 4;
        final px = x + d * math.cos(a), pz = z + d * math.sin(a);
        if (tileAt(px, pz)?.classAt(px, pz) == 0) return true;
      }
    }
    return false;
  }

  /// Whether the sea or still water covers this place, however shallow.
  bool isWater(double x, double z) => switch (tileAt(x, z)) {
    final t? when t.ready => const {0, 7}.contains(t.classAt(x, z)),
    _ => false,
  };

  /// Moves the drawn centre to [at] and everything with it.
  void centreOn(V3 at) {
    origin = V3(
      (at.x / 1024).round() * 1024.0,
      0,
      (at.z / 1024).round() * 1024.0,
    );
    for (final t in _near.values.followedBy(_far.values)) {
      if (t.ready) _place(t);
    }
    openSea.parameters.setVec4('frame', _frame);
    patches.recentre(origin);
    growth.recentre(origin);
    _settled.forEach((t, n) => n.position = _spot(t));
    _ponds.forEach((t, n) => n.position = _spot(t));
    onRecentre?.call(origin);
    for (final s in _sections.values) {
      s.node.position = vm.Vector3(
        s.origin.x - origin.x,
        s.origin.y,
        s.origin.z - origin.z,
      );
    }
  }

  vm.Vector4 get _frame {
    double wrap(double v) => v - (v / 32768).round() * 32768;
    return vm.Vector4(wrap(origin.x), wrap(origin.z), 0, 0);
  }

  void _bore(GroundTile t) {
    for (final (road, tunnel) in tunnels) {
      final a = tunnel.start, b = tunnel.end;
      final offset = tunnel is RoadTunnel ? tunnel.centreOffset : 0.0;
      V3 centre(double s) {
        final p = road.at(s);
        return p.position + p.right * offset;
      }

      // The short, straight MacArthur Tunnel can have both portals in one
      // tile. Use one continuous cut across the width of both carriageways.
      final cuts = offset == 0
          ? [(a - 10, a + 60), (b - 60, b + 10)]
          : [(a - 10, b + 10)];
      for (final (from, to) in cuts) {
        final p = centre(from), q = centre(to);
        if (math.max(p.x, q.x) < t.x0 - 60 ||
            math.min(p.x, q.x) > t.x0 + t.size + 60) {
          continue;
        }
        if (math.max(p.z, q.z) < t.z0 - 60 ||
            math.min(p.z, q.z) > t.z0 + t.size + 60) {
          continue;
        }
        final pave = Pavement.of(road.at((a + b) / 2));
        t.holes.add((
          p,
          q,
          math.max(-pave.left, pave.right) + offset.abs() + 1.6,
          math.max(7.4, tunnelCeiling(tunnel, road) + .8),
        ));
      }
    }
  }

  void _place(GroundTile t) {
    t.place(origin);
    if (_wet > 0) t.ground.parameters.setFloat('wetness', _wet);
    if (fine) _floor(t);
    t.water?.parameters.setVec4('frame', _frame);
  }

  /// Call every frame with the camera's place. [budget] is how long, in
  /// milliseconds, building may take.
  void update(V3 eye, double time, {double budget = 2.5}) {
    if ((eye.x - origin.x).abs() > 3000 || (eye.z - origin.z).abs() > 3000) {
      centreOn(eye);
    }
    _eye = eye;
    _now = time;
    final prep = prepare;
    if (prep == null) {
      if (_preparedAt != null) {
        _preparedAt = null;
        _prepareS = null;
        _searched = null;
      }
    } else if (_preparedAt == null || (prep - _preparedAt!).length > 24) {
      _preparedAt = prep;
      _prepareS = south.project(prep.x, prep.z);
      _searched = null;
    }
    _request(eye);
    _drop(eye);
    patches.update(eye, origin, _near, _far, _seaward);
    growth.follow(lushAt ?? eye, prepare: prep);
    _hint = south.project(eye.x, eye.z, hint: _hint);
    _buildRoad(south, 0, [_hint!, ?_prepareS]);
    for (var i = 0; i < norths.length; i++) {
      final r = norths[i];
      final stations = <double>[];
      final at = r.project(eye.x, eye.z, hint: _northHints[i]);
      final p = r.at(at).position;
      final far = math.max((p.x - eye.x).abs(), (p.z - eye.z).abs());
      _northHints[i] = far < 400 ? at : null;
      if (far < sectionReach) stations.add(at);
      if (prep != null) {
        final pat = r.project(prep.x, prep.z);
        final pp = r.at(pat).position;
        final pfar = math.max((pp.x - prep.x).abs(), (pp.z - prep.z).abs());
        if (pfar < sectionReach) stations.add(pat);
      }
      if (stations.isNotEmpty) {
        _buildRoad(r, i + 1, stations);
      } else {
        _clearRoad(i + 1);
      }
    }
    openSea.parameters.setFloat('time', time);
    pond.parameters.setFloat('time', time);
    plants.parameters.setFloat('time', time);
    landSolid.parameters.setFloat('time', time);
    pavement.parameters.setFloat(
      'grove',
      RegionSample.at(eye.x, eye.z, eye.y).redwoodCanyon,
    );
    growth.tick(eye, time, sunHeight: sunHeight, prepare: prep);
    for (final t in _near.values) {
      if (t.ready) t.water?.parameters.setFloat('time', time);
    }
    work.run(budget);
  }

  bool _seaward(double x, double z) {
    // Open water lies west of the road at the same latitude.
    final s = south.project(x, z);
    return x < south.at(s).position.x;
  }

  V3 _eye = V3.zero;
  V3? _searched;

  static bool _inReach(V3 at, double x0, double z0, double size, double reach) {
    final dx = math.max(0.0, math.max(x0 - at.x, at.x - x0 - size));
    final dz = math.max(0.0, math.max(z0 - at.z, at.z - z0 - size));
    return dx * dx + dz * dz < reach * reach;
  }

  void _request(V3 eye) {
    final prep = prepare;
    if (_loading >= 5) return;
    final last = _searched;
    if (last != null && (last - eye).length < 12) return;
    final want = <(double, bool, int, int, bool)>[];
    final seen = <int>{};
    void ring(
      V3 center,
      bool near,
      double size,
      double reach,
      double bias,
      bool secondary,
    ) {
      final cx = (center.x / size).floor(),
          cz = (center.z / size).floor(),
          n = (reach / size).ceil();
      for (var j = cz - n; j <= cz + n; j++) {
        for (var i = cx - n; i <= cx + n; i++) {
          final key = tileKey(i, j) * 2 + (near ? 1 : 0);
          if (_asked.contains(key) || _absent.contains(key) || !seen.add(key)) {
            continue;
          }
          final there = near ? _nearThere : _farThere;
          if (there != null && !there.contains(tileKey(i, j))) continue;
          final dx = math.max(
            0.0,
            math.max(i * size - center.x, center.x - (i + 1) * size),
          );
          final dz = math.max(
            0.0,
            math.max(j * size - center.z, center.z - (j + 1) * size),
          );
          final d = math.sqrt(dx * dx + dz * dz);
          if (d < reach) {
            // Core tile under a prepared place loads right after the immediate
            // ground around eye so short shots finish planting before the cut.
            final p = secondary && near && d < 400
                ? 750.0 + d
                : bias + (near ? d : d * .35 + 60);
            want.add((p, near, i, j, secondary));
          }
        }
      }
    }

    ring(eye, true, 1024, nearReach, 0, false);
    ring(eye, false, 8192, farReach, 0, false);
    if (prep != null) {
      ring(
        prep,
        true,
        1024,
        math.min(nearReach, prepareNearReach),
        50000,
        true,
      );
      ring(prep, false, 8192, math.min(farReach, prepareFarReach), 50000, true);
    }
    if (want.isEmpty) {
      _searched = eye;
      return;
    }
    want.sort((a, b) => a.$1.compareTo(b.$1));
    final eyeReady = tileAt(eye.x, eye.z)?.ready ?? false;
    var started = 0;
    for (final (_, near, i, j, secondary) in want) {
      if (secondary || (gentleStreaming && eyeReady)) {
        // At most 1 background tile in flight, spaced >= 140 ms apart,
        // so texture decode/upload never stacks into a slow frame.
        if (_loading >= 1 || (_now - _lastSecondaryTime) < .14) break;
        _lastSecondaryTime = _now;
      } else if (_loading >= 5) {
        break;
      }
      _load(near, i, j);
      started++;
    }
    if (started == want.length) _searched = eye;
  }

  Future<void> _load(bool near, int i, int j) async {
    final key = tileKey(i, j) * 2 + (near ? 1 : 0);
    _asked.add(key);
    _loading++;
    try {
      // Requests can finish long after a teleport. Stop shaping and uploading
      // their tiles as soon as they fall outside the retention radius.
      final size = near ? 1024.0 : 8192.0;
      final reach = near ? nearReach + 900 : farReach + 5000;
      final x0 = i * size, z0 = j * size;
      final wish = Wish(() {
        if (_inReach(_eye, x0, z0, size, reach)) return true;
        final prep = prepare;
        return prep != null && _inReach(prep, x0, z0, size, reach);
      });
      bool wanted() => wish();

      final t = near
          ? await loader.near(
              i,
              j,
              wanted,
              hasSt: _hasTownData || _stThere.contains('${i}_$j'),
            )
          : await loader.far(i, j, wanted);
      if (!wanted() || (t == null && !wish.reallyMissing)) {
        t?.release();
        _searched = null; // Ask again if it is wanted now.
        return;
      }
      if (t == null) {
        _absent.add(key);
        return;
      }
      try {
        t.tidal = _tidal.contains('${i}_$j');
        _bore(t);
        _place(t);
      } catch (_) {
        t.release();
        rethrow;
      }
      patches.invalidate();
      (near ? _near : _far)[tileKey(i, j)] = t;
      if (near) {
        final prep = prepare;
        final forPrepare =
            prep != null && _inReach(prep, t.x0, t.z0, t.size, 200);
        // Queue street geometry first so vegetation and houses see lane
        // footprints even when they are built on the first loaded frame.
        if (t.streets != null) onStreetTile?.call(t, forPrepare);
        growth.addTile(t, urgent: forPrepare);
        if (_pondsThere.contains('${i}_$j')) unawaited(_fill(t));
        final build = settle;
        if (build != null && t.buildings != null) {
          final node = _settled[t] = Node()..position = _spot(t);
          root.add(node);
          _unsettled.add(t);
          work.add(
            WorkQueue.reporting(
              build(t, V3(t.x0, 0, t.z0), node),
              () => _unsettled.remove(t),
            ),
            keep: () => _settled.containsKey(t),
          );
        }
      }
    } catch (e) {
      // Memory pressure or a dropped connection: leave a gap in the queue and
      // ask again shortly. The distant ground shows meanwhile.
      debugPrint('Tile $i,$j did not load: $e');
      await Future<void>.delayed(const Duration(seconds: 2));
      _searched = null;
    } finally {
      _asked.remove(key);
      _loading--;
      _arrived++;
      if ((near ? _near : _far).containsKey(tileKey(i, j))) _asked.add(key);
    }
  }

  void _drop(V3 eye) {
    final prep = prepare;
    void sweep(Map<int, GroundTile> from, bool near, double reach) {
      from.removeWhere((k, t) {
        if (_inReach(eye, t.x0, t.z0, t.size, reach)) return false;
        if (prep != null && _inReach(prep, t.x0, t.z0, t.size, reach)) {
          return false;
        }
        _asked.remove(tileKey(t.ix, t.iz) * 2 + (near ? 1 : 0));
        if (near) growth.removeTile(t);
        _unsettled.remove(t);
        if (_settled.remove(t) case final n?) {
          root.remove(n);
          unsettle?.call(t);
        }
        if (near && t.streets != null) onDropStreetTile?.call(t);
        if (_ponds.remove(t) case final n?) root.remove(n);
        patches.invalidate();
        _retired.add((t, 4));
        return true;
      });
    }

    sweep(_near, true, nearReach + 900);
    sweep(_far, false, farReach + 5000);
    // Free textures a few frames later, once nothing drawn still uses them.
    for (var i = _retired.length - 1; i >= 0; i--) {
      final (t, n) = _retired[i];
      if (n == 0) {
        t.release();
        _retired.removeAt(i);
      } else {
        _retired[i] = (t, n - 1);
      }
    }
  }

  /// Lays still water over the ponds and sloughs of a tile.
  Future<void> _fill(GroundTile t) async {
    final Uint8List? file;
    try {
      file = await files.tryBytes('n/${t.ix}_${t.iz}.w');
    } catch (e) {
      debugPrint('Still water of ${t.ix},${t.iz} did not load: $e');
      return;
    }
    // The car may have left while it was loading.
    if (file == null || !identical(_near[tileKey(t.ix, t.iz)], t)) return;
    t.still = file;
    final surface = pondSurface(file, t.step, t.base);
    if (surface == null) return;
    root.add(
      _ponds[t] = Node(mesh: Mesh(surface, pond))
        ..shadowCastingMode = ShadowCastingMode.off
        ..position = _spot(t),
    );
  }

  vm.Vector3 _spot(GroundTile t) =>
      vm.Vector3(t.x0 - origin.x, 0, t.z0 - origin.z);

  final _retired = <(GroundTile, int)>[];

  final _built = <int, List<(int, int)>>{};
  final _dressedAt = <int, List<double>>{};
  late final _northHints = List<double?>.filled(norths.length, null);

  void _clearRoad(int line, [List<(int, int)> keep = const []]) {
    if (keep.isEmpty && _built.remove(line) == null) return;
    _sections.removeWhere((k, v) {
      if (k ~/ 100000 != line) return false;
      final i = k % 100000;
      for (final (first, last) in keep) {
        if (i >= first - 1 && i <= last + 1) return false;
      }
      surface.sections.remove((v.road, i));
      if (v.dress case final had?) onUndress?.call(had);
      v.dropped = true;
      root.remove(v.node);
      return true;
    });
  }

  static bool _sameRanges(List<(int, int)>? a, List<(int, int)> b) {
    if (a == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _moved(List<double>? prev, List<double> now) {
    if (prev == null || prev.length != now.length) return true;
    for (var i = 0; i < prev.length; i++) {
      if ((prev[i] - now[i]).abs() > 40) return true;
    }
    return false;
  }

  void _buildRoad(RoadLine road, int line, List<double> stations) {
    final maxSection = ((road.length - 1) / sectionLength).floor();
    final ranges = [
      for (final s in stations)
        (
          math.max(0, ((s - sectionReach) / sectionLength).floor()),
          math.min(maxSection, ((s + sectionReach) / sectionLength).floor()),
        ),
    ];
    if (_moved(_dressedAt[line], stations)) {
      _dressedAt[line] = List<double>.of(stations);
      _dress(road, line, stations);
    }
    if (_sameRanges(_built[line], ranges)) return;
    _clearRoad(line, ranges);
    _built[line] = ranges;
    for (var idx = 0; idx < stations.length; idx++) {
      final s = stations[idx];
      final (first, last) = ranges[idx];
      final primary = idx == 0;
      final at = (s / sectionLength).floor();
      for (var ring = 0; ring <= last - first + 1; ring++) {
        for (final k in {at + ring, at - ring}) {
          final key = line * 100000 + k;
          if (k < first || k > last || _sections.containsKey(key)) continue;
          final s0 = k * sectionLength;
          final p = road.at(s0 + sectionLength / 2).position;
          final o = V3(p.x.roundToDouble(), 0, p.z.roundToDouble());
          final node = Node()
            ..position = vm.Vector3(o.x - origin.x, 0, o.z - origin.z);
          final section = _sections[key] = _Section(node, o, road, s0);
          _dressedAt.remove(line);
          root.add(node);
          work.add(
            _section(section, road, s0),
            urgent: primary && ring < 3,
            keep: () => !section.dropped,
          );
        }
      }
    }
  }

  Iterable<void> _section(_Section x, RoadLine road, double s0) sync* {
    final s1 = math.min(s0 + sectionLength, road.length);
    final ribbon = roadVertices(road, s0, s1, x.origin);
    surface.sections[(road, (s0 / sectionLength).floor())] = RoadSection(
      ribbon.surface(x.origin, SurfaceKind.asphalt),
    );
    x.node.add(
      Node(mesh: Mesh(ribbonMesh(ribbon), pavement))
        ..shadowCastingMode = ShadowCastingMode.off,
    );
    x.paved = true;
    yield null;
    _placeWalk(x);
  }

  void _placeWalk(_Section x) {
    if (x.walk case final old?) {
      x.node.remove(old);
      x.walk = null;
    }
    final s1 = math.min(x.s0 + sectionLength, x.road.length);
    final walk = walkVertices(
      x.road,
      x.s0,
      s1,
      x.origin,
      walkGap: (s, side) => walkGap?.call(s, side, x.road) ?? false,
    );
    surface.sections[(x.road, (x.s0 / sectionLength).floor())]?.walk = walk
        ?.surface(x.origin, SurfaceKind.concrete);
    if (walk != null) {
      x.node.add(
        x.walk = Node(mesh: Mesh(ribbonMesh(walk), sidewalk))
          ..shadowCastingMode = ShadowCastingMode.off,
      );
    }
  }

  /// Incrementally rebuilds Highway 1 sidewalk meshes after town street
  /// crossing gaps arrive, yielding per section so no frame hitches.
  void rebuildSidewalks(GroundTile tile) {
    // Some sections are dressed before their street tile arrives. Rebuild
    // just those sections against the new lane index, retiring their posts.
    for (final x in _sections.values) {
      final had = x.dress;
      if (had == null ||
          (x.origin.x - tile.x0 - 512).abs() > 610 ||
          (x.origin.z - tile.z0 - 512).abs() > 610) {
        continue;
      }
      _undress(x, had);
      _dressedAt.clear();
    }
    final targets = [
      for (final x in _sections.values)
        if (x.paved && !x.dropped) x,
    ];
    work.add(() sync* {
      for (final x in targets) {
        if (!x.dropped && x.paved) _placeWalk(x);
        yield null;
      }
    }());
  }

  void _undress(_Section section, Node old) {
    onUndress?.call(old);
    section
      ..dress = null
      ..dressed = false;
    section.node.remove(old);
  }

  /// Dresses sections as they come near and strips them once well past.
  void _dress(RoadLine road, int line, List<double> stations) {
    final build = scenery;
    if (build == null) return;
    _sections.forEach((key, x) {
      if (key ~/ 100000 != line) return;
      final s0 = (key % 100000) * sectionLength, s1 = s0 + sectionLength;
      var far = double.infinity;
      for (final s in stations) {
        far = math.min(far, math.max(0.0, math.max(s0 - s, s - s1)));
      }
      final big = landmark?.call(road, s0, s1) ?? false;
      final reach = big ? sectionReach : dressReach;
      final had = x.dress;
      if (had == null && far < reach) {
        final into = x.dress = Node();
        x.node.add(into);
        work.add(
          WorkQueue.reporting(
            build(road, s0, math.min(s1, road.length), x.origin, into),
            () => x.dressed = identical(x.dress, into),
          ),
          keep: () => !x.dropped && identical(x.dress, into),
        );
      } else if (had != null && far > reach + 200) {
        _undress(x, had);
      }
    });
  }
}
