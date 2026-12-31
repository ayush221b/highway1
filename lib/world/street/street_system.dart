/// Orchestrates streamed town streets, crossings, signals, city-style signs,
/// parked cars, cross traffic, Muni trams, LOD distance switching, drivable
/// side-street surfaces, and solid collisions.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import '../../core/features.dart';
import '../../core/lamps.dart';
import '../../core/road_line.dart';
import '../../core/solids.dart';
import '../../game/collisions.dart';
import '../ground_tile.dart';
import '../clearance.dart';
import 'street_layout.dart';
import '../tree_models.dart';
import '../roadside/geometry.dart';
import 'cross_traffic.dart';
import 'signal_controller.dart';
import 'street_graph.dart';
import 'street_mesh.dart';
import 'street_props.dart';
import 'street_signs.dart';
import 'town_data.dart';

class _BuiltTile {
  _BuiltTile({
    required this.tile,
    required this.graph,
    required this.root,
    required this.baseNode,
    required this.midNode,
    required this.detailNode,
    required this.tallPropsNode,
    required this.signalHeads,
    required this.lampGlows,
    required this.parkedCars,
  });

  final GroundTile tile;
  final StreetGraph graph;
  final Node root;
  final Node baseNode, midNode, detailNode;
  final Node? tallPropsNode;
  final List<SignalHeadInstance> signalHeads;
  final List<LampGlowInstance> lampGlows;
  final List<TrafficCar> parkedCars;
}

/// Top-level manager for the entire town street network.
class StreetSystem {
  StreetSystem._({
    required this.materials,
    required this.kit,
    required this.signAtlas,
    required this.towns,
    required this.standFor,
  }) : lightsView = SignalLightsView(kit.lensDisk, materials.signalLight),
       trams = MuniTramRunner(kit.tramMesh) {
    root
      ..add(lightsView.node)
      ..add(trams.node);
    // Warm every street shader pipeline behind the initial loading cover so
    // cutting directly into San Francisco never stalls on shader compilation.
    for (final mat in <Material>[
      materials.asphalt,
      materials.paint,
      materials.steel,
      materials.wire,
      materials.fence,
      materials.medianGreen,
      materials.signalLight,
    ]) {
      _warmup.add(speck(mat));
    }
    root.add(_warmup);
  }

  final Node _warmup = Node(name: 'StreetWarmup');

  static Future<StreetSystem> load({
    required FmatMaterial sidewalkMaterial,
    required TreeStand? Function(GroundTile) standFor,
    required Texture2D asphaltCol,
    required Texture2D asphaltNor,
    required Material hardwareMaterial,
    String? townsJson,
  }) async {
    final (materials, signAtlas) = await (
      StreetMaterials.load(
        sidewalkMaterial: sidewalkMaterial,
        asphaltCol: asphaltCol,
        asphaltNor: asphaltNor,
      ),
      StreetSignAtlas.bake(),
    ).wait;
    final kit = StreetPropKit.create(
      hardware: hardwareMaterial,
      signalLight: materials.signalLight,
    );
    final towns = townsJson == null || townsJson.isEmpty
        ? const <TownInfo>[]
        : TownInfo.parseList(townsJson);
    return StreetSystem._(
      standFor: standFor,
      materials: materials,
      kit: kit,
      signAtlas: signAtlas,
      towns: towns,
    );
  }

  final TreeStand? Function(GroundTile) standFor;
  final StreetMaterials materials;
  final StreetPropKit kit;
  final StreetSignAtlas signAtlas;
  final List<TownInfo> towns;

  final root = Node(name: 'Streets');
  final signals = SignalController();
  final playerCheck = PlayerSignalCheck();
  final crossTraffic = CrossTraffic(maxCars: 18);
  final SignalLightsView lightsView;
  final MuniTramRunner trams;

