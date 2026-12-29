import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/game/journey.dart';
import 'package:highway1/ui/game_ui.dart';
import 'package:highway1/ui/store_memory.dart';

import 'ui_test.dart' show loadFonts, press, showUi;

class _RecordingLog implements GameLog {
  final events = <(String, Map<String, Object?>)>[];
  @override
  void event(String name, [Map<String, Object?> details = const {}]) {
    events.add((name, Map<String, Object?>.from(details)));
  }

  Iterable<Map<String, Object?>> of(String name) =>
      events.where((e) => e.$1 == name).map((e) => e.$2);
}

class _FakeRoad implements RoadModel {
  _FakeRoad({required this.length, this.curvatureAt});
  @override
  final double length;
  final double Function(double s)? curvatureAt;

  @override
  RoadPoint at(double s) => RoadPoint(
    s: s,
    position: V3(50000, 10, -180000 + s),
    heading: math.pi, // Southbound = +z.
    grade: 0,
    curvature: curvatureAt?.call(s) ?? 0,
    bank: 0,
    lanesSouth: 1,
    lanesNorth: 1,
    laneWidth: 3.6,
    shoulder: 1.5,
    speedLimit: 24.5, // ~55 mph
    kind: RoadKind.open,
    divided: false,
  );

  @override
  double project(double x, double z, {double? hint}) =>
      (z + 180000).clamp(0.0, length).toDouble();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  test('generated atlas binary parses cleanly and stays under 6 MB', () {
    final dir = Directory('assets/atlas');
    expect(dir.existsSync(), isTrue);
    var totalBytes = 0;
    for (final f in dir.listSync(recursive: true).whereType<File>()) {
      totalBytes += f.lengthSync();
    }
    expect(totalBytes, lessThan(6 * 1024 * 1024));

    final bytes = File('assets/atlas/atlas.bin').readAsBytesSync();
    final atlas = AtlasData.parse(bytes);
    expect(atlas.coastCoarse.length, greaterThan(200));
    expect(atlas.coastFine.length, greaterThan(atlas.coastCoarse.length));
    expect(atlas.islandsFine.length, greaterThan(10));
    expect(atlas.highwayFine.length, greaterThan(10000));
    expect(atlas.sideRoadCells.length, greaterThan(50));
    expect(atlas.intersections.length, greaterThan(100));
    expect(atlas.towns.length, greaterThanOrEqualTo(15));
    expect(atlas.places.length, greaterThanOrEqualTo(25));
    expect(atlas.landmarks.length, greaterThanOrEqualTo(10));

    final sf = atlas.placeNamed('San Francisco');
    final hmb = atlas.placeNamed('Half Moon Bay');
    final bixby = atlas.placeNamed('Bixby Creek Bridge');
    expect(sf, isNotNull);
    expect(hmb, isNotNull);
    expect(bixby, isNotNull);

    // The photo stop is on the approach. The pin is on the span.
    final span = atlas.structures.singleWhere((st) => st.name == bixby!.name);
    expect(bixby!.s, lessThan(span.s0));
    final pos = atlas.worldAtS(span.midS);
    expect((pos.x - bixby.x).abs(), lessThan(40));
    expect((pos.z - bixby.z).abs(), lessThan(40));

    final island = atlas.placeNamed('Alcatraz')!;
    expect(island.x, greaterThan(atlas.worldAtS(island.s).x + 1000));
    expect(
      atlas.placeNamed('Marin Headlands')!.s,
      lessThan(atlas.placeNamed('Golden Gate Bridge')!.s),
    );
    expect(atlas.placeNamed('Lake Street')!.s, greaterThan(0));
    for (final p in atlas.places) {
      expect(File(p.assetPath).existsSync(), isTrue, reason: p.name);
    }

    // Side roads exist around San Francisco and Half Moon Bay.
    final sfRoads = atlas
        .sideRoadsInBox(sf!.x - 1000, sf.z - 1000, sf.x + 1000, sf.z + 1000)
        .toList();
    expect(sfRoads, isNotEmpty);
  });

