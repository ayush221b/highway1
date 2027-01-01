import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart' hide View;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../audio/game_audio.dart';
import '../core/beaches.dart';
import '../core/contracts.dart';
import '../core/features.dart';
import '../core/road_line.dart';
import '../core/solids.dart';
import '../sim/autopilot.dart';
import '../sim/car/car.dart';
import '../sim/car/damage.dart';
import '../sim/car/driver_assist.dart';
import '../sim/traffic/traffic_system.dart';
import '../ui/game_ui.dart';
import '../world/atmosphere.dart';
import '../world/clearance.dart';
import '../world/cars/player_car_view.dart';
import '../world/cars/traffic_view.dart';
import '../world/cars/wheel_marks.dart';
import '../world/landmarks.dart';
import '../world/lamp_lights.dart';
import '../world/light_sets.dart';
import '../world/roadside/house_plan.dart';
import '../world/roadside/placement.dart' show clearsRoad;
import '../world/roadside/roadside.dart';
import '../world/roadside/tunnel.dart' show otherBore, tunnelLamps;
import '../world/secret_door.dart';
import '../world/street/street_system.dart';
import '../world/world.dart';
import 'camera_rig.dart';
import 'collisions.dart';
import 'input.dart';
import 'journey.dart';
import 'oncoming.dart';
import 'opening.dart';
import 'stage.dart';
import 'stage_sign.dart';
import 'starting.dart';

enum Phase { loading, opening, menu, driving, paused, photo, travelling }

/// The whole game: one world, one car, and what happens each frame.
class Game {
  Game._(this.scene, this.world, this.features, this.log);

  final Scene scene;
  final World world;
  final RoadFeatures features;
  final GameLog log;

  late final GameUiModel ui;
  late final Car car = Car(world.surface)..water = world;
  late final TrafficSystem traffic = TrafficSystem(
    TrafficRoad(world.south),
    southbound: true,
    share: (s) => world.south.at(s).divided ? 1 : .5,
  );
  late final oncoming = OncomingTraffic(world.south, world.norths);
  late final Collisions collisions = Collisions(
    world.south,
    features,
    [traffic, oncoming.traffic],
    others: [for (final r in world.norths) (r, _otherSide(r))],
    streamed: true,
    extraCars: () => streets.crossTraffic.cars,
    dynamicBlocks: () => streets.dynamicBlocks,
    trunks: world.growth.trunks,
  );
  late final Autopilot autopilot = Autopilot(world.south);
  late final StreetSystem streets;
  late final LampLights lamps;
  CarDamage get damage => car.damage;
  final _store = Store();
  double _damageAt = -99;
  late final PlayerCarView carView;
  late final SecretDoor door;

  /// Called once when the driver finds what the number plate points to.
  void Function()? onSecret;
  bool _foundSecret = false;

  set hat(bool enabled) => carView.driver.hat = enabled;

  final marks = WheelMarks();
  late final TrafficView trafficView;
  late final Roadside roadside;
  late final Landmarks landmarks;
  late final Atmosphere sky;
  final audio = GameAudio();
  final controls = DriverControls();
  final assist = DriverAssist();
  final camera = CameraRig();
  final conditions = Conditions();
  final _sound = AudioFrame();

  Phase phase = Phase.loading;
  double s = 0, time = 0, _checkpoint = 0, _surf = 0, _surfCheck = 0;
  double _stuck = 0, _started = 0, topSpeed = 0;

  /// Darkens the picture while the car is moved, 0..1.
  final fade = ValueNotifier<double>(1);

  /// Stays covered until [opened]: a scene in view limits building to a couple
  /// of milliseconds a frame, which kept slow phones loading for minutes.
  double _fadeTo = 1;
  Future<void>? _travelFuture;
  double? _destination;
  int _trip = 0;
  bool _drivingOff = false;

  /// Set by tests: the autopilot drives and nothing waits for a person.
  bool selfDriving = false;

  /// The speed check drives the same way every time, so nothing holds it up.
  bool ignoreSignals = false;

  /// Tests: carry the car along the road at this many metres a second.
  double glide = 0;
  double photoZoom = 1;

  /// Tests: a camera nailed to one place: from, to, and degrees.
  (V3, V3, double)? testCamera;

  /// The script that films the trailer, if there is one.
  final stage = Stage.find();
  Map<String, double> _cue = const {};
  Map<String, double>? _lens;
  StageSign? _stageSign;
  V3 _photoEye = V3.zero;

  final _bridgesOf = <RoadLine, RoadFeatures>{};

  /// The northbound carriageways only need their bridge decks.
  RoadFeatures _otherSide(RoadLine road) => _bridgesOf.putIfAbsent(road, () {
    final found = <RoadBridge>[];
    for (var i = 0; i < road.count; i++) {
      if (road.kind[i] != RoadKind.bridge.index) continue;
      final from = i;
      while (i < road.count && road.kind[i] == RoadKind.bridge.index) {
        i++;
      }
      if (i - from > 1) {
        found.add(RoadBridge(from * road.step, i * road.step, height: 6));
      }
    }
    return RoadFeatures(
      bridges: found,
      tunnels: [
        for (final t in features.tunnels.all)
          if (otherBore(t, world.south, world.norths)
              case (final line, final own)? when identical(line, road))
            own,
      ],
    )..neighbours = [world.south, ...world.norths];
  });