  late final Clearance clearance;
  final _indexed = <GroundTile, StreetGraph>{};
  final _tiles = <GroundTile, _BuiltTile>{};
  final _graphsByKey = <(int, int), StreetGraph>{};
  final _allHeads = <SignalHeadInstance>[];
  final _allLamps = <LampGlowInstance>[];

  /// Where the game keeps every lamp that lights the road.
  LampField lamps = LampField();
  final _visibleParked = <TrafficCar>[];
  var _nextParkedId = 80000;

  double baseReach = 820.0;
  double midReach = 240.0;
  double detailReach = 180.0;
  double tallShadowReach = 80.0;
  double parkedReach = 180.0;

  /// All parked cars currently within [parkedReach] of the camera, plus moving
  /// cross-street traffic, ready to feed directly into `TrafficView.update`.
  List<TrafficCar> get extraTrafficCars => _visibleCars;
  final _visibleCars = <TrafficCar>[];

  /// Active moving solid blocks (e.g. Muni tram) for [Collisions].
  Iterable<Block> get dynamicBlocks sync* {
    final tb = trams.solidBlock;
    if (tb != null) yield tb;
  }

  set wetness(double v) => materials.setWetness(v);
  set night(double v) => materials.setNight(v);
  set trafficDensity(double v) => crossTraffic.density = v;

  /// Query side-street drivable surface (asphalt / sidewalk / driveway) at (x, z).
  StreetSurfaceHit? surfaceAt(double x, double z) =>
      StreetGraph.surfaceOn(_graphsByKey, x, z);

  /// True when (x, z) is on a paved street, sidewalk, or tram boarding island.
  bool clearsPlantsAt(double x, double z) {
    final g = _graphsByKey[((x / 1024).floor(), (z / 1024).floor())];
    return g?.clearsPlantsAt(x, z) ?? false;
  }

  /// True if station [s] on Highway 1 [side] (-1 left, +1 right) is an open
  /// cross-street mouth where Highway 1's sidewalk curb should be cut open.
  bool inHighwayGap(double s, int side, [RoadLine? road]) {
    for (final g in _graphsByKey.values) {
      if (g.inHighwayGap(s, side, road)) return true;
    }
    return false;
  }

  /// True if (x, z) lies inside a city with buried power wires (e.g. SF).
  bool hasBuriedWiresAt(double x, double z) {
    final g = _graphsByKey[((x / 1024).floor(), (z / 1024).floor())];
    if (g != null) return g.tile.hasBuriedWires;
    return false;
  }

  /// True if a town stretch of Highway 1 explicitly requests a concrete median
  /// barrier (`med == 3`) at (x, z).
  bool wantsHighwayBarrierAt(double x, double z) {
    final g = _graphsByKey[((x / 1024).floor(), (z / 1024).floor())];
    if (g == null) return false;
    return g.highwayMedian == MedianKind.barrier;
  }

  /// Moves all street tile nodes when `World.origin` recentres.
  void recentre(V3 origin) {
    for (final b in _tiles.values) {
      b.root.position = vm.Vector3(
        b.tile.x0 - origin.x,
        0,
        b.tile.z0 - origin.z,
      );
    }
  }