  test('guidance works southbound and northbound with wrong-way, cross streets, bends and arrival', () {
    final atlas = AtlasData.parse(
      File('assets/atlas/atlas.bin').readAsBytesSync(),
    );
    final bend = atlas.placeNamed('San Gregorio')!.s + 1000;
    final road = _FakeRoad(
      length: atlas.routeLength,
      curvatureAt: (s) => (s > bend && s < bend + 300) ? 0.022 : 0.0,
    );
    final nav = TripNavigator(places: atlas.places, atlas: atlas, road: road);
    final hmb = atlas.placeNamed('Half Moon Bay')!;
    final monterey = atlas.placeNamed('Monterey')!;

    // 1. Southbound: start near San Francisco, route to Half Moon Bay.
    nav.destination = hmb;
    nav.resetPass(1000);
    final southOk = nav.evaluate(s: 1000, carHeading: math.pi);
    expect(southOk.guidance.hasRoute, isTrue);
    expect(southOk.guidance.goingSouth, isTrue);
    expect(southOk.guidance.wrongWay, isFalse);
    expect(southOk.guidance.targetName, 'Half Moon Bay');
    expect(southOk.guidance.remainingMetres, closeTo(hmb.s - 1000, 1));
    expect(southOk.guidance.etaSeconds, greaterThan(600));

    // Turn north while routing south -> "Turn around when it is safe".
    final southWrong = nav.evaluate(s: 1000, carHeading: 0.0);
    expect(southWrong.guidance.wrongWay, isTrue);
    expect(southWrong.guidance.instruction, 'Turn around when it is safe');
    expect(southWrong.guidance.cueKind, CueKind.turnAround);

    // Turn back south -> wrong-way clears.
    final southFixed = nav.evaluate(s: 1000, carHeading: math.pi);
    expect(southFixed.guidance.wrongWay, isFalse);

    // The highway continues past cross streets without a turn.
    final street = atlas.intersections.firstWhere(
      (e) => e.name == 'Myrtle Street',
      orElse: () => atlas.intersections.first,
    );
    final quiet = TripNavigator(
      places: atlas.places,
      atlas: atlas,
      road: _FakeRoad(length: atlas.routeLength, curvatureAt: (_) => 0.010),
    );
    for (final direction in [math.pi, 0.0]) {
      final cue = quiet
          .evaluate(s: street.s - 80, carHeading: direction)
          .guidance;
      expect(cue.instruction, isNot(contains(street.name)));
      expect(cue.cueKind, isNot(anyOf(CueKind.leftBend, CueKind.rightBend)));
    }

    // Sharp bend detection southbound -> right bend (open rural coast heading to Monterey).
    nav.destination = monterey;
    final bendSouth = nav.evaluate(s: bend - 150, carHeading: math.pi);
    expect(bendSouth.guidance.cueKind, CueKind.rightBend);
    nav.destination = hmb;

    // Approaching a named structure (Tom Lantos Tunnel) southbound.
    final tunnel = atlas.structures.firstWhere(
      (s) => s.kind == StructureKind.tunnel,
    );
    final beforeTunnel = nav.evaluate(s: tunnel.s0 - 300, carHeading: math.pi);
    expect(beforeTunnel.guidance.cueKind, CueKind.tunnel);
    expect(beforeTunnel.guidance.instruction, contains(tunnel.name));

    // Arrival at Half Moon Bay southbound.
    final arriveSouth = nav.evaluate(s: hmb.s - 100, carHeading: math.pi);
    expect(arriveSouth.arrivedAtDestination, isTrue);

    // 2. Northbound: start near Big Sur, route north to Monterey.
    final bigSur = atlas.placeNamed('Big Sur Village')!;
    nav.destination = monterey;
    nav.resetPass(bigSur.s);
    final northOk = nav.evaluate(s: bigSur.s, carHeading: 0.0);
    expect(northOk.guidance.hasRoute, isTrue);
    expect(northOk.guidance.goingSouth, isFalse);
    expect(northOk.guidance.wrongWay, isFalse);
    expect(northOk.guidance.targetName, 'Monterey');
    expect(northOk.guidance.remainingMetres, closeTo(bigSur.s - monterey.s, 1));

    // Facing south while routing north -> wrong way!
    final northWrong = nav.evaluate(s: bigSur.s, carHeading: math.pi);
    expect(northWrong.guidance.wrongWay, isTrue);
    expect(northWrong.guidance.instruction, 'Turn around when it is safe');

    // Sharp bend flips to left bend when approaching northbound!
    nav.destination = atlas.placeNamed('San Francisco')!;
    final bendNorth = nav.evaluate(s: bend + 450, carHeading: 0.0);
    expect(bendNorth.guidance.cueKind, CueKind.leftBend);

    // Arrival northbound.
    nav.destination = monterey;
    final arriveNorth = nav.evaluate(s: monterey.s + 120, carHeading: 0.0);
    expect(arriveNorth.arrivedAtDestination, isTrue);
  });