  static Future<Game> load(
    Scene scene, {
    required GameUiModel Function(RoadModel road, RoadFeatures features) ui,
    required GameLog log,
    String base = 'route/',
    void Function(double)? progress,
  }) async {
    await Scene.initializeStaticResources();
    scene.features = LightSets.all.first;
    progress?.call(.1);
    final world = await World.load(scene, base: base);
    progress?.call(.35);
    final features = RoadFeatures.fromJson(
      await world.files.json('features.json'),
      road: world.south,
    );
    features
      ..neighbours = world.norths
      ..beaches = [for (final b in world.beaches.all) (b.s, b.name)];
    final g = Game._(scene, world, features, log);
    final clearance = Clearance([world.south, ...world.norths], features);
    clearance.openSand = world.openSand;
    for (final b in world.beaches.all) {
      clearance.addTrack(b.track, Beaches.wide);
    }
    g.ui = ui(world.south, features);
    await g.ui.loadAtlasAssets();
    g.sky = Atmosphere(scene);
    g.sky.surfaceAt = world.isWater;
    await g.sky.load(g.conditions);
    progress?.call(.5);
    g.roadside = await Roadside.load(features: features);
    g.landmarks = await Landmarks.load(
      world.root,
      world.work,
      world.south,
      world.height,
      g.collisions.buildings,
      features,
      clearance,
    );
    world.loader.fitFarRelief = g.landmarks.fitFarRelief;
    final townsRaw = await world.files.tryBytes('towns.json');
    g.streets = await StreetSystem.load(
      standFor: world.growth.standFor,
      sidewalkMaterial: world.sidewalk,
      asphaltCol: world.asphaltCol,
      asphaltNor: world.asphaltNor,
      hardwareMaterial: g.roadside.hardwareMaterial,
      townsJson: townsRaw == null ? null : utf8.decode(townsRaw),
    );
    g.streets.clearance = clearance;
    g.lamps = LampLights(
      [
        for (final t in features.tunnels.all)
          tunnelLamps(t, world.south, world.norths),
      ],
      pavement: world.pavement,
      street: g.streets.materials.asphalt,
      lining: g.roadside.bored,
    );
    g.streets.lamps = g.lamps.field..add(g.landmarks, g.landmarks.lamps);
    scene.add(g.lamps.node);
    world.growth
      ..clearance = clearance
      ..obstacles = g.collisions.buildings;
    world.surface
      ..streetSurface = g.streets.surfaceAt
      ..highwayWalkGap = g.streets.inHighwayGap;
    g.traffic.stopLineAhead = (pos, heading, speed) => g.streets.signals
        .redStopDistance(pos, heading, g.time, speed: speed, highwayOnly: true);
    g.oncoming.traffic.stopLineAhead = g.traffic.stopLineAhead;
    // The film's drives are timed to the music, and staged without traffic.
    g.autopilot.others = () => g.phase == Phase.opening
        ? const []
        : g.traffic.cars.followedBy(g.streets.crossTraffic.cars);
    g.autopilot.stopLineAhead = (pos, heading, speed) {
      if (g.phase == Phase.opening ||
          g.journey.leg != null ||
          g.glide > 0 ||
          g.ignoreSignals) {
        return null;
      }
      return g.streets.signals.redStopDistance(
        pos,
        heading,
        g.time,
        speed: speed,
        highwayOnly: true,
      );
    };
    world.growth.shopClearance = g.roadside.courts.clearance;
    Iterable<void> paveShops(Object tile) => g.roadside.paveShops(
      tile,
      (x, z) => g.streets.surfaceAt(x, z)?.lift,
      world.clearOf,
      world.growth.refreshCell,
    );
    world
      ..walkGap = g.streets.inHighwayGap
      ..onSideStreet = g.streets.clearsPlantsAt
      ..onRecentre = g.streets.recentre
      ..onStreetTile = (tile, urgent) {
        final stBytes = tile.streets;
        if (stBytes == null) return;
        world.work.add(
          () sync* {
            yield* g.streets.addTile(
              tile: tile,
              stBytes: stBytes,
              blBytes: tile.townBuildings,
              worldOrigin: world.origin,
              highways: [world.south, ...world.norths],
              features: features,
              collisions: g.collisions,
            );
            world.rebuildSidewalks(tile);
            yield* paveShops(tile);
          }(),
          urgent: urgent,
          keep: () =>
              identical(world.tileAt(tile.x0 + 512, tile.z0 + 512), tile),
        );
      }
      ..onDropStreetTile = ((tile) => g.streets.removeTile(tile, g.collisions))
      ..tunnels = [
        for (final t in features.tunnels.all) ...[
          (world.south, t),
          ?otherBore(t, world.south, world.norths),
        ],
      ]
      ..landmark = ((road, s0, s1) {
        final f = identical(road, world.south) ? features : g._otherSide(road);
        return f.bridges.within(s0, s1).any((b) => b.arch || b.length > 90);
      })
      ..onUndress = (node) {
        g.collisions.extraPosts.drop(node);
        g.lamps.field.drop(node);
        g.collisions.buildings.drop(node);
      }
      ..scenery = (road, s0, s1, origin, into) => g.roadside.buildSection(
        road,
        identical(road, world.south) ? features : g._otherSide(road),
        s0,
        s1,
        origin,
        (x, z) =>
            world.height(x, z) ??
            road.at(road.project(x, z, hint: s0)).position.y,
        into,
        clearance,
        g.collisions.extraPosts.addAll,
        g.collisions.buildings,
        lamps: g.lamps.field,
      );
    final towns = townsRaw == null
        ? const <int, Locality>{}
        : houseTowns(townsRaw);
    world.loader.mappedBuildings = townsRaw != null;
    world.settle = (tile, origin, into) sync* {
      if (HousePlan.mapped(tile.buildings!)) {
        final lots = HousePlan.decode(tile.buildings!, origin, towns).where(
          (lot) =>
              !g.landmarks.replaces(lot.ring) &&
              lot.use != Occupancy.landmark &&
              clearance.building(lot.forDisplay()),
        );
        yield* g.roadside.buildLots(
          tile,
          lots,
          origin,
          tile.height,
          into,
          solid: (lot) {
            g.collisions.buildings.add(
              tile,
              Block(lot.ring, lot.base - 1, lot.base + lot.wall + lot.rise),
            );
          },
        );
        if (tile.streets == null) yield* paveShops(tile);
        return;
      }
      final houses = Building.unpack(tile.buildings!, tile.x0, tile.z0)
        ..removeWhere((house) => g.landmarks.replaces(house.footprint));
      yield null;
      final clear = <Building>[];
      for (final (i, house) in houses.indexed) {
        if (i % 24 == 23) yield null;
        if (!clearsRoad(house, world.south)) continue;
        var low = double.infinity, high = -double.infinity;
        for (final v in house.footprint) {
          final h = tile.height(v.x, v.z);
          low = math.min(low, h);
          high = math.max(high, h);
        }
        final block = Block(house.footprint, low - 1, high + house.height);
        if (clearance.place('building', Footprint.polygon(block)) == null) {
          continue;
        }
        clear.add(house);
        g.collisions.buildings.add(tile, block);
      }
      yield* g.roadside.buildLots(
        tile,
        clear.map(
          (b) => HousePlan.legacy(b, world.south, features, tile.height),
        ),
        origin,
        tile.height,
        into,
      );
      if (tile.streets == null) yield* paveShops(tile);
    };
    world.unsettle = (tile) {
      g.roadside.courts.drop(tile);
      g.roadside.parts.drop(tile);
      g.collisions.buildings.drop(tile);
    };
    progress?.call(.65);
    g.carView = await PlayerCarView.load()
      ..surface = world.surface;
    g.trafficView = await TrafficView.load();
    g.door = await SecretDoor.load();
    g._stageSign = await g.stage?.sign();
    if (g._stageSign case final sign?) scene.add(sign.node);
    scene
      ..add(g.streets.root)
      ..add(g.carView.node)
      ..add(g.marks.node)
      ..add(g.trafficView.node)
      ..add(g.door.node)
      ..add(g.sky.node);
    progress?.call(.8);
    final seat = g.carView.driverEye.position;
    g.camera.driverEye = V3(seat.x, seat.y - .48, seat.z);
    g._wire();
    g._put(g.ui.saved ?? g._opening);
    return g;
  }

  /// Where the menu picture is taken when there is no saved drive.
  double get _opening => features.placeNamed('Vista Point').s;

  Journey get journey => ui.journey;
  double? _freeHour;

  void _wire() {
    try {
      if (ui.saved != null) {
        car.damage = CarDamage.load(_store.read('bodywork') ?? '[]');
      }
    } catch (_) {
      ui.bodywork.storageError = true;
    }
    _condition();
    ui.bodywork.repair = () => _repair('menu');
    journey.log = log;
    _foundSecret = journey.secret;
    hat = journey.secret;
    onSecret = () {
      journey.findSecret(at: s);
      hat = true;
    };
    final save = ui.onSavePicture;
    if (save != null) {
      ui.onSavePicture = () async {
        final trip = _trip;
        await save();
        if (trip == _trip && phase == Phase.photo && journey.leg != null) {
          _legFrame(0, photoTaken: true);
        }
      };
    }
    ui
      ..onStart = ((at) {
        final part = ui.part;
        if (part != null) _dress(part);
        // Every leg and scenic drive is handed over in one piece.
        unawaited(drive(at, fresh: part != null || ui.bodywork.startingFresh));
      })
      ..onLeaveLeg = (() {
        conditions
          ..hour = ui.settings.time.hour ?? _freeHour ?? conditions.hour
          ..weather = ui.settings.weather;
        _freeHour = null;
        sky.settle(conditions);
      })
      ..onTripBack = (() {
        _takeCar(ui.currentDamageJson);
        // A wreck left behind on a scenic drive is not the trip's car, which
        // stands on the road.
        if (_wreckShown) _put(s);
        _wreckShown = false;
        _wreckFor = 0;
        _condition();
      })
      ..onPause = (() => _phase(Phase.paused))
      ..onResume = (() {
        if (_wreckShown) _repair('menu');
        _phase(Phase.driving);
      })
      ..onRestart = (() {
        if (_wreckShown) _repair('menu');
        unawaited(drive(s));
      })
      ..onQuit = (() {
        if (_wreckShown) _repair('menu');
        log.event('drive_end', {
          'reason': 'quit',
          'miles': _miles,
          'top_mph': _mph(topSpeed),
        });
        if (ui.travelling) {
          _cancelTravel();
          _put(ui.saved ?? _opening);
        }
        _phase(Phase.menu);
      })
      ..onSettings = _apply
      ..onLoadTrip = ((trip) {
        _takeCar(trip.damage);
        journey.log = log;
        _foundSecret = trip.secret;
        hat = trip.secret;
        _condition();
      })
      ..onTravel = ((plan) => unawaited(_atlasTravel(plan)))
      ..onTouch = ((i) => controls.touch = i)
      ..onPhotoMove = ((turn, lift, zoom) {
        look(turn, lift);
        photoZoom = (photoZoom * zoom).clamp(.45, 9);
      })
      ..onPhoto = (on) {
        if (on) {
          _photoEye = camera.eye;
          log.event('photo_mode', {'s': s.round()});
        } else {
          camera.cut();
        }
        camera.held = on;
        _phase(on ? Phase.photo : Phase.paused);
      };
    _apply(ui.settings);
  }