  /// Incrementally builds streets, crossings, signals, signs, props, parked
  /// cars and solid collisions for one newly loaded [GroundTile] with `.st` data.
  Iterable<void> addTile({
    required GroundTile tile,
    required Uint8List stBytes,
    Uint8List? blBytes,
    required V3 worldOrigin,
    required List<RoadLine> highways,
    required RoadFeatures features,
    required Collisions collisions,
  }) sync* {
    final stJson = utf8.decode(stBytes);
    yield null;
    double? hwStation;
    if (highways.isNotEmpty) {
      final south = highways.first;
      final x0 = tile.x0 - 80, x1 = tile.x0 + 1104;
      final z0 = tile.z0 - 80, z1 = tile.z0 + 1104;
      for (var i = 0; i < south.count; i += 16) {
        final x = south.x[i], z = south.z[i];
        if (x >= x0 && x <= x1 && z >= z0 && z <= z1) {
          hwStation = i * south.step;
          break;
        }
      }
    }
    final parsed = StreetTile.parse(
      tile.ix,
      tile.iz,
      stJson,
      blBytes: blBytes,
      towns: towns,
      highwayStation: hwStation,
    );
    yield null;
    StreetGraph? builtGraph;
    for (final g in StreetGraph.buildAsync(
      parsed,
      highways: highways,
      landmarks: clearance.landmarks,
    )) {
      builtGraph = g;
      yield null;
    }
    final graph = builtGraph!;
    clearance.addStreets(graph, ground: tile.height);
    _indexed[tile] = graph;
    yield null;

    final tileOrigin = V3(tile.x0, 0, tile.z0);
    final tileRoot = Node(name: 'StreetTile_${tile.ix}_${tile.iz}')
      ..position = vm.Vector3(
        tile.x0 - worldOrigin.x,
        0,
        tile.z0 - worldOrigin.z,
      );
    final baseNode = Node(name: 'StreetBase');
    final midNode = Node(name: 'StreetMid');
    final detailNode = Node(name: 'StreetDetail');
    tileRoot
      ..add(baseNode)
      ..add(midNode)
      ..add(detailNode);

    final elev = StreetElevations(tile.height, highways, tile.x0, tile.z0);
    final medianPlantings = <MedianPlantSpot>[];
    yield null;
    final solidPosts = <Post>[];
    final solidBlocks = <Block>[];
    yield* buildStreetMeshes(
      graph,
      elev,
      tileOrigin,
      materials,
      clearance: clearance,
      solidPosts: solidPosts,
      solidBlocks: solidBlocks,
      baseNode: baseNode,
      midNode: midNode,
      detailNode: detailNode,
      medianPlantings: medianPlantings,
    );
    yield* _press(tile, graph.bed!);

    final tallProps = Blocks(painted: true, capacity: 4096);
    final smallProps = Blocks(painted: true, capacity: 4096);
    final heads = <SignalHeadInstance>[];
    final glows = <LampGlowInstance>[];
    final armSigns = <MastArmSignAnchor>[];

    yield* buildTileProps(
      trees: standFor(tile),
      graph: graph,
      clearance: clearance,
      ground: tile.height,
      origin: tileOrigin,
      tallProps: kit.stamp(tallProps),
      smallProps: kit.stamp(smallProps),
      signalHeads: heads,
      lampGlows: glows,
      armSigns: armSigns,
      solidPosts: solidPosts,
      solidBlocks: solidBlocks,
      highways: highways,
      medianPlantings: medianPlantings,
    );

    yield* signAtlas.buildTileSigns(
      clearance: clearance,
      graph: graph,
      ground: tile.height,
      origin: tileOrigin,
      midNode: midNode,
      smallProps: smallProps,
      postProto: kit.signPost,
      armSigns: armSigns,
      solidPosts: solidPosts,
      towns: towns,
      highway: highways.isNotEmpty ? highways.first : null,
      features: features,
    );

    Node? tallPropsNode;
    if (!tallProps.empty) {
      tallPropsNode =
          Node(
              name: 'StreetTallProps',
              mesh: Mesh(tallProps.mesh(), kit.propMaterial),
            )
            ..shadowStatic = true
            ..shadowCastingMode = ShadowCastingMode.off;
      midNode.add(tallPropsNode);
      yield null;
    }
    if (!smallProps.empty) {
      detailNode.add(
        Node(
          name: 'StreetSmallProps',
          mesh: Mesh(smallProps.mesh(), kit.propMaterial),
        )..shadowCastingMode = ShadowCastingMode.off,
      );
      yield null;
    }

    // Create parked TrafficCar instances and matching solid collision Blocks,
    // strictly excluding any spot that encroaches onto Highway 1's pavement.
    final parkedCars = <TrafficCar>[];
    final parkedOwner = Object();
    for (var i = 0; i < graph.parkedCars.length; i++) {
      final slot = graph.parkedCars[i];
      final hit = graph.surfaceAt(slot.position.x, slot.position.z);
      // A bank, not a space: nobody parks on more than a quarter, or leaning
      // over sideways.
      if (hit != null) {
        final h = slot.heading, side = V3(math.cos(h), 0, math.sin(h));
        if (hit.normal.y < .97 || hit.normal.dot(side).abs() > .11) continue;
      }
      final y = hit?.height ?? elev.asphaltY(slot.position.x, slot.position.z);
      final block = parkedBlock(slot, y, clearance);
      if (block == null) continue;
      final car =
          TrafficCar(_nextParkedId++, slot.model, slot.color, slot.length)
            ..position = V3(slot.position.x, y, slot.position.z)
            ..heading = slot.heading
            ..speed = 0
            ..braking = false;
      parkedCars.add(car);

      // Register exact parked-car footprint as solid in Collisions!
      final f = V3(math.sin(slot.heading), 0, -math.cos(slot.heading));
      if (hit != null) alignStreetCar(car, f, hit.normal);
      solidBlocks.add(block);
      if (i % 48 == 47) yield null;
    }

    // Publish tile into scene, surface grid, signals, collisions with yields
    // so large collision batches never stall a frame.
    _parkedOwners[tile] = parkedOwner;
    collisions.extraPosts.addAll(parkedOwner, solidPosts);
    yield null;
    for (var i = 0; i < solidBlocks.length; i++) {
      collisions.buildings.add(parkedOwner, solidBlocks[i]);
      if (i % 40 == 39) yield null;
    }
    yield null;

    root.add(tileRoot);
    final built = _BuiltTile(
      tile: tile,
      graph: graph,
      root: tileRoot,
      baseNode: baseNode,
      midNode: midNode,
      detailNode: detailNode,
      tallPropsNode: tallPropsNode,
      signalHeads: heads,
      lampGlows: glows,
      parkedCars: parkedCars,
    );
    _tiles[tile] = built;
    lamps
      ..drop(tile)
      ..add(tile, [
        for (final glow in glows)
          if (glow.kind case final kind?) Lamp(glow.worldPos, kind),
      ]);
    _graphsByKey[(tile.ix, tile.iz)] = graph;
    signals.addTile(tile, graph.signals);
    yield null;
    _rebuildCaches();
  }

