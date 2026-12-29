import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/game/journey.dart';
import 'package:highway1/ui/model.dart';
import 'package:highway1/ui/store_memory.dart';

class _Store extends MemoryStore {
  String? fail;
  @override
  void write(String key, String value) {
    if (fail == key) throw StateError('Full');
    super.write(key, value);
  }
}

void main() {
  final route = previewRoute;
  final lake = route.placeNamed('Lake Street').s;
  final bay = route.placeNamed('Half Moon Bay').s;
  final bridge = route.placeNamed('Golden Gate Bridge').s;
  late _Store store;
  GameUiModel open() => GameUiModel(features: route, store: store);
  setUp(() => store = _Store()..write('controls', 'seen'));

  for (final gate in [false, true]) {
    final station = gate ? bridge : bay - lake;
    final ground = gate ? bridge : bay;
    final key = gate ? 'position.gate' : 'position';
    final file = jsonEncode({
      'v': gate ? 2 : 1,
      's': station,
      'place': 'Half Moon Bay',
      'secret': true,
      'visited': ['Pacifica'],
      'storyTimes': [209],
      'destination': 'Monterey',
      'damage': '[1]',
    });

    test('$key survives failed conversion, retry and checkpoint', () {
      store
        ..write('position', '15')
        ..write(key, '$station')
        ..write('leg.2', '200')
        ..fail = 'save.1';
      expect(open().saved, ground);
      expect(open().storageError, isTrue);
      expect(store.read(key), '$station');
      open().startNewTrip(1);
      expect(store.read('save.2'), isNull);
      store.fail = null;
      expect(open().saved, ground);
      final reloaded = open();
      expect(reloaded.journey.best(1), 200);
      expect(reloaded.saved, ground);
      reloaded
        ..s = ground + 1
        ..checkpoint();
      expect(open().saved, ground + 1);
      expect(store.read('position.gate'), '${ground + 1}');
    });

    test('all three slots from $key survive a partial write', () {
      for (var i = 1; i <= 3; i++) {
        store.write(
          'save.$i',
          jsonEncode({...jsonDecode(file) as Map, 's': station + i}),
        );
      }
      store
        ..write('activeSlot', '1')
        ..fail = 'save.2';
      for (final fail in ['save.2', null, null]) {
        store.fail = fail;
        final m = open();
        expect(m.saved, ground + 2);
        expect(m.activeSlot, 1);
        for (var i = 0; i < 3; i++) {
          final trip = m.trips[i]!;
          expect(trip.s, ground + i + 1);
          expect(trip.visited, {'Pacifica'});
          expect(trip.damage, '[1]');
          expect(trip.destination, 'Monterey');
          expect(trip.secret, isTrue);
          expect(trip.storyTimes.first, 209);
        }
      }
    });

    test('export from $key imports once and can be exported again', () {
      final m = open();
      expect(m.importTripJson(jsonEncode({key: station})).s, ground);
      expect(m.importTripJson(file).s, ground);
      final exported = m.exportTripJson(1);
      expect(m.importTripJson(exported).s, ground);
      expect(open().trips.map((t) => t!.s), everyElement(ground));
      expect(() => m.importTripJson(exported), throwsFormatException);
      final before = store.read('save.1');
      store.fail = 'save.1';
      expect(
        () => m.importTripJson('{"position.gate": 1}', targetSlot: 0),
        throwsFormatException,
      );
      expect(m.trips[0]!.s, ground);
      expect(store.read('save.1'), before);
      expect(m.deleteTrip(0), isFalse);
      expect(m.trips[0]!.s, ground);
      m
        ..loadTrip(0)
        ..s = ground + 80
        ..checkpoint();
      expect(m.saved, ground);
      expect(open().saved, ground);
    });
  }

  test('migrated and old slots coexist, with no duplicate from a mirror', () {
    store
      ..write('position', '5')
      ..write('position.gate', '7')
      ..write('save.2', '{"v":1,"s":42}')
      ..write('save.3', '{"v":2,"s":10}');
    expect(open().trips.map((t) => t?.s), [null, lake + 42, 10]);
    final m = open();
    m
      ..deleteTrip(1)
      ..deleteTrip(2);
    expect(open().saved, isNull);
  });

  test('failed mirror cannot invalidate the committed slot', () {
    store
      ..write('position', '0')
      ..fail = 'position.gate';
    final m = open();
    m
      ..s = bridge
      ..checkpoint();
    expect(m.storageError, isTrue);
    expect(open().saved, bridge);
  });

  test('deleting a paused trip never resumes it over another save', () {
    final m = open()
      ..importTripJson(jsonEncode({'position.gate': bay, 'leg.1': 80}))
      ..startNewTrip(1, at: bridge)
      ..pause()
      ..open(UiScreen.trips);
    final before = store.read('save.1');
    expect(m.deleteTrip(1), isTrue);
    expect(m.screen, UiScreen.start);
    expect(m.continueTrip?.s, bay);
    expect(m.journey.best(0), 80);
    expect(store.read('save.1'), before);
    expect(open().saved, bay);
  });

  test('an unreadable slot survives automatic checkpoints', () {
    const future = '{"v":3,"s":50,"place":"Marin"}';
    store.write('save.1', future);
    final m = open()..checkpoint();
    expect(m.storageError, isTrue);
    expect(store.read('save.1'), future);
  });

  test('a late scene capture cannot restore an older checkpoint', () async {
    final first = Completer<String?>();
    final m = open()
      ..start(bridge)
      ..onCaptureThumbnail = () => first.future;
    m.checkpoint();
    expect(open().saved, bridge);
    m
      ..s = bay
      ..onCaptureThumbnail = () async => 'data:image/png;base64,Yg==';
    await m.saveTrip(capturePicture: true);
    first.complete('data:image/png;base64,YQ==');
    await Future<void>.delayed(Duration.zero);
    final loaded = open();
    expect(loaded.saved, bay);
    expect(loaded.trips.first!.picture, endsWith('Yg=='));
  });
}