  void _takeCar(String saved) {
    try {
      car.damage = CarDamage.load(saved);
    } catch (_) {
      car.damage = CarDamage();
    }
  }

  /// Puts on the light and weather of a chapter or a scenic drive.
  void _dress(RoadPart part) {
    _freeHour ??= conditions.hour;
    conditions
      ..weather = part.weather
      ..hour = part.hour;
  }

  void _condition({bool save = false}) {
    ui.bodywork.condition = damage.total == 0
        ? null
        : (
            front: damage.front,
            rear: damage.rear,
            left: damage.left,
            right: damage.right,
          );
    ui.updateDamageSnapshot(damage.save(), damage.total);
    if (!save || ui.tripAside) return;
    try {
      _store.write('bodywork', damage.save());
    } catch (_) {
      ui.bodywork.storageError = true;
    }
  }

  void _repair(String from) {
    _wreckShown = false;
    _wreckFor = 0;
    if (damage.total == 0) return;
    log.event('repair', {'total': damage.total, 'from': from});
    damage.repair();
    _condition(save: true);
    ui.update();
  }

  void _knocks() {
    if (ui.settings.damage == DamageMode.off) return;
    final before = damage.revision;
    Blow? worst;
    for (final b in collisions.blows) {
      damage.take(b);
      if (worst == null || b.energy > worst.energy) worst = b;
    }
    if (worst == null || before == damage.revision) return;
    if (time - _damageAt >= 4) {
      log.event('damage', {
        'side': worst.side.name,
        'into': worst.into.name,
        'mph': _mph(worst.speed),
        'total': damage.total,
      });
    }
    _damageAt = time;
    _condition(save: true);
  }

  double _drivenFrom = 0;
  double get _miles =>
      double.parse(((s - _drivenFrom).abs() / 1609.34).toStringAsFixed(2));
  static int _mph(double v) => (v * 2.23694).round();

  void _phase(Phase p) {
    // Help, pause and photo mode can all change while tiles are arriving.
    // Keep streaming at the destination until the current trip finishes.
    if (ui.travelling) return;
    phase = p;
    controls.clear();
    camera.lookBack = false;
    if (p == Phase.driving) _startAudio();
  }

  void _startAudio() {
    unawaited(
      audio.start().catchError((Object error) {
        debugPrint('Could not start audio: $error');
      }),
    );
  }

  void loseFocus() {
    controls.clear();
    camera
      ..held = phase == Phase.photo
      ..lookBack = false;
    assist.reset();
    _held = 0;
    ui.pause();
  }

  void _cancelTravel() {
    _trip++;
    _destination = null;
    _travelFuture = null;
    ui.travelling = false;
    _fadeTo = 0;
  }

  void stop() {
    _cancelTravel();
    _phase(Phase.paused);
  }

  GameSettings? _applied;
  void _apply(GameSettings v) {
    final old = _applied;
    _applied = v;
    car
      ..automatic = v.automatic
      ..absEnabled = v.abs
      ..stabilityControl = v.stabilityControl;
    camera
      ..distance = v.cameraDistance
      ..fieldOfView = v.fieldOfView;
    traffic.density = v.traffic;
    streets.trafficDensity = v.traffic;
    oncoming.traffic.density = v.traffic;
    if (journey.leg == null) {
      // A scenic drive keeps its own light until somebody asks for another.
      final mine = !ui.tripAside;
      if (mine || old?.weather != v.weather) conditions.weather = v.weather;
      if (v.time.hour case final hour? when mine || old?.time != v.time) {
        conditions.hour = hour;
      }
    }
    if (old?.colour != v.colour) {
      carView.setPaint(v.colour.index);
      if (old != null) log.event('colour', {'name': v.colour.name});
    }
    audio.music.volume = v.volume;
    _quality(v.quality);
    if (old != null) {
      final was = old.toMap();
      for (final e in v.toMap().entries) {
        if (e.key != 'colour' && was[e.key] != e.value) {
          log.event('setting', {'name': e.key, 'value': e.value});
        }
      }
    }
  }

  void _quality(PictureQuality q) {
    // FramePace controls resolution and reach together. The engine's own
    // scaler would multiply that scale again, below the low preset.
    scene.renderQuality.adaptive = false;
    // Changing density rebuilds every nearby bed, so only do it on an
    // explicit preset change. Auto shortens the visible range instead.
    world.growth.thickness = switch (q) {
      PictureQuality.low || PictureQuality.lowest => .4,
      PictureQuality.medium => .7,
      _ => 1,
    };
    world.patches.splits = switch (q) {
      PictureQuality.low || PictureQuality.lowest => const [900, 380, 140],
      PictureQuality.medium => const [1000, 460, 190],
      _ => const [1150, 540, 250],
    };
  }

  void _put(double at, {double speed = 0, bool northbound = false}) {
    // Leave room to drive before the finish trigger, even when starting
    // at the last named place (the very end of the route).
    s = at.clamp(8.0, world.south.length - 120);
    final p = world.south.at(s);
    final laneOffset = northbound && !p.divided && p.lanesNorth > 0
        ? -p.laneWidth * 0.5
        : Autopilot.laneCentre(p);
    final spot = p.position + p.right * laneOffset;
    world.surface.lost();
    // Reset from deck height so the suspension aligns to bank and grade.
    car.reset(spot, northbound ? p.heading + math.pi : p.heading, speed: speed);
    assist.reset();
    _backing = false;
    _held = 0;
    car.reverse = false;
    traffic.teleport(s);
    oncoming.restart();
    streets.playerCheck.reset();
    camera.cut();
    marks.clear();
    _stuck = _sunk = 0;
    _leaveWater('moved');
    _leaveBeach('moved');
  }