  final _parkedOwners = <GroundTile, Object>{};

  /// Tiles whose streets are built, with what they press on their neighbours.
  final _beds = <GroundTile, StreetBed>{};

  /// Lowers the ground under this tile's new streets. Paving runs over the
  /// edge of a tile, so neighbours press on each other; a neighbour without
  /// its own streets yet waits, because they are laid on untouched ground.
  Iterable<void> _press(GroundTile tile, StreetBed bed) sync* {
    final moved = <GroundTile>{if (bed.press(tile)) tile};
    for (final MapEntry(key: other, value: its) in _beds.entries) {
      if ((other.ix - tile.ix).abs() > 1 || (other.iz - tile.iz).abs() > 1) {
        continue;
      }
      if (bed.press(other)) moved.add(other);
      if (its.press(tile)) moved.add(tile);
    }
    _beds[tile] = bed..trim();
    yield null;
    for (final t in moved) {
      yield* t.redraw();
    }
  }

  void removeTile(GroundTile tile, Collisions collisions) {
    if (_indexed.remove(tile) case final graph?) clearance.dropStreets(graph);
    _beds.remove(tile);
    final built = _tiles.remove(tile);
    if (built == null) return;
    lamps.drop(tile);
    root.remove(built.root);
    _graphsByKey.remove((tile.ix, tile.iz));
    signals.removeTile(tile);
    final owner = _parkedOwners.remove(tile);
    if (owner != null) {
      collisions.extraPosts.drop(owner);
      collisions.buildings.drop(owner);
    }
    _rebuildCaches();
  }

