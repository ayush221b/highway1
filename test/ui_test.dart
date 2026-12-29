import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/game/journey.dart';
import 'package:highway1/ui/game_ui.dart';
import 'package:highway1/ui/store_memory.dart';

Future<void> loadFonts() async {
  for (final (name, path) in const [
    ('Overpass', 'assets/fonts/Overpass.ttf'),
    ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
  ]) {
    await (FontLoader(name)..addFont(rootBundle.load(path))).load();
  }
}

Future<void> showUi(
  WidgetTester t,
  GameUiModel model, [
  Size size = const Size(844, 390),
]) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.white),
          GameUi(model: model),
        ],
      ),
    ),
  );
  await t.pump();
}

Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyEvent(key);
  await t.pumpAndSettle();
}

/// Presses the down arrow until the control called [name] is selected.
Future<void> choose(WidgetTester t, GameUiModel m, String name) async {
  String? now;
  m.onSelected = (v) => now = v;
  await press(t, LogicalKeyboardKey.home);
  await press(t, LogicalKeyboardKey.arrowDown);
  for (var i = 0; now != name; i++) {
    expect(i, lessThan(200), reason: 'The arrows never reach "$name"');
    await press(t, LogicalKeyboardKey.arrowDown);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  testWidgets('damage display, pause repair and starting fresh', (t) async {
    final store = MemoryStore();
    final m = GameUiModel(store: store)
      ..start(20)
      ..back();
    await showUi(t, m, const Size(1280, 720));
    expect(m.settings.damage, DamageMode.full);
    final icon = find.bySemanticsLabel('Damage to the front, right');
    expect(icon, findsNothing);
    m.bodywork.condition = (front: 1.0, rear: 0.0, left: 0.0, right: .2);
    m.bodywork.repair = () {
      m.bodywork.condition = null;
      m.update();
    };
    m.update();
    await t.pump();
    expect(icon, findsOneWidget);
    m.changeSettings(m.settings.copyWith(damage: DamageMode.off));
    await t.pump();
    expect(icon, findsNothing);
    expect(GameUiModel(store: store).settings.damage, DamageMode.off);
    m.changeSettings(m.settings.copyWith(damage: DamageMode.looksOnly));
    await t.pump();
    expect(icon, findsOneWidget);
    m.pause();
    await t.pumpAndSettle();
    await t.tap(find.text('Repair car'));
    await t.pump();
    expect(find.text('Repair car'), findsNothing);
    expect(m.screen, UiScreen.pause);
    final fresh = <bool>[];
    m.onStart = (_) => fresh.add(m.bodywork.startingFresh);
    for (final name in ['Continue', 'Start from Vista Point']) {
      m.quit();
      await t.pumpAndSettle();
      await t.tap(find.text(name));
      await t.pumpAndSettle();
    }
    expect(fresh, [false, true]);
  });
  for (final size in const [
    Size(1920, 1080),
    Size(1280, 720),
    Size(844, 390),
    Size(390, 844),
  ]) {
    testWidgets('All screens at $size', (t) async {
      final m = GameUiModel()
        ..onRetry = () {}
        ..onSavePicture = () async {};
      await showUi(t, m, size);
      Future<void> screen(UiScreen screen) async {
        await t.pumpAndSettle();
        expect(m.screen, screen);
        expect(t.takeException(), isNull, reason: screen.name);
      }

      await screen(UiScreen.start);
      for (final page in [
        UiScreen.credits,
        UiScreen.settings,
        UiScreen.places,
        UiScreen.atlas,
        UiScreen.trips,
      ]) {
        m.open(page);
        await screen(page);
        m.back();
        await screen(UiScreen.start);
      }
      m.start(previewRoute.placeNamed('Bixby Creek Bridge').s);
      await screen(UiScreen.controls);
      m.back();
      m
        ..speed = 21
        ..gear = 4
        ..rpm = 3400
        ..speedLimit = 24.5872
        ..update();
      await screen(UiScreen.driving);
      expect(find.text('47'), findsOneWidget);
      expect(find.text('55'), findsOneWidget);
      m.useTouch(true);
      await screen(UiScreen.driving);
      m.changeSettings(
        m.settings.copyWith(units: Units.metric, automatic: false),
      );
      await screen(UiScreen.driving);
      expect(find.text('76'), findsOneWidget);
      expect(find.text('Shift +'), findsOneWidget);
      m.pause();
      await screen(UiScreen.pause);
      m.open(UiScreen.controls);
      await screen(UiScreen.controls);
      m.back();
      m.open(UiScreen.photo);
      await screen(UiScreen.photo);
      m.back();
      m.quit();
      await screen(UiScreen.start);
      m.loading(.4);
      await screen(UiScreen.loading);
      m.fail();
      await screen(UiScreen.failure);
      m.fail('Check your connection.');
      await screen(UiScreen.failure);
      expect(find.text('Check your connection.'), findsOneWidget);
    });
  }
  testWidgets('Only the changed instruments rebuild and the place fades', (
    t,
  ) async {
    final m = GameUiModel()
      ..start(previewRoute.placeNamed('Bixby Creek Bridge').s)
      ..back();
    await showUi(t, m);
    int builds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is RouteStrip) builds++;
      previous?.call(element, builtOnce);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    m
      ..speed = -10
      ..update();
    await t.pump();
    expect(find.text('22'), findsOneWidget);
    expect(builds, 0);
    m
      ..s += 2
      ..update();
    await t.pump();
    expect(builds, 1);
    m
      ..place = 'Garrapata'
      ..update();
    await t.pump();
    final banner = find.ancestor(
      of: find.text('Garrapata'),
      matching: find.byType(AnimatedOpacity),
    );
    expect(t.widget<AnimatedOpacity>(banner).opacity, 1);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(t.widget<AnimatedOpacity>(banner).opacity, 0);
    m
      ..place = 'Big Sur'
      ..update();
    await t.pump();
    expect(t.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity, 1);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Keyboard operates every menu, scrolls to places and saves a clean picture',
    (t) async {
      final m = GameUiModel();
      final calls = <String>[];
      bool clean = false;
      m
        ..onStart = (s) {
          calls.add('start $s');
        }
        ..onPause = () {
          calls.add('pause');
        }
        ..onResume = () {
          calls.add('resume');
        }
        ..onRestart = () {
          calls.add('restart');
        }
        ..onQuit = () {
          calls.add('quit');
        }
        ..onPhoto = (enabled) {
          calls.add('photo $enabled');
        }
        ..onSavePicture = () async {
          clean =
              find.byType(TextButton).evaluate().isEmpty &&
              find.byType(RouteStrip).evaluate().isEmpty;
          calls.add('save');
        }
        ..onRetry = m.ready;
      await showUi(t, m);
      Future<void> tab([int count = 1]) async {
        for (var i = 0; i < count; i++) {
          await press(t, LogicalKeyboardKey.tab);
        }
      }

      Future<void> enter() => press(t, LogicalKeyboardKey.enter);
      Future<void> esc() => press(t, LogicalKeyboardKey.escape);
      Future<void> go(String name) async {
        await choose(t, m, name);
        await enter();
      }

      final first = 'Start from ${m.places.first.name}';
      await go(first);
      expect(m.firstDrive, isTrue);
      await enter();
      expect(m.screen, UiScreen.driving);
      expect(calls, ['start 0.0', 'pause', 'resume']);
      await esc();
      expect(m.screen, UiScreen.pause);
      await go('Restart here');
      expect(calls.last, 'restart');
      await press(t, LogicalKeyboardKey.keyP);
      expect(m.screen, UiScreen.photo);
      await tab(2);
      await enter();
      expect(find.textContaining('Hide controls'), findsNothing);
      await press(t, LogicalKeyboardKey.keyH);
      expect(find.textContaining('Hide controls'), findsOneWidget);
      await enter();
      expect(clean, isTrue);
      expect(find.text('Picture saved'), findsOneWidget);
      await esc();
      expect(calls.last, 'photo false');
      await go('Controls');
      expect(m.screen, UiScreen.controls);
      await esc();
      expect(m.screen, UiScreen.pause);
      await go('Quit to start');
      expect(calls.last, 'quit');
      expect(m.screen, UiScreen.start);
      await go('Credits');
      expect(m.screen, UiScreen.credits);
      await press(t, LogicalKeyboardKey.pageDown);
      expect(find.textContaining('Overpass by').hitTestable(), findsOneWidget);
      await enter();
      expect(m.screen, UiScreen.start);
      await go('Choose a place');
      expect(m.screen, UiScreen.places);
      // Enter opens a place, and lands on the way to travel there.
      await choose(t, m, m.places.last.name);
      expect(find.text(m.places.last.name).hitTestable(), findsOneWidget);
      await enter();
      expect(m.screen, UiScreen.places);
      await enter();
      expect(m.screen, UiScreen.driving);
      expect(m.s, m.places.last.s);
      await esc();
      await enter();
      expect(calls.last, 'resume');
      m.fail();
      await t.pumpAndSettle();
      await enter();
      expect(m.screen, UiScreen.start);
      await enter();
      expect(calls.last, startsWith('start '));
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Keyboard changes and persists all settings', (t) async {
    final store = MemoryStore();
    int changes = 0;
    final m = GameUiModel(store: store)..onSettings = (_) => changes++;
    await showUi(t, m);
    await choose(t, m, 'Settings');
    await press(t, LogicalKeyboardKey.enter);
    expect(m.screen, UiScreen.settings);
    final defaults = m.settings.toMap();
    for (final key in defaults.keys) {
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(m.settings.toMap()[key], isNot(defaults[key]), reason: key);
      await press(t, LogicalKeyboardKey.arrowLeft);
      expect(m.settings.toMap()[key], defaults[key], reason: key);
      await press(t, LogicalKeyboardKey.arrowRight);
      if (key != defaults.keys.last) {
        await press(t, LogicalKeyboardKey.arrowDown);
      }
    }
    expect(changes, defaults.length * 3);
    expect(m.settings.weather, Weather.highCloud);
    expect(m.settings.quality, PictureQuality.high);
    expect(find.text('Volume').hitTestable(), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    expect(m.screen, UiScreen.start);
    m
      ..start(previewRoute.placeNamed('Bixby Creek Bridge').s - 600)
      ..back()
      ..pause();
    final restored = GameUiModel(store: store);
    expect(restored.settings.toMap(), m.settings.toMap());
    expect(
      restored.saved,
      previewRoute.placeNamed('Bixby Creek Bridge').s - 600,
    );
    restored.start(restored.saved!);
    expect(restored.screen, UiScreen.driving);
  });

  testWidgets(
    'Touch can steer and use pedals together, release on cancel or pause',
    (t) async {
      final inputs = <DriveInput>[];
      final m = GameUiModel()
        ..onTouch = inputs.add
        ..start(0)
        ..back();
      await showUi(t, m);
      expect(find.text('Gas'), findsNothing);
      await t.tapAt(const Offset(400, 180), kind: PointerDeviceKind.touch);
      await t.pumpAndSettle();
      expect(find.text('Gas'), findsOneWidget);
      final gas = await t.startGesture(t.getCenter(find.text('Gas')));
      final steer = await t.startGesture(const Offset(22, 330));
      expect(inputs.last.throttle, 1);
      expect(inputs.last.steer, lessThan(-.7));
      await steer.moveTo(const Offset(204, 330));
      expect(inputs.last.steer, greaterThan(.7));
      await gas.cancel();
      expect(inputs.last.throttle, 0);
      final brake = await t.startGesture(t.getCenter(find.text('Brake')));
      expect(inputs.last.brake, 1);
      m.pause();
      await t.pumpAndSettle();
      expect(inputs.last.steer, 0);
      expect(inputs.last.brake, 0);
      await steer.up();
      await brake.up();
      await press(t, LogicalKeyboardKey.escape);
      expect(find.text('Gas'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Controls distinguish manual reverse from holding the brake', (
    t,
  ) async {
    final m = GameUiModel();
    m.changeSettings(m.settings.copyWith(automatic: false));
    m.start(0);
    await showUi(t, m);
    expect(find.text('Brake, reverse'), findsNothing);
    expect(find.textContaining('Reverse'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  test('pausing while travelling keeps the last real checkpoint', () {
    final store = MemoryStore();
    final m = GameUiModel(store: store)
      ..start(250)
      ..back()
      ..pause()
      ..travelling = true
      ..start(previewRoute.placeNamed('Año Nuevo').s)
      ..pause()
      ..quit();
    expect(m.saved, 250);
    expect(GameUiModel(store: store).saved, 250);
  });

  test('Changing volume leaves unrecognised saved values alone', () {
    final store = MemoryStore();
    store.write('weather', 'coastalFog');
    store.write('fieldOfView', 'NaN');
    store.write('position', '-2');
    final model = GameUiModel(store: store);
    expect(model.settings.weather, Weather.clear);
    expect(model.settings.fieldOfView, 65);
    expect(model.saved, isNull);
    model.changeSettings(model.settings.copyWith(volume: .3));
    expect(store.read('weather'), 'coastalFog');
    expect(store.read('fieldOfView'), 'NaN');
    expect(store.read('position'), '-2');
    expect(store.read('volume'), '0.3');
  });

  testWidgets('Blocked storage warns and keeps controls usable in memory', (
    t,
  ) async {
    final model = GameUiModel(store: _LockedStore());
    await showUi(t, model);
    expect(find.textContaining("Couldn't save"), findsOneWidget);
    model.open(UiScreen.settings);
    await t.pumpAndSettle();
    await t.tap(find.text('mph'));
    await t.pumpAndSettle();
    expect(model.settings.units, Units.metric);
    expect(find.text('km/h'), findsOneWidget);
    expect(find.textContaining("Couldn't save"), findsOneWidget);
  });

  test(
    'Opaque text surfaces meet 4.5 to 1 even over the extremes of scene light',
    () {
      const pairs = [
        (Coast.white, Coast.sign),
        (Coast.faded, Coast.sign),
        (Coast.white, Coast.ink),
        (Coast.faded, Coast.ink),
        (Coast.yellow, Coast.ink),
        (Coast.ink, Coast.white),
        (Coast.sign, Coast.white),
        (Coast.muted, Coast.white),
        (Coast.ink, Coast.yellow),
        (Coast.muted, Coast.yellow),
        (Coast.ink, Coast.mist),
        (Coast.muted, Coast.mist),
      ];
      for (final background in [Colors.black, Colors.white]) {
        for (final (foreground, surface) in pairs) {
          final a = foreground.computeLuminance();
          final b = Color.alphaBlend(surface, background).computeLuminance();
          expect(
            (math.max(a, b) + .05) / (math.min(a, b) + .05),
            greaterThanOrEqualTo(4.5),
          );
        }
      }
    },
  );
}

class _LockedStore implements Store {
  @override
  String? read(String key) => throw StateError('Storage unavailable');
  @override
  void write(String key, String value) =>
      throw StateError('Storage unavailable');
}
