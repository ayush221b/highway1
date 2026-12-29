import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/game/journey.dart';
import 'package:highway1/ui/game_ui.dart';
import 'package:highway1/ui/store_memory.dart';

import 'ui_test.dart' show choose, loadFonts, press, showUi;

MemoryStore saved(int stamps) => MemoryStore()
  ..values.addAll({
    'position': '12345',
    'controls': 'seen',
    for (var i = 1; i <= stamps; i++) 'leg.$i': '235',
  });

final legs = Journey().legs;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  test('old and damaged saves retain valid fields', () {
    final store = saved(0);
    expect(GameUiModel(store: store).journey.next, 0);
    store.values.addAll({
      'leg.1': '220',
      'leg.2': 'NaN',
      'leg.3': 'Infinity',
      'leg.4': '-1',
      'leg.5': 'oops',
      'leg.6': '0',
      'leg.7': '1e122',
      'secret': 'no',
      'colour': 'pearl',
    });
    final m = GameUiModel(store: store);
    expect(m.saved, 12345);
    expect(m.journey.stamps, 1);
    expect(m.journey.best(0), 220);
    expect(m.settings.colour, CarColour.red);
    expect(m.journey.secret, isFalse);
    m.journey.findSecret();
    expect(GameUiModel(store: store).journey.secret, isTrue);
  });

  test('a Lake Street save migrates only once, even after a checkpoint', () {
    final store = saved(2);
    final lake = previewRoute.placeNamed('Lake Street').s;
    GameUiModel load() => GameUiModel(store: store, features: previewRoute);
    expect(load().saved, lake + 12345);
    final again = load();
    expect(again.saved, lake + 12345);
    expect(again.journey.stamps, 2);
    again.s = previewRoute.placeNamed('Golden Gate Bridge').s;
    again.checkpoint();
    expect(load().saved, again.s);
    expect(store.read('position'), '12345');
  });

  test('paint choices persist only when earned', () {
    for (final colour in CarColour.values) {
      final store = saved(colour.stamps);
      final m = GameUiModel(store: store);
      m.changeSettings(m.settings.copyWith(colour: colour));
      expect(GameUiModel(store: store).settings.colour, colour);
      if (colour.stamps == 0) continue;
      final locked = GameUiModel(store: saved(colour.stamps - 1));
      locked.changeSettings(locked.settings.copyWith(colour: colour));
      expect(locked.settings.colour, CarColour.red);
    }
  });

  testWidgets('touch can choose earned paint and see the remaining prices', (
    t,
  ) async {
    final m = GameUiModel(store: saved(3))..open(UiScreen.settings);
    await showUi(t, m);
    await t.ensureVisible(find.text('Red'));
    await t.tap(find.text('Red'));
    await t.pumpAndSettle();
    await t.tap(find.text('Blue'));
    await t.pumpAndSettle();
    expect(m.settings.colour, CarColour.pearl);
    expect(find.text('Graphite, after 6 chapters'), findsOneWidget);
    expect(find.text('Green, after 10 chapters'), findsOneWidget);
    await t.tap(find.text('Pearl'));
    await t.pumpAndSettle();
    expect(m.settings.colour, CarColour.red);
  });

  testWidgets('the phone shows where to stop, then how to take the photo', (
    t,
  ) async {
    final m = GameUiModel(store: saved(3))
      ..useTouch(true)
      ..startLeg(3);
    await showUi(t, m);
    expect(find.textContaining('Stop at Pigeon Point'), findsOneWidget);
    m
      ..s = legs[3].end
      ..speed = 5
      ..update();
    await t.pump();
    expect(find.text('Stop here for a photo'), findsOneWidget);
    m
      ..speed = 0
      ..update();
    await t.pump();
    expect(find.text('Pause to take a photo'), findsOneWidget);
    await t.tap(find.byIcon(Icons.pause));
    await t.pumpAndSettle();
    await t.tap(find.text('Photo mode'));
    await t.pumpAndSettle();
    expect(m.screen, UiScreen.photo);
    expect(find.text('Save picture'), findsOneWidget);
    m
      ..back()
      ..start(1200);
    await t.pumpAndSettle();
    expect(m.journey.state, LegState.ready);
    expect(find.textContaining('photo'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the time to beat resets only on a fresh attempt', (t) async {
    final m = GameUiModel(store: saved(8))..startLeg(8);
    await showUi(t, m);
    expect(find.textContaining('5:00 left'), findsOneWidget);
    m.journey.tick(18.5, s: m.s, speed: 14, hour: 8, damage: 0);
    m.update();
    await t.pump();
    expect(find.textContaining('4:42 left'), findsOneWidget);
    m.pause();
    await t.pumpAndSettle();
    await t.tap(find.text('Restart chapter'));
    await t.pumpAndSettle();
    expect(find.textContaining('5:00 left'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  for (final size in const [Size(1720, 720), Size(844, 390), Size(390, 844)]) {
    testWidgets('Start, stamp, next, fail, retry, keep driving at $size', (
      t,
    ) async {
      final store = saved(0);
      final m = GameUiModel(store: store);
      await showUi(t, m, size);
      expect(find.text('Story mode'), findsOneWidget);
      Future<void> enter() => press(t, LogicalKeyboardKey.enter);
      await choose(t, m, 'Story mode');
      await enter();
      expect(m.screen, UiScreen.journey);
      expect(find.text('Story mode'), findsOneWidget);
      expect(find.text('Read your number plate'), findsOneWidget);
      m.journey.findSecret();
      await t.pumpAndSettle();
      expect(find.text('221B'), findsOneWidget);
      await enter();
      expect(m.s, legs.first.start);
      await t.pump(const Duration(seconds: 5));
      expect(find.textContaining('Reach Pacifica'), findsOneWidget);
      m.journey.tick(222, s: legs.first.end, speed: 22, damage: 0, hour: 8);
      m.showResult();
      await t.pumpAndSettle();
      expect(find.text('Chapter 1 of 10 done'), findsOneWidget);
      expect(find.text('3:42'), findsOneWidget);
      await enter();
      expect(m.s, legs[1].start);
      m.pause();
      expect(m.saved, 12345);
      m.resume();
      m.journey.tick(1, s: m.s, speed: 18, damage: 0, hit: .2, hour: 8);
      m.showResult();
      await t.pumpAndSettle();
      expect(find.text('You hit something'), findsOneWidget);
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(m.journey.state, LegState.running);
      expect(m.journey.seconds, 0);
      expect(find.textContaining('Untouched'), findsOneWidget);
      m.journey.tick(250, s: legs[1].end, speed: 18, damage: 0, hour: 8);
      m.showResult();
      await t.pumpAndSettle();
      await t.tap(find.text('Keep driving'));
      await t.pumpAndSettle();
      expect(m.journey.leg, isNull);
      expect(m.screen, UiScreen.driving);
      expect(find.textContaining('Untouched'), findsNothing);
      final restored = GameUiModel(store: store);
      expect(restored.journey.next, 2);
      expect(restored.journey.best(0), 222);
      expect(restored.saved, 12345);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets(
      'Later legs are in view at $size, with replay and keyboard access',
      (t) async {
        final m = GameUiModel(store: saved(9))..open(UiScreen.journey);
        await showUi(t, m, size);
        await t.pumpAndSettle();
        expect(find.text('Start').hitTestable(), findsOneWidget);
        await press(t, LogicalKeyboardKey.enter);
        expect(m.journey.index, 9);
        m.journey.tick(220, s: legs.last.end, speed: 5, damage: .1, hour: 10);
        m.showResult();
        await t.pumpAndSettle();
        expect(find.text('Chapter 10 of 10 done'), findsOneWidget);
        await t.tap(find.text('Story mode'));
        await t.pumpAndSettle();
        expect(m.screen, UiScreen.journey);
        expect(find.text('Start'), findsNothing);
        await t.tap(find.text(legs.first.title));
        await t.pumpAndSettle();
        expect(m.journey.index, 0);
        expect(m.screen, UiScreen.driving);
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('Mrs Hudson writes before a chapter and about the door', (
    t,
  ) async {
    final m = GameUiModel(store: MemoryStore());
    await showUi(t, m);
    m.startLeg(0);
    if (m.firstDrive) m.back();
    await t.pump();
    expect(find.textContaining('Try not to fall for it'), findsOneWidget);
    m.journey.findSecret();
    await t.pump();
    expect(find.textContaining('Keep the hat'), findsOneWidget);
    await t.pump(const Duration(seconds: 13));
    for (final leg in legs) {
      expect(leg.note.length, lessThan(90));
    }
  });
}
