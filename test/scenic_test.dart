import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/game/journey.dart';
import 'package:highway1/ui/model.dart';
import 'package:highway1/ui/store_memory.dart';

class Log implements GameLog {
  final events = <Map<String, Object?>>[];
  @override
  void event(String name, [Map<String, Object?> details = const {}]) =>
      events.add({'event': name, ...details});
  List<Map<String, Object?>> of(String name) => [
    for (final e in events)
      if (e['event'] == name) e,
  ];
}

/// Someone with a dented car, a destination and a picture, partway down.
Future<MemoryStore> withTrip() async {
  final store = MemoryStore()..values['controls'] = 'seen';
  final m = GameUiModel(store: store, features: previewRoute)
    ..onCaptureThumbnail = (() async => 'data:image/jpeg;base64,AAAA')
    ..start(12345)
    ..updateDamageSnapshot('[[1,2,3]]', .4);
  m
    ..navigateTo(m.tripPlaceNamed('Santa Cruz')!)
    ..pause();
  await Future<void>.delayed(Duration.zero); // the picture
  return store;
}

Map<String, String> trips(MemoryStore store) => {
  for (final e in store.values.entries)
    if (e.key != 'scenic') e.key: e.value,
};

/// Drives to [at] in one step, as far as the drive can tell.
void roll(GameUiModel m, double at, [double seconds = 1]) {
  m
    ..s = at
    ..scenicFrame(seconds, at)
    ..advanceTrip(seconds);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the drives follow each other down the road', () {
    var before = 0.0;
    for (final d in scenicDrives(previewRoute)) {
      expect(d.start, greaterThanOrEqualTo(before), reason: d.title);
      expect(d.end, greaterThan(d.start), reason: d.title);
      expect(d.minutes, inInclusiveRange(2, 12), reason: d.title);
      expect(d.brief.length, lessThan(80), reason: d.title);
      before = d.end;
    }
    expect(before, lessThanOrEqualTo(previewRoute.places.last.s));
  });

  test('the end of a drive offers the next one, and the road goes on', () {
    final log = Log();
    final m = GameUiModel(store: MemoryStore(), log: log);
    final drives = m.scenic.drives;
    m.travelToDrive(1);
    expect(m.s, drives[1].start);
    expect(m.arrival?.name, drives[1].title);
    // The map leads to the end, and nothing offers to skip the drive itself.
    expect(m.guidance.targetS, drives[1].end);
    expect(m.offer, isNull);
    roll(m, drives[1].end - 5, 300);
    expect(m.offer, isNull);
    m.skipToNextPlace();
    expect(m.scenic.index, 1);

    roll(m, drives[1].end + 1);
    expect(m.screen, isNot(UiScreen.scenicEnd));
    expect(m.offer?.toPlace.name, drives[2].title);
    expect(m.guidance.hasRoute, isFalse);
    expect(log.of('scenic_done').single, {
      'event': 'scenic_done',
      'drive': drives[1].slug,
      'run': 'one',
      'again': false,
      'seconds': 301,
    });
    // Nobody has to take it.
    roll(m, drives[1].end + 900);
    expect(m.offer, isNotNull);
    m.skipToNextPlace();
    expect(m.scenic.index, 2);
    expect(m.s, drives[2].start);
    expect(m.offer, isNull);
    expect(log.of('scenic_next').single, {
      'event': 'scenic_next',
      'from': drives[1].slug,
      'to': drives[2].slug,
      'run': 'one',
      'after': 900,
    });
    // Skipping a quiet stretch and choosing a place mean what they meant.
    expect(log.of('skip'), isEmpty);
    expect(log.of('destination'), isEmpty);
    expect(
      [for (final e in log.of('scenic_start')) e['how']],
      ['list', 'offer'],
    );
  });

  test('after the last drive on its own, the first is offered', () {
    final m = GameUiModel(store: MemoryStore());
    final last = m.scenic.drives.length - 1;
    m.travelToDrive(last);
    roll(m, m.scenic.drives[last].end);
    expect(m.screen, isNot(UiScreen.scenicEnd));
    expect(m.offer?.toPlace.name, m.scenic.drives.first.title);
    expect(m.offer?.goingSouth, isFalse);
  });

  test('rolling on into the next drive starts it', () {
    final log = Log();
    final m = GameUiModel(store: MemoryStore(), log: log);
    final drives = m.scenic.drives;
    m.travelToDrive(3);
    roll(m, drives[3].end);
    roll(m, drives[4].start - 1);
    expect(m.scenic.index, 3);
    roll(m, drives[4].start + 1);
    expect(m.scenic.index, 4);
    expect(m.scenic.passed, isFalse);
    expect(m.arrival?.name, drives[4].title);
    expect(log.of('scenic_start').last['how'], 'road');
  });

  test('all of them run through to the closing sheet', () {
    final log = Log();
    final m = GameUiModel(
      store: MemoryStore()..values['controls'] = 'seen',
      log: log,
    );
    final drives = m.scenic.drives;
    m.travelToDrive(0, all: true);
    for (final (i, d) in drives.indexed) {
      expect(m.scenic.index, i);
      expect(m.s, d.start);
      expect(m.screen, UiScreen.driving);
      roll(m, d.end, 100);
      if (i < drives.length - 1) m.skipToNextPlace();
    }
    expect(m.screen, UiScreen.scenicEnd);
    expect(m.offer, isNull);
    expect(m.scenic.total, drives.length * 100);
    expect(log.of('scenic_done'), hasLength(drives.length));
    expect(log.of('scenic_all_done').single['seconds'], drives.length * 100);
    expect(log.of('scenic_left'), isEmpty);
    // Escape keeps driving. The end of the road closes for good.
    m.back();
    expect(m.screen, UiScreen.driving);
    m
      ..showScenicEnd(roadEnd: true)
      ..back();
    expect(m.screen, UiScreen.start);
    expect(m.scenic.drive, isNull);
  });

  test('a saved trip is left exactly as it was', () async {
    final store = await withTrip(), log = Log();
    final m = GameUiModel(store: store, features: previewRoute, log: log);
    final before = trips(store), visited = {...m.visitedPlaces};
    expect(m.activeTrip?.picture, endsWith('AAAA'));
    var back = 0;
    m
      ..onTripBack = (() => back++)
      ..onCaptureThumbnail = (() async => 'data:image/jpeg;base64,BBBB')
      ..travelToDrive(0, all: true);
    expect(m.destination, isNull);
    for (final d in m.scenic.drives.take(3)) {
      for (var s = d.start; s < d.end; s += 100) {
        roll(m, s, 5);
      }
      m.updateDamageSnapshot('[[9,9,9]]', .9);
      m.checkpoint();
      expect(await m.saveTrip(how: 'manual', capturePicture: true), isFalse);
      m
        ..pause()
        ..resume()
        ..showWreck()
        ..restart();
      expect(m.scenic.drive, d, reason: 'a wreck does not end a drive');
      roll(m, d.end);
      m.skipToNextPlace();
    }
    expect(log.of('arrived'), isNotEmpty);
    expect(trips(store), before);
    m.quit();
    expect(back, 1);
    expect(trips(store), before);
    expect(m.saved, 12345);
    expect(m.visitedPlaces, visited);
    expect(m.currentDamageJson, '[[1,2,3]]');
    expect(m.currentDamageTotal, .4);
    expect(m.destination?.name, 'Santa Cruz');
    // The next save of the trip has nothing of the drives in it either.
    m
      ..loadTrip(0)
      ..pause();
    final now = GameUiModel(store: store, features: previewRoute).activeTrip!;
    expect(now.s, 12345);
    expect(now.damage, '[[1,2,3]]');
    expect(now.destination, 'Santa Cruz');
  });

  test('without a saved trip, none appears', () {
    final store = MemoryStore()..values['controls'] = 'seen';
    final m = GameUiModel(store: store)..travelToDrive(2);
    roll(m, m.scenic.drives[2].end);
    m
      ..pause()
      ..quit();
    expect(m.continueTrip, isNull);
    expect(m.saved, isNull);
    expect(m.trips.nonNulls, isEmpty);
    expect(store.values.keys, isNot(contains('save.1')));
  });

  test(
    'a chapter gives its light back when another trip is taken up',
    () async {
      for (final leave in <void Function(GameUiModel)>[
        (m) => m.loadTrip(0),
        (m) => m.startNewTrip(1),
      ]) {
        final m = GameUiModel(store: await withTrip(), features: previewRoute);
        var given = 0;
        m
          ..onLeaveLeg = (() => given++)
          ..startLeg(0);
        expect(m.journey.leg, isNotNull);
        leave(m);
        expect(m.journey.leg, isNull);
        expect(given, 1);
      }
    },
  );

  test('the sign names the drive until it is over', () {
    final m = GameUiModel(store: MemoryStore(), features: previewRoute)
      ..travelToDrive(2);
    final drive = m.scenic.drives[2];
    expect(m.sign, drive.title);
    roll(m, drive.end + 50);
    expect(m.sign, m.place);
    m.quit();
    expect(m.sign, m.place);
  });

  test('the hidden door is kept, and nothing else', () async {
    final store = await withTrip();
    final m = GameUiModel(store: store, features: previewRoute)
      ..travelToDrive(4);
    roll(m, m.scenic.drives[4].start + 500);
    m.journey.findSecret();
    m.quit();
    final now = GameUiModel(store: store, features: previewRoute);
    expect(now.journey.secret, isTrue);
    expect(now.activeTrip!.s, 12345);
    expect(now.activeTrip!.visited, isNot(contains('Rocky Creek Bridge')));
  });

  test('time and weather are given back once, however it is left', () async {
    for (final leave in <void Function(GameUiModel)>[
      (m) => m.quit(),
      (m) => m.jumpTo(m.tripPlaceNamed('Lucia')!),
      (m) => m.travelByMap(m.tripPlaceNamed('Lucia')!),
      (m) => m.loadTrip(0),
      (m) => m.startNewTrip(1),
      (m) => m.travelToLeg(0),
      (m) => m.startLeg(0),
    ]) {
      final log = Log();
      final m = GameUiModel(
        store: await withTrip(),
        features: previewRoute,
        log: log,
      );
      var given = 0, car = 0;
      m
        ..onLeaveLeg = (() => given++)
        ..onTripBack = (() => car++)
        ..travelToDrive(1);
      expect(m.part, m.scenic.drives[1]);
      m
        ..pause()
        ..resume();
      expect((given, car), (0, 0));
      leave(m);
      expect((given, car), (1, 1));
      expect(m.scenic.drive, isNull);
      expect(m.tripAside, isFalse);
      expect(log.of('scenic_left'), hasLength(1));
      expect(log.of('scenic_left').single['drive'], 'devils-slide');
    }
  });

  test('going to another drive keeps the trip aside', () async {
    final log = Log();
    final m = GameUiModel(
      store: await withTrip(),
      features: previewRoute,
      log: log,
    );
    var given = 0;
    m
      ..onLeaveLeg = (() => given++)
      ..travelToDrive(1)
      ..pause()
      ..open(UiScreen.scenic)
      ..travelToDrive(5);
    expect(given, 0);
    expect(m.scenic.index, 5);
    expect(log.of('scenic_left').single['how'], 'list');
    expect(log.of('scenic_list').single, {
      'event': 'scenic_list',
      'from': 'pause',
      'done': 0,
    });
    m.quit();
    expect(given, 1);
    expect(m.destination?.name, 'Santa Cruz');
  });

  test('finished drives are remembered outside the trips', () {
    final store = MemoryStore(), log = Log();
    final m = GameUiModel(store: store, log: log);
    for (final i in [4, 1]) {
      m.travelToDrive(i);
      roll(m, m.scenic.drives[i].end);
    }
    m.travelToDrive(0);
    final again = GameUiModel(store: store, log: log);
    expect(again.scenic.done, {'bixby-creek-bridge', 'devils-slide'});
    again.travelToDrive(1);
    expect(log.of('scenic_start').last['again'], isTrue);
    // Names of drives that no longer exist, or never did.
    store.values['scenic'] = 'devils-slide,,atlantis';
    expect(GameUiModel(store: store).scenic.done, {'devils-slide'});
  });

  test('a first drive explains the controls', () {
    final m = GameUiModel(store: MemoryStore())..travelToDrive(4);
    expect(m.firstDrive, isTrue);
    m.back();
    expect(m.screen, UiScreen.driving);
    expect(m.scenic.index, 4);
  });

  test('importing over the empty trip ends a scenic drive', () async {
    final json = GameUiModel(
      store: await withTrip(),
      features: previewRoute,
    ).exportTripJson(0);
    final m = GameUiModel(store: MemoryStore(), features: previewRoute)
      ..travelToDrive(1)
      ..pause()
      ..importTripJson(json);
    expect(m.screen, UiScreen.start);
    expect(m.scenic.drive, isNull);
    expect(m.saved, 12345);
    expect(m.currentDamageJson, '[[1,2,3]]');
  });
}