  test(
    'shorter days offers skip when next place is > 5 minutes away (both ways)',
    () {
      final atlas = AtlasData.parse(
        File('assets/atlas/atlas.bin').readAsBytesSync(),
      );
      final road = _FakeRoad(length: atlas.routeLength);
      final nav = TripNavigator(places: atlas.places, atlas: atlas, road: road);

      final sg = atlas.placeNamed('San Gregorio')!;
      final pp = atlas.placeNamed('Pigeon Point')!;
      final carmel = atlas.placeNamed('Carmel-by-the-Sea')!;
      final midway = atlas.placeNamed('Santa Cruz')!;
      expect(nav.preferMap(pp.s, carmel.s), isTrue);
      expect(nav.preferMap(carmel.s, pp.s), isTrue);
      expect(nav.preferMap(midway.s, carmel.s), isTrue);
      expect(nav.preferMap(midway.s, pp.s), isTrue);
      expect(nav.preferMap(sg.s, pp.s), isFalse);
      final resSouth = nav.evaluate(s: pp.s, carHeading: math.pi);
      expect(resSouth.guidance.skipOffer!.toPlace.name, carmel.name);
      expect(resSouth.guidance.skipOffer!.arriveS, closeTo(carmel.s - 360, 1));
      final resNorth = nav.evaluate(s: carmel.s, carHeading: 0);
      expect(resNorth.guidance.skipOffer!.toPlace.name, pp.name);
      expect(resNorth.guidance.skipOffer!.arriveS, greaterThan(pp.s));
      nav.destination = atlas.placeNamed('Santa Cruz');
      expect(
        nav
            .evaluate(s: pp.s, carHeading: math.pi)
            .guidance
            .skipOffer!
            .toPlace
            .name,
        'Santa Cruz',
      );
      nav.destination = null;

      // Close to a town -> no skip offered.
      final nearTown = nav.evaluate(s: pp.s - 1000, carHeading: math.pi);
      expect(nearTown.guidance.skipOffer, isNull);

      // Inside an active story chapter -> no skip offered.
      final inStory = nav.evaluate(
        s: sg.s + 500,
        carHeading: math.pi,
        activeLeg: Journey().legs[3],
      );
      expect(inStory.guidance.skipOffer, isNull);
    },
  );

  test('a chapter across the bay starts only after atlas travel', () {
    final store = MemoryStore()
      ..values.addAll({
        'controls': 'seen',
        for (var i = 1; i <= 4; i++) 'leg.$i': '235',
      });
    final m = GameUiModel(features: previewRoute, store: store);
    final start = m.journey.legs[3].end;
    final next = m.journey.legs[4].start;
    TravelPlan? plan;
    m
      ..start(start)
      ..checkpoint()
      ..onTravel = (p) => plan = p;
    m.travelToLeg(4);
    expect(m.screen, UiScreen.travel);
    expect(plan!.fromS, start);
    expect(plan!.toS, next);
    expect(m.journey.leg, isNull);
    m.completeTravel();
    expect(m.screen, UiScreen.driving);
    expect(m.s, next);
    expect(m.journey.index, 4);
    expect(m.journey.seconds, 0);
    expect(m.saved, start);
  });

  testWidgets('a story map at Wilder Ranch keeps the Santa Cruz goal', (
    t,
  ) async {
    final m = GameUiModel(
      store: MemoryStore()
        ..values.addAll({
          'controls': 'seen',
          for (var i = 1; i <= 4; i++) 'leg.$i': '235',
        }),
    )..startLeg(4);
    m.toggleAtlas();
    await showUi(t, m, const Size(390, 844));
    expect(find.text('Santa Cruz'), findsWidgets);
    expect(find.text('Go there now'), findsNothing);
    await t.tap(find.text('Resume chapter'));
    await t.pumpAndSettle();
    expect(m.screen, UiScreen.driving);
    expect(m.journey.index, 4);
    expect(m.s, m.journey.legs[4].start);
    await t.pumpWidget(const SizedBox());
  });