  bool _highwayClear(V3 p, double r) =>
      clearance.canStand(Footprint(p, r, 1.2), highwayOnly: true);

  void _rebuildCaches() {
    _allHeads.clear();
    _allLamps.clear();
    final tramSegs = <List<V3>>[];
    for (final b in _tiles.values) {
      _allHeads.addAll(b.signalHeads);
      _allLamps.addAll(b.lampGlows);
      tramSegs.addAll(b.graph.tramRoutes);
    }
    trams.setRoutes(tramSegs);
    crossTraffic
      ..highwayClear ??= _highwayClear
      ..rebuild(_graphsByKey.values);
  }

  /// Per-frame update: LOD distance culling, live signal LEDs, Muni tram,
  /// cross-street traffic, and distance-culled parked cars.
  void update({
    required double dt,
    required V3 eye,
    required V3 origin,
    required double time,
    required double night,
    required CarState player,
    required Iterable<TrafficCar> highway,
    required Iterable<V3> playerRoute,
    required DrivableSurface surface,
    required double Function(double x, double z) groundY,
    Iterable<V3> highwayLamps = const [],
  }) {
    // Retire the startup shader warmup once a few frames have rendered.
    if (_warmup.visible && time > .3) _warmup.visible = false;

    // 1. Tile-level LOD visibility & shadow switching:
    //    - Far tiles (>= midReach): ONLY `StreetAsphalt` (1 mesh, 0 shadows!).
    //    - Near tiles (< midReach): sidewalks, markings, signs, tall props.
    //    - Tall props cast shadows ONLY within `tallShadowReach`; small props
    //      never cast shadows beyond 40 m (off globally).
    for (final b in _tiles.values) {
      final dx = math.max(
        0.0,
        math.max(b.tile.x0 - eye.x, eye.x - b.tile.x0 - 1024.0),
      );
      final dz = math.max(
        0.0,
        math.max(b.tile.z0 - eye.z, eye.z - b.tile.z0 - 1024.0),
      );
      final dist = math.sqrt(dx * dx + dz * dz);
      b.baseNode.visible = dist < baseReach;
      b.midNode.visible = dist < midReach;
      b.detailNode.visible = dist < detailReach;
      if (b.tallPropsNode case final tp?) {
        final mode = dist < tallShadowReach
            ? ShadowCastingMode.on
            : ShadowCastingMode.off;
        if (tp.shadowCastingMode != mode) tp.shadowCastingMode = mode;
      }
    }

    // 2. Live traffic signal LEDs + street-lamp glow (1 draw call!).
    lightsView.update(
      _allHeads,
      _allLamps.map((l) => l.worldPos).followedBy(highwayLamps),
      eye,
      origin,
      time,
      night,
    );

    // 3. Muni N-Judah tram running on Judah rails.
    final priority = PriorityPath.through(
      player,
      eye,
      highway: highway,
      playerRoute: playerRoute,
    );
    trams.update(
      dt,
      eye,
      origin,
      time,
      groundY,
      signals,
      priority,
      player: player,
      highway: highway,
      highwayClear: _highwayClear,
    );

    // 4. Cross-street traffic obeying signals & stop signs.
    crossTraffic.update(
      dt,
      player,
      time,
      signals,
      (x, z) => surface.sample(x, z, groundY(x, z)),
      focus: eye,
      priority: priority,
      highway: highway,
    );

    // 5. Distance-culled parked cars + moving cross traffic for TrafficView.
    _visibleParked.clear();
    final pReachSq = parkedReach * parkedReach;
    for (final b in _tiles.values) {
      if (!b.detailNode.visible) continue;
      for (final c in b.parkedCars) {
        final dx = c.position.x - eye.x, dz = c.position.z - eye.z;
        if (dx * dx + dz * dz <= pReachSq) {
          _visibleParked.add(c);
        }
      }
    }
    _visibleCars
      ..clear()
      ..addAll(crossTraffic.cars)
      ..addAll(_visibleParked);
  }
}