  /// Shorter days & chapter transitions: animates the route running along the
  /// real atlas while streaming the destination road and ground in parallel.
  Future<void> _atlasTravel(TravelPlan plan) async {
    final trip = ++_trip;
    final watch = Stopwatch()..start();
    bool cancelled() => trip != _trip;
    ui.travelling = true;
    phase = Phase.travelling;
    controls.clear();
    _startAudio();
    _fadeTo = 0;
    try {
      final north = plan.toS < plan.fromS && plan.part == null;
      // Brief roadside drive-off before the atlas opens when skipping on the road.
      if (plan.nextLegIndex == null && ui.screen == UiScreen.driving) {
        _drivingOff = true;
        phase = Phase.driving;
        await _until(() => cancelled(), limit: 650);
        _drivingOff = false;
        if (cancelled()) return;
      }
      if (plan.part case final part?) {
        _dress(part);
        sky.settle(conditions);
      }
      phase = Phase.travelling;
      ui.showTravelScreen();
      _put(plan.toS, northbound: north);

      // Animate the atlas route smoothly (~2.4 s) while tiles load.
      const animSeconds = 2.4;
      var elapsed = 0.0;
      while (!cancelled()) {
        elapsed += 0.016;
        final t = (elapsed / animSeconds).clamp(0.0, 1.0);
        ui.updateTravelProgress(t);
        final arrived =
            t >= 1.0 &&
            (ready() ||
                world.groundMissing(car.state.position) ||
                watch.elapsedMilliseconds > 22000);
        if (arrived) break;
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      if (cancelled()) return;
      if (!_underCar()) throw StateError('Missing ground or road at $s');
      _put(plan.toS, northbound: north);
      if (plan.freshCar) _repair('new_drive');
      _drivenFrom = s;
      topSpeed = 0;
      log.event('drive_start', {
        'place': ui.placeAt(s).name,
        's': s.round(),
        'load_ms': watch.elapsedMilliseconds,
        'complete': true,
      });
      _started = time;
      _destination = null;
      _travelFuture = null;
      ui.completeTravel();
      _phase(ui.screen == UiScreen.driving ? Phase.driving : Phase.paused);
    } catch (e, stack) {
      if (cancelled()) return;
      stop();
      debugPrint('Atlas travel failed: $e\n$stack');
      log.event('travel_failed', {'s': s.round()});
      ui.fail(startProblem(e));
    }
  }

  /// Fades out, moves the car, waits for the road to load, fades in.
  Future<void> drive(double at, {bool newDay = false, bool fresh = false}) {
    if (_destination == at && !newDay && !fresh && _travelFuture != null) {
      return _travelFuture!;
    }
    _destination = at;
    return _travelFuture = _travel(++_trip, at, newDay, fresh);
  }

  Future<void> _travel(int trip, double at, bool newDay, bool fresh) async {
    final watch = Stopwatch()..start();
    bool cancelled() => trip != _trip;
    ui.travelling = true;
    phase = Phase.travelling;
    controls.clear();
    _startAudio();
    _fadeTo = 1;
    try {
      await _until(() => cancelled() || fade.value > .98);
      if (cancelled()) return;
      if (newDay) conditions.hour = ui.settings.time.hour ?? 7.2;
      sky.settle(conditions);
      _put(at);
      final settled = await _until(
        () => cancelled() || world.groundMissing(car.state.position) || ready(),
        limit: 25000,
        progress: () => world.built,
      );
      if (cancelled()) return;
      if (!_underCar()) throw StateError('Missing ground or road at $s');
      _put(at);
      // A cancelled trip must leave Continue and its car intact.
      if (fresh) _repair('new_drive');
      _drivenFrom = s;
      topSpeed = 0;
      log.event('drive_start', {
        'place': ui.placeAt(s).name,
        's': s.round(),
        'load_ms': watch.elapsedMilliseconds,
        'complete': settled,
      });
      _started = time;
      _cancelTravel();
      _phase(switch (ui.screen) {
        UiScreen.driving => Phase.driving,
        UiScreen.photo => Phase.photo,
        _ => Phase.paused,
      });
    } catch (e, stack) {
      if (cancelled()) return;
      stop();
      debugPrint('Travel failed: $e\n$stack');
      log.event('travel_failed', {'s': s.round()});
      ui.fail(startProblem(e));
    }
  }

  /// Gives up after [limit] milliseconds, counted from the last [progress].
  Future<bool> _until(
    bool Function() done, {
    int limit = 4000,
    int Function()? progress,
  }) async {
    // Hidden tabs do not render or run streaming jobs. Count active frames.
    final first = time;
    var started = time, reached = progress?.call();
    while (!done()) {
      if (progress?.call() case final now when now != reached) {
        reached = now;
        started = time;
      }
      if ((time - started) * 1000 > limit || time - first > longestWait) {
        return false;
      }
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    return true;
  }

  /// Whether the ground and road around the car are built.
  bool ready([double dt = 0]) =>
      _underCar(dt) &&
      (phase == Phase.driving ||
          (phase == Phase.opening && !_holdAt.isFinite) ||
          world.pending < 12 && world.finishedAround(s, car.state.position));

  bool _underCar([double dt = 0]) =>
      world.hasRoad(s) && Collisions.groundLoaded(car.state, world, dt);

  void opened() {
    phase = Phase.menu;
    _fadeTo = 0;
    log.event('game_open', {
      'saved': ui.saved?.round(),
      'length_km': (world.south.length / 1000).round(),
    });
  }

  Opening? _film;
  double _filmTime = 0, _hourBefore = 16.5, _holdAt = double.infinity;
  double _mouseHintUntil = 0;
  Weather _weatherBefore = Weather.clear;
  bool _filmWaiting = false, _filmInside = false;
  double? _filmHeadlamps;
  int _filmShot = -1;

  double get filmTime => _filmTime;

  /// Briefly re-shows the skip hint when the viewer moves the mouse.
  void pointerMoved() {
    if (phase == Phase.opening && !_filmWaiting) {
      _mouseHintUntil = _filmTime + 3.0;
    }
  }

  /// How long the film has been held for the music to be ready.
  double _filmLead = 0;

  /// Shows the opening once the coast is ready. It waits for a key first,
  /// because a page may not make a sound before that. [still] shows one moment
  /// of it, for tests.
  void openFilm({double? still}) {
    final film = _film = Opening(world.south, features);
    phase = Phase.opening;
    _fadeTo = 0;
    fade.value = 0;
    _hourBefore = conditions.hour;
    _weatherBefore = conditions.weather;
    _filmShot = -1;
    _filmInside = false;
    _filmHeadlamps = null;
    _mouseHintUntil = 0;
    // Keep tile streaming light during the film so every cut stays under 20 ms.
    world
      ..nearReach = 1150
      ..farReach = 16000
      ..prepareNearReach = 760
      ..prepareFarReach = 12000
      ..gentleStreaming = true;
    streets
      ..midReach = 420
      ..detailReach = 220
      ..parkedReach = 160;
    for (final t in [traffic, oncoming.traffic]) {
      t.density = .22;
    }
    _filmWaiting = still == null;
    unawaited(
      audio.music.load().catchError((Object e) {
        debugPrint('Could not fetch the music: $e');
      }),
    );
    _filmTime = 0;
    _holdAt = still ?? double.infinity;
    if (still != null) _filmTime = Opening.cuts[film.shotAt(still)];
    _filmPlace(film.advance(_filmTime));
    _syncFilmSky(film, settle: true);
    ui
      ..onAnyKey = _anyKey
      ..opening();
  }

  void _syncFilmSky(Opening film, {required bool settle}) {
    final snap = film.shot(car.drawn, driverEye: camera.driverEye);
    final changedWeather = conditions.weather != snap.weather;
    final bigHourJump = (conditions.hour - snap.hour).abs() > .35;
    conditions
      ..hour = snap.hour
      ..weather = snap.weather
      ..wetness = snap.wetness;
    if (settle || changedWeather || bigHourJump) {
      sky.settle(conditions);
    }
    _filmInside = snap.inside;
    _filmHeadlamps = snap.headlamps;
  }

  void _anyKey() {
    if (_film == null) return;
    if (!_filmWaiting) return _endFilm(skipped: true);
    _filmWaiting = false;
    _filmTime = _filmLead = _mouseHintUntil = 0;
    unawaited(_score());
  }

  /// Sound can only begin after the key press, and takes a moment to decode.
  Future<void> _score() async {
    try {
      await audio.start();
      await audio.music.load();
      if (_film == null || _filmWaiting) return;
      // A slow start joins the film where it is, rather than staying silent.
      audio.music
        ..volume = ui.settings.volume
        ..play(from: _filmTime);
    } catch (e) {
      debugPrint('The opening plays without music: $e');
    }
  }

  void _filmPlace((double, double)? mark) {
    if (mark == null) return;
    _put(mark.$1, speed: mark.$2);
    s = mark.$1;
  }

  void _filmTick(double dt) {
    final film = _film;
    if (film == null) return;
    if (_filmTime >= _holdAt || (_holdAt.isFinite && !ready(dt))) {
      dt = 0;
    } else if (!_filmWaiting) {
      final clock = audio.music.position;
      if (clock > 0) {
        _filmTime = followMusic(_filmTime, dt, clock);
      } else if (_filmTime == 0 && _filmLead < 1.2) {
        _filmLead += dt;
      } else {
        _filmTime += dt;
      }
    } else {
      _filmTime = math.min(_filmTime + dt * .15, 1.5);
    }
    final mark = film.advance(_filmTime);
    final shotNow = film.shotAt(_filmTime);
    final cut = shotNow != _filmShot;
    _filmShot = shotNow;
    _filmPlace(mark);
    _syncFilmSky(film, settle: cut);
    // Prepare the next distant place in the background during the current place.
    // On the final shot (Bixby), prepare the menu's destination so menu starts fast.
    final menuAnchor = _filmTime >= Opening.cuts.last + .5
        ? world.south.at(ui.saved ?? _opening).position
        : null;
    world
      ..prepare = film.nextPlace ?? menuAnchor
      ..lushAt = null;
    ui.showFilm((
      black: _filmWaiting ? .45 : film.black,
      line: _filmWaiting ? 0 : film.line,
      title: film.title,
      age: film.titleAge,
      waiting: _filmWaiting,
      canSkip:
          !_filmWaiting && (_filmTime < 4.0 || _filmTime < _mouseHintUntil),
    ));
    if (film.over) _endFilm(skipped: false);
  }

  void _endFilm({required bool skipped}) {
    log.event('opening', {
      'seconds': _filmTime.round(),
      'end': skipped ? 'skipped' : 'watched',
    });
    if (skipped) audio.music.fade(.7);
    _film = null;
    _filmInside = false;
    _filmHeadlamps = null;
    _filmShot = -1;
    _mouseHintUntil = 0;
    carView.driver.windscreenFill = 0;
    world
      ..prepare = null
      ..lushAt = null
      ..nearReach = 2300
      ..farReach = 19000
      ..prepareNearReach = 1050
      ..prepareFarReach = 12000
      ..gentleStreaming = false;
    streets
      ..midReach = 680
      ..detailReach = 340
      ..parkedReach = 240;
    sky.lens(0, 0, 0);
    conditions
      ..hour = _hourBefore
      ..weather = _weatherBefore
      ..wetness = 0;
    _apply(ui.settings);
    sky.settle(conditions);
    fade.value = 1;
    _fadeTo = 0;
    _put(ui.saved ?? _opening);
    phase = Phase.menu;
    ui.ready();
  }

  /// Average milliseconds spent on each part of a frame, for measuring.
  final costs = <String, double>{};

  /// The same for the last frame alone.
  final spent = <String, double>{};
  final _clock = Stopwatch()..start();
  int _mark = 0;
  void _cost(String part) {
    final now = _clock.elapsedMicroseconds, ms = (now - _mark) / 1000;
    spent[part] = ms;
    costs[part] = (costs[part] ?? ms) * .97 + ms * .03;
    _mark = now;
  }

  double _waiting = 0;

  /// Nothing of the world can be seen: it is loading behind a plain cover.
  bool get covered => fade.value > .98;

  void tick(double raw) {
    _mark = _clock.elapsedMicroseconds;
    final dt = raw.isFinite && raw < 1 ? raw.clamp(0.0, .1) : 0.0;
    time += dt;
    fade.value += (_fadeTo - fade.value).clamp(-dt * 2.6, dt * 3.4);
    _filmTick(dt);
    final running =
        phase == Phase.driving ||
        phase == Phase.menu ||
        (phase == Phase.opening && _filmTime < _holdAt);
    final state = car.state;
    final canMove = running && ready(dt);
    // Never wait indefinitely beyond the edge of the loaded ground. The
    // normal off-road rules run only on frames where physics can advance.
    _waiting = running && !canMove ? _waiting + dt : 0;
    if (_waiting > 5) {
      _waiting = 0;
      if (phase == Phase.opening) {
        // Keep rolling: the next cut puts the car somewhere loaded.
      } else if (phase == Phase.driving) {
        log.event('back_on_road', {'reason': 'ground', 's': s.round()});
        unawaited(drive(s));
      } else {
        _put(_opening);
      }
    }
    if (canMove) {
      if (glide > 0) {
        s = math.min(s + glide * dt, world.south.length - 60);
        final p = world.south.at(s);
        final at = p.position + p.right * Autopilot.laneCentre(p);
        car.reset(V3(at.x, at.y + .5, at.z), p.heading, speed: 25);
      }
      if (stage case final stage?) {
        final cue = _cue = stage.drive(state, time, dt, s);
        if (cue case {
          'x': final x,
          'z': final z,
          'heading': final heading,
          'speed': final speed,
        }) {
          final y = cue['y'] ?? world.height(x, z) ?? state.position.y;
          s = world.south.project(x, z);
          world.surface.lost();
          car.reset(V3(x, y, z), heading, speed: speed);
          marks.clear();
        }
        car.push(
          forward: cue['push'] ?? 0,
          up: cue['lift'] ?? 0,
          right: cue['slide'] ?? 0,
          turn: cue['yaw'] ?? 0,
        );
        car.stabilityControl = false;
      }
      final auto =
          phase == Phase.menu ||
          phase == Phase.opening ||
          selfDriving ||
          _drivingOff;
      car.automatic = auto || ui.settings.automatic;
      final asked = controls.read();
      final input = stage != null
          ? DriveInput(
              steer: _cue['steer'] ?? 0,
              throttle: _cue['throttle'] ?? 0,
              brake: _cue['brake'] ?? 0,
              handbrake: _cue['handbrake'] ?? 0,
            )
          : auto
          ? _autoInput(dt, state)
          : assist.update(
              dt,
              _pedals(dt, asked),
              state,
              road: collisions.roadUnder(state),
              help: ui.settings.steeringHelp,
              sensitivity: .6 + ui.settings.sensitivity * .8,
              grip: (1 - .27 * sky.wetness) * car.steerable,
            );
      car.mechanicalDamage =
          phase == Phase.driving &&
          glide == 0 &&
          ui.settings.damage == DamageMode.full;
      car.wetness = sky.wetness;
      collisions.step(car, s, dt, input);
      if (phase == Phase.driving && glide == 0 && collisions.blows.isNotEmpty) {
        _knocks();
      }
      if (collisions.hit case final h?) {
        lastHit = h;
        lastHitSpeed = collisions.speedBefore;
      }
      _follow();
      traffic.update(dt, state, s);
      oncoming.update(dt, state, s);
      if (phase == Phase.driving) {
        final fwd = Autopilot.forwardOf(state);
        final sigEvent = streets.playerCheck.update(
          streets.signals,
          state.position,
          math.atan2(fwd.x, -fwd.z),
          state.speed,
          time,
        );
        if (sigEvent != null) {
          log.event(sigEvent, {'s': s.round(), 'mph': _mph(state.speed)});
        }
      }
      if (phase == Phase.driving && stage == null) _rules(dt);
      if (phase == Phase.menu && s > world.south.length - 70) _put(_opening);
      if (phase != Phase.opening &&
          ui.part == null &&
          ui.settings.time == TimeOfDayMode.passing) {
        conditions.hour = (conditions.hour + dt / 260) % 24;
      }
    }
    _cost('drive');
    _buttons();
    if (stage case final stage?) {
      final c = _lens = stage.look(car.drawn, time, dt, s);
      if (c != null) {
        conditions
          ..hour = c['hour'] ?? conditions.hour
          ..wetness = c['wet'] ?? 0
          ..weather = Weather.values[(c['weather'] ?? 0).round()];
        if ((c['settle'] ?? 0) > 0) sky.settle(conditions);
        for (final t in [traffic, oncoming.traffic]) {
          t.density = c['traffic'] ?? 0;
        }
      }
    }
    _look(dt);
    _cost('look');
    roadside.parts.follow(camera.eye, world.work, prepare: world.prepare);
    world.update(
      camera.eye,
      time,
      // Share the normal streaming budget with body repairs and dents.
      budget: phase == Phase.travelling || fade.value > .9
          ? coveredBudget(raw)
          : phase == Phase.opening
          ? 1.6
          : carView.reshaping || _damageAt == time
          ? 1.4
          : 2.2,
    );
    _cost('world');
    final o = world.origin;
    // The sky goes dark last: what is outside the mouth is lit by it too.
    double deep(double near, double far) =>
        lamps.within(car.state.position, world.south, s, near, far);
    sky
      ..shade = 1 - .85 * deep(24, 95)
      ..thrown = deep(4, 60) * LampLights.dim(_night);
    sky.update(dt, conditions, camera.eye, o, conditions.hour);
    world
      ..wetness = sky.wetness
      ..sunHeight = sky.sunHeight;
    landmarks.update(
      camera.eye,
      o,
      sky.night,
      prepare: world.prepare,
      time: time,
      looking: (camera.target - camera.eye).unit,
    );
    streets.wetness = sky.wetness;
    if ((sky.night - _lit).abs() > .01) {
      roadside.night = _lit = sky.night;
      streets.night = sky.night;
    }
    // During the 19th Avenue shot, sync signal time so the green wave turns on.
    final streetTime = phase == Phase.opening && _filmShot == 5
        ? (_filmTime - Opening.cuts[5]) + 48.2
        : time;
    // Follow bends as well as the actual velocity vector. Include room
    // for acceleration while a crossing car would be committed to the turn.
    Iterable<V3> forecast() sync* {
      final here = world.south.at(s);
      final offset = (car.state.position - here.position).dot(here.right);
      final speed = car.state.velocity.dot(here.forward);
      if (speed < 1 || offset.abs() > 24) return;
      for (var t = .5; t <= 3; t += .5) {
        final p = world.south.at(s + speed * t + 1.5 * t * t);
        yield p.position + p.right * offset;
      }
    }

    streets.update(
      dt: canMove ? dt : 0,
      eye: camera.eye,
      origin: o,
      time: streetTime,
      night: _night,
      player: car.state,
      highway: [...traffic.cars, ...oncoming.cars],
      playerRoute: forecast(),
      surface: world.surface,
      groundY: (x, z) =>
          world.height(x, z) ??
          world.south.at(world.south.project(x, z, hint: s)).position.y,
      highwayLamps: lamps.posts(camera.eye),
    );
    carView.driver.windscreenFill = phase == Phase.opening && _filmInside
        ? 1.15
        : 0;
    carView.update(
      car.drawn,
      o,
      night: _night,
      headlamps: phase == Phase.opening ? _filmHeadlamps : _lens?['lamps'],
      damage:
          phase == Phase.menu ||
              phase == Phase.opening ||
              ui.settings.damage == DamageMode.off
          ? null
          : damage,
      dt: canMove ? dt : 0,
      eye: camera.eye,
      inside: _inside,
    );
    marks.unseen = covered;
    marks.update(
      phase == Phase.opening || !canMove ? 0 : dt,
      car.drawn,
      carView.tyres(car.drawn),
      origin: o,
      eye: camera.eye,
      night: _night,
      water: world,
      ground: world.surface,
      wetness: sky.wetness,
      rubs: collisions.rubs,
    );
    lamps.update(
      eye: camera.eye,
      ahead: camera.target - camera.eye,
      origin: o,
      road: world.south,
      s: s,
      car: car.drawn.position,
      night: _night,
      wetness: sky.wetness,
      inside: _inside,
      off: marks.unlit,
    );
    if (door.settle(world.south, world.height, streets.clearance)) {
      collisions.buildings.add(door, door.solid);
    }
    door.place(o, _night);
    _stageSign?.place(o, _lens?['sign'] ?? 0);
    trafficView.update(
      [...traffic.cars, ...oncoming.cars, ...streets.extraTrafficCars],
      o,
      _night,
    );
    _cost('cars');
    _show(canMove && phase == Phase.driving ? dt : 0);
    _hear(dt);
    _cost('rest');
  }

  double get _night => sky.night;

  /// Whether the picture is taken from the driver's seat.
  bool get _inside =>
      (camera.view == View.inside && phase == Phase.driving) ||
      (_lens?['inside'] ?? 0) > 0 ||
      (phase == Phase.opening && _filmInside);

  /// Metres from the middle of the right-hand lane, for tests.
  double get offCentre {
    final p = world.south.at(s);
    return (car.state.position - p.position).dot(p.right) -
        Autopilot.laneCentre(p);
  }

  /// The last solid thing touched and the speed just before, for tests.
  Solid? lastHit;
  double lastHitSpeed = 0;

  /// Gap between each drawn tyre and the ground under it, metres, for tests.
  List<double> get tyreGaps => [
    for (final v in carView.tyres(car.drawn))
      v.y - world.surface.sample(v.x, v.z, v.y).height,
  ];

  bool _backing = false;
  double _held = 0;

  /// With the automatic gearbox, holding the brake at a standstill backs up,
  /// and pressing the accelerator goes forward again.
  DriveInput _pedals(double dt, DriveInput i) {
    if (!car.automatic) {
      _backing = false;
      _held = 0;
      return i;
    }
    final v = car.state.speed;
    _held = i.brake > .5 && v.abs() < .4 ? _held + dt : 0;
    if (!_backing && _held > .35) _backing = true;
    if (_backing && i.throttle > .1 && v > -.6) _backing = false;
    car.reverse = _backing;
    // Do not apply power in the old direction during the gearbox cooldown.
    if ((_backing && car.state.gear != -1) ||
        (!_backing && car.state.gear < 1)) {
      return DriveInput(
        steer: i.steer,
        brake: math.max(i.throttle, i.brake),
        handbrake: i.handbrake,
      );
    }
    // Left alone on a hill, the car stays where it stopped.
    if (i.throttle == 0 && i.brake == 0 && v.abs() < .6) {
      return DriveInput(steer: i.steer, brake: .4, handbrake: i.handbrake);
    }
    if (!_backing) return i;
    return DriveInput(
      steer: i.steer,
      throttle: i.throttle > .1 ? 0 : i.brake * .6,
      brake: i.throttle > .1 ? i.throttle : 0,
      handbrake: i.handbrake,
    );
  }

  void _follow() {
    s = world.south.project(
      car.state.position.x,
      car.state.position.z,
      hint: s,
    );
  }

  DriveInput _autoInput(double dt, CarState state) {
    final input = autopilot.update(dt, state, s);
    final leg = journey.leg;
    if (leg != null && leg.stop && s >= leg.end) {
      return DriveInput(steer: input.steer, brake: .8);
    }
    return input;
  }

  void _legFrame(double dt, {bool photoTaken = false}) {
    final leg = journey.leg!;
    conditions.hour = leg.hourAt(journey.seconds + dt);
    journey.tick(
      dt,
      s: s,
      speed: car.state.speed,
      hour: conditions.hour,
      damage: damage.total,
      hit: collisions.hit == null ? null : car.state.impact,
      photoTaken: photoTaken,
    );
    if (journey.state != LegState.running) ui.showResult();
  }

  double _wreckFor = 0;
  // A saved wreck in Looks only or Off survives ordinary pauses and quits.
  // Only the wreck result offers recovery on resume, restart or quit.
  bool _wreckShown = false;

  /// Lets a finished car roll to a stop, so the driver sees what happened,
  /// then offers the way on.
  bool _wreck(double dt) {
    if (!car.mechanicalDamage || !damage.wrecked) {
      _wreckFor = 0;
      return false;
    }
    _wreckFor += dt;
    final still = car.state.velocity.length < 1.5;
    if (_wreckFor < 1.8 || !still && _wreckFor < 6) return false;
    _wreckFor = 0;
    _wreckShown = true;
    log.event('wrecked', {
      'into': lastHit?.name,
      's': s.round(),
      if (journey.leg != null) 'leg': journey.index + 1,
      'drive': ?ui.scenic.drive?.slug,
    });
    if (journey.state == LegState.running) {
      journey.fail('You wrecked the car');
      ui.showResult();
    } else {
      ui.showWreck();
    }
    return true;
  }

  double _sunk = 0, _wadeFor = 0, _deepest = 0;
  bool _coughed = false;

  /// Lets the car go down, so the driver sees it happen, then offers the way
  /// on, as after a crash.
  bool _drown(double dt) {
    if (!car.drowned) {
      _sunk = 0;
      return false;
    }
    _sunk += dt;
    final state = car.state, p = state.position;
    final top = world.waterAt(p.x, p.z);
    final under = top != null && p.y + .9 < top;
    // Under for a moment, or full and sitting on the bottom.
    final settled = state.flooded > .95 && state.velocity.length < .5;
    if (_sunk < 2.5 || !(under || settled) && _sunk < 12) return false;
    if (under && _sunk < 4.5) return false;
    log.event('drowned', {
      's': s.round(),
      'beach': ?_beach?.name,
      'seconds': _wadeFor.round(),
      if (journey.leg != null) 'leg': journey.index + 1,
      'drive': ?ui.scenic.drive?.slug,
    });
    _leaveBeach('drowned');
    _wadeFor = 0;
    _sunk = 0;
    _wreckShown = true;
    if (journey.state == LegState.running) {
      journey.fail('The car went under');
      ui.showResult();
    } else {
      ui.showWreck(drowned: true);
    }
    return true;
  }

  /// Notes a drive through water once it is over.
  void _wade(double dt) {
    final deep = car.state.wade;
    camera.sinking = car.drowned || car.state.flooded > .7 && deep > .7;
    if (deep > .12) {
      _wadeFor += dt;
      _deepest = math.max(_deepest, deep);
      _coughed = _coughed || car.coughing;
    } else if (_wadeFor > 0 && !car.drowned) {
      _leaveWater('drove');
    }
  }

  void _leaveWater(String how) {
    if (_wadeFor > 1) {
      log.event('waded', {
        'cm': (_deepest * 100).round(),
        'seconds': _wadeFor.round(),
        'coughed': _coughed,
        'out': how,
      });
    }
    _wadeFor = _deepest = 0;
    _coughed = false;
  }

  Beach? _beach;

  /// The beach the car is on, for tests.
  String? get beachName => _beach?.name;
  double _beachFor = 0, _beachFar = 0, _beachLeft = 0, _beachCheck = 0;

  /// Notes which beach the car is on, for how long and how far.
  void _onSand(double dt) {
    if (_beach != null) {
      _beachFor += dt;
      _beachFar += car.state.velocity.length * dt;
    }
    _beachCheck -= dt;
    if (_beachCheck > 0) return;
    _beachCheck = .5;
    final p = car.state.position;
    final sand = car.state.wheels.any(
      (w) =>
          w.grounded &&
          (w.surface == SurfaceKind.sand || w.surface == SurfaceKind.wetSand),
    );
    // A beach begins on sand. Its grassy patches still belong to it.
    final here = (sand || _beach != null) && p.y < 9
        ? world.beaches.at(p.x, p.z)
        : null;
    if (here == null) {
      _beachLeft += .5;
      // The car may leave the ground for a moment, or stand in the sea.
      if (_beach != null && _beachLeft > 6 && car.state.wade < .1) {
        _leaveBeach('drove');
      }
      return;
    }
    _beachLeft = 0;
    if (identical(here, _beach)) return;
    _leaveBeach('drove');
    _beach = here;
    log.event('beach', {'name': here.name});
  }

  void _leaveBeach(String how) {
    if (_beach case final beach?) {
      log.event('beach_left', {
        'name': beach.name,
        'seconds': _beachFor.round(),
        'metres': _beachFar.round(),
        'how': how,
      });
    }
    _beach = null;
    _beachFor = _beachFar = _beachLeft = 0;
  }

  void _rules(double dt) {
    if (_wreck(dt)) return;
    _wade(dt);
    _onSand(dt);
    if (_drown(dt)) return;
    final state = car.state, p = world.south.at(s);
    topSpeed = math.max(topSpeed, state.speed);
    final off = (state.position - p.position).dot(p.right).abs();
    // The last beach lies beside the end of the road.
    if (s > world.south.length - 70 && off < 30) {
      if (ui.tripAside) return ui.showScenicEnd(roadEnd: true);
      log.event('route_finished', {
        'minutes': ((time - _started) / 60).round(),
      });
      unawaited(drive(_opening, newDay: true));
      return;
    }
    if (!_foundSecret &&
        state.speed.abs() < 2.5 &&
        (door.far(state.position) ?? 1e9) < 26) {
      _foundSecret = true;
      onSecret?.call();
    }
    final overturned =
        Autopilot.rotate(state, const V3(0, 1, 0)).y < .25 &&
        state.speed.abs() < 1.5;
    final sand = state.wheels.any(
      (w) => w.surface == SurfaceKind.sand || w.surface == SurfaceKind.wetSand,
    );
    // Someone who reached the bottom of a cliff may drive around there. The
    // water has its own way of ending a drive.
    final fallen =
        state.position.y < p.position.y - 28 &&
        state.velocity.length < 1.5 &&
        !sand;
    _stuck = !car.drowned && (overturned || fallen || off > 1200)
        ? _stuck + dt
        : 0;
    if (_stuck > 2.2) {
      log.event('back_on_road', {
        'reason': overturned
            ? 'overturned'
            : fallen
            ? 'fell'
            : 'far',
        's': s.round(),
      });
      unawaited(drive(s));
    }
    final hit = collisions.hit;
    if (hit != null && hit != Solid.marker && state.impact > 3) {
      if (time - _hitAt > 4) {
        log.event('crash', {
          'into': hit.name,
          'mph': _mph(collisions.speedBefore),
          's': s.round(),
        });
      }
      _hitAt = time;
    }
    if (journey.leg != null) {
      _legFrame(dt);
      return;
    }
    if (ui.scenic.drive != null) {
      // The sun moves as slowly as it really does.
      conditions.hour = (conditions.hour + dt / 3600) % 24;
      ui.scenicFrame(dt, s);
      return;
    }
    _checkpoint += dt;
    if (_checkpoint > 12) {
      _checkpoint = 0;
      ui.checkpoint();
    }
  }

  double _hitAt = -99, _lit = -1;

  void _buttons() {
    if (ui.screen != UiScreen.driving) {
      controls.menu().forEach((key) => ui.onPad?.call(key));
    }
    ui.usingPad = controls.usingPad;
    if (phase != Phase.driving) {
      controls.clear();
      return;
    }
    if (controls.take(Press.pause)) ui.pause();
    if (controls.take(Press.travel)) ui.skipToNextPlace();
    if (controls.take(Press.photo)) {
      ui
        ..pause()
        ..open(UiScreen.photo);
    }
    if (controls.take(Press.camera)) {
      camera.next();
      log.event('camera', {'view': camera.view.name});
    }
    if (controls.take(Press.resetCar)) {
      log.event('back_on_road', {'reason': 'asked', 's': s.round()});
      unawaited(drive(s));
    }
    camera.lookBack = controls.lookBack;
  }

  /// Ground the camera must stay above. In and just outside a tunnel that is
  /// the roadway, not the hill on top.
  double? _floor(double x, double z) {
    final p = world.south.at(world.south.project(x, z, hint: s));
    if (p.kind == RoadKind.bridge || p.kind == RoadKind.tunnel) {
      return p.position.y;
    }
    for (final t in features.tunnels.all) {
      if (p.s > t.start - 90 && p.s < t.end + 30) return p.position.y;
    }
    return world.height(x, z);
  }

  void look(double dx, double dy) {
    camera
      ..turn += dx
      ..tilt = (camera.tilt + dy).clamp(-.35, .9);
  }

  void _look(double dt) {
    if (_film case final film? when phase == Phase.opening) {
      final shot = film.shot(car.drawn, driverEye: camera.driverEye);
      camera
        ..eye = shot.eye
        ..target = shot.target
        ..up = const V3(0, 1, 0)
        ..fov = shot.fov;
      sky.lens(shot.focus, shot.stop, 1, exposure: shot.exposure);
      return;
    }
    if (_lens case final c?) {
      camera
        ..eye = V3(c['ex']!, c['ey']!, c['ez']!)
        ..target = V3(c['tx']!, c['ty']!, c['tz']!)
        ..up = V3(c['ux'] ?? 0, c['uy'] ?? 1, c['uz'] ?? 0)
        ..fov = c['fov'] ?? 50;
      sky.lens(
        c['focus'] ?? 0,
        c['stop'] ?? 0,
        c['film'] ?? 1,
        exposure: c['light'] ?? 0,
      );
      return;
    }
    if (testCamera case (final eye, final target, final fov)?) {
      camera
        ..eye = eye
        ..target = target
        ..fov = fov;
      return;
    }
    final was = camera.view;
    if (phase == Phase.menu || _drivingOff) camera.view = View.roadside;
    if (phase == Phase.photo) {
      final c = car.drawn.position,
          d = 6.5 * photoZoom,
          a = camera.turn,
          t = camera.tilt.clamp(-.2, 1.3);
      var eye =
          c +
          V3(
            math.sin(a) * math.cos(t) * d,
            math.sin(t) * d + .7,
            math.cos(a) * math.cos(t) * d,
          );
      final g = world.height(eye.x, eye.z);
      if (g != null && eye.y < g + .3) eye = V3(eye.x, g + .3, eye.z);
      _photoEye = _photoEye + (eye - _photoEye) * math.min(1, dt * 7);
      camera
        ..eye = _photoEye
        ..target = c + const V3(0, .25, 0)
        ..up = const V3(0, 1, 0)
        ..fov = 46;
    } else if (phase != Phase.paused || camera.eye.length == 0) {
      camera.update(
        dt,
        car.drawn,
        _floor,
        world.south,
        s,
        water: world.waterAt,
      );
    }
    if (phase == Phase.menu || _drivingOff) camera.view = was;
  }

  Camera shot() {
    final o = world.origin;
    vm.Vector3 at(V3 v) => vm.Vector3(v.x - o.x, v.y, v.z - o.z);
    return PerspectiveCamera(
      position: at(camera.eye),
      target: at(camera.target),
      up: vm.Vector3(camera.up.x, camera.up.y, camera.up.z),
      fovRadiansY: camera.fov * math.pi / 180,
      fovFar: 70000,
    );
  }

  void _show(double drivingDt) {
    // The car driving behind the title is scenery. Keep the atlas and
    // chapter departures at the actual starting point of this trip.
    final at = phase == Phase.menu ? ui.saved ?? _opening : s;
    final p = world.south.at(at);
    final fwd = Autopilot.rotate(car.state, const V3(0, 0, -1));
    final here = car.state.position, off = here - p.position;
    ui
      ..offRoad =
          phase == Phase.driving && off.x * off.x + off.z * off.z > 22 * 22
          ? (x: here.x, z: here.z)
          : null
      ..s = at
      ..carHeading = phase == Phase.menu ? p.heading : math.atan2(fwd.x, -fwd.z)
      ..speed = car.state.speed
      ..rpm = car.state.rpm
      ..gear = car.state.gear
      ..speedLimit = p.speedLimit
      ..place = ui.placeAt(at).name
      ..advanceTrip(drivingDt);
  }

  void _hear(double dt) {
    final state = car.state, p = world.south.at(s);
    _surfCheck -= dt;
    if (_surfCheck < 0) {
      _surfCheck = .4;
      var near = 900.0;
      for (var a = 0.0; a < 6.2; a += .785) {
        for (final d in const [40.0, 90.0, 160.0, 260.0, 400.0]) {
          final h = world.height(
            state.position.x + math.cos(a) * d,
            state.position.z + math.sin(a) * d,
          );
          if (h != null && h < .2) near = math.min(near, d);
        }
      }
      _surf = near > 800 ? 0 : math.exp(-(near + state.position.y * 1.4) / 170);
    }
    var slip = 0.0, loose = 0.0, sand = 0.0;
    for (final w in state.wheels) {
      if (!w.grounded) continue;
      final hard =
          w.surface == SurfaceKind.asphalt ||
          w.surface == SurfaceKind.concrete ||
          w.surface == SurfaceKind.paint;
      if (hard) {
        slip = math.max(
          slip,
          ((w.slipAngle.abs() - .09) * 7).clamp(0, 1) +
              ((w.slipRatio.abs() - .14) * 3).clamp(0, 1),
        );
      } else if (w.surface == SurfaceKind.sand ||
          w.surface == SurfaceKind.wetSand) {
        if (state.wade < .05) sand += .25;
      } else {
        loose += .25;
      }
    }
    // Anti-lock brakes keep the tyres just short of sliding, which is silent in
    // the numbers above and loud in a real car.
    final v = state.velocity.length;
    if (state.brake > .3 && state.impact < 1 && v > 4 && loose + sand == 0) {
      final g = -state.acceleration.dot(state.velocity) / v / 9.81;
      slip = math.max(
        slip,
        ((g - .8) * .5).clamp(0, .6) * math.min(1, (v - 4) / 8),
      );
    }
    _sound
      ..rpm = state.rpm
      ..throttle = state.throttle
      ..speed = state.velocity.length
      ..tireSlip = math.min(1, slip)
      ..offRoad = loose
      ..sand = sand
      ..wading =
          (state.wade / .3).clamp(0, 1) *
          (state.velocity.length / 13).clamp(0, 1)
      ..under = (state.wade - .9).clamp(0, 1).toDouble()
      ..coughing = car.coughing
      ..splash = marks.splash
      ..impact = state.impact
      ..surf += (_surf - _sound.surf) * math.min(1, dt * 1.5)
      ..tunnel +=
          ((p.kind == RoadKind.tunnel ? 1 : 0) - _sound.tunnel) *
          math.min(1, dt * 5)
      ..rain = conditions.weather == Weather.rain ? 1 : 0
      ..masterVolume = ui.settings.volume * (phase == Phase.opening ? .45 : 1)
      ..insideCar =
          camera.view == View.inside || (phase == Phase.opening && _filmInside)
      ..paused =
          phase != Phase.driving && (phase != Phase.opening || _filmWaiting);
    audio.update(_sound, dt);
  }
}