  test('ten coastal stretches stay anchored even when Marin shifts s', () {
    final shifted = [
      for (final p in previewRoute.places)
        TripPlace(name: p.name, s: p.s + 8500, description: p.description),
    ];
    final stretches = computeStretches(
      shifted,
      previewRoute.places.last.s + 8500,
    );
    expect(stretches.length, 10);
    expect(stretches.first.name, 'Golden Gate');
    expect(
      stretches.first.endS,
      closeTo(previewRoute.placeNamed('San Francisco').s + 8500, 1),
    );
    expect(stretches.last.name, 'San Simeon & Hearst Castle');
    for (var i = 1; i < stretches.length; i++) {
      expect(
        stretches[i].startS,
        greaterThanOrEqualTo(stretches[i - 1].startS),
      );
    }
  });

  test('3-slot saves, legacy migration, corrupted old saves, and JSON export/import', () {
    // 1. Legacy single-slot save migrates cleanly into Slot 1 without deleting legacy keys.
    final legacyStore = MemoryStore()
      ..values.addAll({
        'position': '42896',
        'leg.1': '210.5',
        'leg.2': 'NaN',
        'leg.3': '195',
        'leg.4': '-12',
        'secret': '221B',
        'colour': 'blue',
        'bodywork': '[["rail",12,0,0,-2,0,0,1,0.5]]',
      });
    final log = _RecordingLog();
    final m = GameUiModel(store: legacyStore, log: log);
    expect(m.trips[0], isNotNull);
    expect(m.trips[1], isNull);
    expect(m.trips[2], isNull);
    expect(m.continueTrip?.s, 42896);
    expect(m.journey.stamps, 2);
    expect(m.journey.secret, isTrue);
    expect(m.trips[0]!.damageTotal, greaterThan(0));
    expect(legacyStore.read('position'), '42896');

    // 2. Start a second independent trip in Slot 2 and save it.
    m.startNewTrip(1, at: 125000);
    if (m.firstDrive) m.back();
    m
      ..s = 126500
      ..advanceTrip(95);
    m.checkpoint();
    expect(m.trips[1], isNotNull);
    expect(m.trips[1]!.s, 126500);
    expect(m.trips[1]!.timePlayed, closeTo(95, 1));
    expect(log.of('save'), isNotEmpty);

    // 3. Reload from store -> both Slot 1 and Slot 2 survive!
    final reloaded = GameUiModel(store: legacyStore, log: log);
    expect(reloaded.trips[0]?.s, 42896);
    expect(reloaded.trips[1]?.s, 126500);
    expect(reloaded.trips[2], isNull);

    // 4. Export Slot 1 and import into Slot 3.
    final exported = reloaded.exportTripJson(0);
    final imported = reloaded.importTripJson(exported, targetSlot: 2);
    expect(imported.slot, 2);
    expect(imported.s, 42896);
    expect(imported.secret, isTrue);
    expect(reloaded.trips[2]?.s, 42896);

    // 5. Importing a legacy-format JSON save works too.
    final legacyImported = reloaded.importTripJson(
      '{"position": 215988, "leg.1": 200, "colour": "red"}',
      targetSlot: 2,
    );
    expect(legacyImported.s, 215988);
    expect(legacyImported.stamps, 1);

    // 6. Invalid JSON throws clear FormatException and never wipes existing slots.
    expect(
      () => reloaded.importTripJson('not json', targetSlot: 2),
      throwsFormatException,
    );
    expect(
      () => reloaded.importTripJson('{"foo":"bar"}', targetSlot: 2),
      throwsFormatException,
    );
    expect(reloaded.trips[2]?.s, 215988);

    // 7. Load Slot 0 -> logs 'load' and restores its state.
    reloaded.loadTrip(0);
    expect(log.of('load').last['slot'], 1);
    expect(reloaded.s, 42896);

    // 8. Delete Slot 1 -> slot becomes empty while others remain intact.
    reloaded.deleteTrip(1);
    expect(reloaded.trips[1], isNull);
    expect(reloaded.trips[0], isNotNull);
    expect(reloaded.trips[2], isNotNull);
  });

  testWidgets(
    'atlas, navigation, arrivals, skip, trips UI and log events across 4 sizes',
    (t) async {
      final atlas = AtlasData.parse(
        File('assets/atlas/atlas.bin').readAsBytesSync(),
      );
      for (final size in const [
        Size(3440, 1440),
        Size(1720, 720),
        Size(844, 390),
        Size(390, 844),
      ]) {
        final store = MemoryStore()..values['controls'] = 'seen';
        final log = _RecordingLog();
        final m = GameUiModel(
          store: store,
          features: RoadFeatures(
            places: [
              for (final p in atlas.places)
                RoadPlace(p.s, p.name, p.description),
            ],
            bridges: previewRoute.bridges.all,
          ),
          atlas: atlas,
          log: log,
        );
        await showUi(t, m, size);

        // Start driving from Half Moon Bay, navigate to Santa Cruz.
        final hmb = m.tripPlaceNamed('Half Moon Bay')!;
        final sc = m.tripPlaceNamed('Santa Cruz')!;
        m.start(hmb.s);
        await t.pumpAndSettle();
        m.navigateTo(sc);
        await t.pumpAndSettle();

        // From one driving frame, driver sees where they are, where they're going, and how far.
        expect(find.textContaining('Half Moon Bay'), findsWidgets);
        expect(find.textContaining('Santa Cruz'), findsWidgets);
        expect(log.of('destination').last['place'], 'Santa Cruz');
        expect(log.of('destination').last['how'], 'drive');

        // The entire map, including the labels and tap target, grows on
        // the large desktop without increasing the area of road shown.
        final map = t.getRect(find.byType(RouteStrip));
        final expectedSize = switch (size.width) {
          3440 => const Size(344, 238) * 1.6,
          1720 => const Size(286, 196),
          844 => const Size(228, 142),
          _ => const Size(168, 124),
        };
        expect(map.width, closeTo(expectedSize.width, .1));
        expect(map.height, closeTo(expectedSize.height, .1));
        if (size.width == 3440) {
          await t.tapAt(map.topRight + const Offset(-12, 12));
          await t.pumpAndSettle();
          expect(m.screen, UiScreen.atlas);
          m.back();
          await t.pumpAndSettle();
        }

        // Press M -> full-screen Atlas opens & logs map{open:true}; progress bar visible.
        await press(t, LogicalKeyboardKey.keyM);
        expect(m.screen, UiScreen.atlas);
        expect(
          find.text(size.width < 460 ? 'Atlas' : 'Highway 1 Atlas'),
          findsOneWidget,
        );
        expect(find.byType(CoastProgressBar), findsOneWidget);
        expect(log.of('map').last['open'], isTrue);

        // Press M again -> closes Atlas & logs map{open:false}; progress bar hidden while driving.
        await press(t, LogicalKeyboardKey.keyM);
        expect(m.screen, UiScreen.driving);
        expect(log.of('map').last['open'], isFalse);
        expect(find.byType(CoastProgressBar), findsNothing);

        // Drive into Pigeon Point -> Arrival title appears once with progress bar & logs 'arrived'.
        final pp = m.tripPlaceNamed('Pigeon Point')!;
        m
          ..s = pp.s
          ..advanceTrip(0.5)
          ..update();
        await t.pump(const Duration(milliseconds: 600));
        expect(m.visitedPlaces.contains('Pigeon Point'), isTrue);
        expect(
          log.of('arrived').any((e) => e['place'] == 'Pigeon Point'),
          isTrue,
        );
        expect(find.byType(CoastProgressBar), findsOneWidget);

        // Trigger Skip to the next place -> logs 'skip' and arrives just outside next place.
        m
          ..s = pp.s + 600
          ..clearDestination()
          ..advanceTrip(0.1)
          ..update();
        await t.pump();
        expect(m.guidance.skipOffer, isNotNull);
        m.toggleAtlas();
        await t.pumpAndSettle();
        final go = find.text('Go there now'), drive = find.text('Drive there');
        expect(t.getCenter(go).dx, lessThan(t.getCenter(drive).dx));
        m.back();
        m.skipToNextPlace();
        await t.pumpAndSettle();
        expect(log.of('skip'), isNotEmpty);

        // Pause shows CoastProgressBar and Save button.
        m.pause();
        await t.pumpAndSettle();
        expect(find.byType(CoastProgressBar), findsOneWidget);
        expect(find.text('Save'), findsOneWidget);

        // Open Saved trips -> shows slots and Delete confirmation question.
        m.open(UiScreen.trips);
        await t.pumpAndSettle();
        expect(find.text('Saved trips'), findsOneWidget);
        expect(find.text('Import save'), findsOneWidget);
        expect(t.takeException(), isNull, reason: 'No overflow at $size');

        await t.pumpWidget(const SizedBox());
      }
    },
  );
}
