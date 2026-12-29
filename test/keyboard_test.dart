import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/game/journey.dart';
import 'package:highway1/ui/game_ui.dart';
import 'package:highway1/ui/store_memory.dart';

import 'ui_test.dart' show choose, loadFonts, press, showUi;

const up = LogicalKeyboardKey.arrowUp,
    down = LogicalKeyboardKey.arrowDown,
    left = LogicalKeyboardKey.arrowLeft,
    right = LogicalKeyboardKey.arrowRight,
    enter = LogicalKeyboardKey.enter,
    esc = LogicalKeyboardKey.escape,
    space = LogicalKeyboardKey.space;

final atlas = AtlasData.parse(File('assets/atlas/atlas.bin').readAsBytesSync());

class Log implements GameLog {
  final events = <(String, Map<String, Object?>)>[];
  @override
  void event(String name, [Map<String, Object?> details = const {}]) =>
      events.add((name, details));
}

GameUiModel game({int chapters = 0, bool trips = true, Log? log}) {
  final store = MemoryStore()..values['controls'] = 'seen';
  for (var i = 1; i <= chapters; i++) {
    store.values['leg.$i'] = '275';
  }
  final m =
      GameUiModel(
          store: store,
          log: log,
          atlas: atlas,
          features: RoadFeatures(
            places: [
              for (final p in atlas.places)
                RoadPlace(p.s, p.name, p.description),
            ],
            bridges: previewRoute.bridges.all,
          ),
        )
        ..onRetry = () {}
        ..onSavePicture = () async {};
  if (trips) {
    m
      ..start(m.tripPlaceNamed('Pacifica')!.s)
      ..pause()
      ..quit();
  }
  return m;
}

/// The button or setting that has the selection.
Element? selected() {
  final node = FocusManager.instance.primaryFocus;
  final context = node?.context;
  if (node is FocusScopeNode || context == null) return null;
  Element? found;
  context.visitAncestorElements((e) {
    if (e.widget is ButtonStyleButton) found = e;
    return found == null && e.widget is! GameUi;
  });
  return found ?? context as Element;
}

/// Every button that can be pressed on the screen now, seen or scrolled away.
Set<Element> buttons() => {
  for (final e
      in find
          .byWidgetPredicate((w) => w is ButtonStyleButton && w.enabled)
          .evaluate())
    if (e.findAncestorWidgetOfExactType<ExcludeFocus>()?.excluding != true) e,
};

Rect rectOf(Element e) {
  final box = e.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Goes round the screen with the arrow keys only: down to the end of the
/// loop, and right along every row on the way.
Future<Set<Element>> walk(WidgetTester t, String where, Size size) async {
  final seen = <Element>{};
  void look() {
    final at = selected();
    expect(at, isNotNull, reason: '$where: nothing is selected');
    seen.add(at!);
    final r = rectOf(at);
    expect(
      (Offset.zero & size).inflate(1).contains(r.center),
      isTrue,
      reason: '$where: the selection is off screen at $r',
    );
  }

  look();
  final start = selected();
  for (var i = 0, still = 0; ; i++) {
    expect(i, lessThan(250), reason: '$where: the arrows never come round');
    final before = selected();
    var steps = 0;
    for (; steps < 8; steps++) {
      final was = selected();
      await press(t, right);
      look();
      if (selected() == was) break;
    }
    for (; steps > 0; steps--) {
      await press(t, left);
    }
    await press(t, down);
    look();
    // With only words below, down scrolls them before it goes round.
    if (selected() == before && ++still < 12) continue;
    if (selected() == start) return seen;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  for (final size in const [
    Size(3440, 1440),
    Size(1280, 720),
    Size(844, 390),
    Size(390, 844),
  ]) {
    testWidgets('The arrow keys reach every button at $size', (t) async {
      final screens = <String, GameUiModel Function()>{
        'first start': () => game(trips: false),
        'start': game,
        'credits': () => game()..open(UiScreen.credits),
        'places': () => game()..open(UiScreen.places),
        'trips': () => game()..open(UiScreen.trips),
        'no trips': () => game(trips: false)..open(UiScreen.trips),
        'story': () => game(chapters: 4)..open(UiScreen.journey),
        'pause': () => game()
          ..start(20)
          ..pause(),
        'pause, dented': () {
          final m = game()
            ..start(20)
            ..bodywork.condition = (front: 1.0, rear: 0.0, left: 0.0, right: 0)
            ..pause();
          return m..bodywork.repair = () {};
        },
        'controls': () => game()
          ..start(20)
          ..pause()
          ..open(UiScreen.controls),
        'wrecked': () => game()
          ..start(20)
          ..showWreck(),
        'chapter done': () {
          final m = game()..startLeg(0);
          m.journey.tick(
            222,
            s: m.journey.legs.first.end,
            speed: 22,
            damage: 0,
            hour: 8,
          );
          return m..showResult();
        },
        'failure': () => game()..fail(),
      };
      for (final MapEntry(key: name, value: open) in screens.entries) {
        final m = open();
        await showUi(t, m, size);
        await t.pumpAndSettle();
        final seen = await walk(t, '$name at $size', size);
        final missed = buttons().difference(seen);
        expect(missed, isEmpty, reason: '$name at $size');
        expect(t.takeException(), isNull, reason: name);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('The map works without a mouse at $size', (t) async {
      final log = Log();
      final m = game(log: log);
      m.start(m.tripPlaceNamed('Pacifica')!.s);
      String now = '';
      m.onSelected = (v) => now = v;
      await showUi(t, m, size);
      await press(t, LogicalKeyboardKey.keyM);
      expect(m.screen, UiScreen.atlas);
      expect(now, startsWith('Map: '));

      // The arrows visit every place in order, and stay on the map.
      final names = [for (final p in m.tripPlaces) p.name];
      await press(t, LogicalKeyboardKey.digit3);
      for (var i = 0; now != 'Map: ${names.first}'; i++) {
        expect(i, lessThan(names.length));
        await press(t, i.isEven ? up : left);
      }
      final been = <String>[];
      for (var i = 0; i < names.length; i++) {
        final name = now.replaceFirst('Map: ', '');
        been.add(name);
        expect(find.text(name), findsWidgets);
        if (i < names.length - 1) await press(t, i.isEven ? down : right);
      }
      expect(been, names);

      // Enter goes to the ways of travelling. Left goes back to the map.
      await press(t, enter);
      expect(now, isNot(startsWith('Map: ')));
      expect(selected()!.widget, isA<TextButton>());
      if (size.width > 720) {
        await press(t, left);
        expect(now, startsWith('Map: '));
        await press(t, enter);
      }

      // Every button here, by Tab.
      final seen = <Element>{};
      for (var i = 0; i < 40; i++) {
        await press(t, LogicalKeyboardKey.tab);
        if (selected() case final at?) seen.add(at);
      }
      expect(buttons().difference(seen), isEmpty);

      // The list opens on the chosen place. Escape closes only the list.
      await press(t, LogicalKeyboardKey.keyL);
      expect(now, names.last);
      expect(rectOf(selected()!).center.dy, lessThan(size.height));
      await press(t, up);
      expect(now, names[names.length - 2]);
      await press(t, esc);
      expect(m.screen, UiScreen.atlas);
      expect(now, startsWith('Map: '));

      // Pick from the list, then set off.
      await press(t, LogicalKeyboardKey.keyL);
      await press(t, up);
      await press(t, enter);
      expect(find.text(names[names.length - 2]), findsWidgets);
      await press(t, enter);
      expect(m.screen, UiScreen.driving);
      expect(
        log.events.any((e) => e.$1 == 'input' && e.$2['how'] == 'keys'),
        isTrue,
      );
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Each screen starts on the button people came for', (t) async {
    String now = '';
    for (final (m, name) in [
      (game(trips: false), 'Start from Vista Point'),
      (game(), 'Continue'),
      (game(chapters: 4)..open(UiScreen.journey), 'Start'),
      (game()..showWreck(), 'Repair and carry on'),
      (game()..fail(), 'Try again'),
    ]) {
      m.onSelected = (v) => now = v;
      await showUi(t, m, const Size(1720, 720));
      await t.pumpAndSettle();
      expect(now, name);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('The start menu and the credits say who built it', (t) async {
    final m = game();
    await showUi(t, m, const Size(1720, 720));
    await t.pumpAndSettle();
    expect(find.text('Built by Ayush Shekhar').hitTestable(), findsOneWidget);
    await choose(t, m, 'Credits');
    await press(t, enter);
    expect(find.text('Built by Ayush Shekhar').hitTestable(), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('W A S D and + move the map while held, and stop', (t) async {
    final m = game()..open(UiScreen.atlas);
    await showUi(t, m, const Size(1720, 720));
    await t.pumpAndSettle();
    AtlasPainter map() => t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((c) => c.painter)
        .whereType<AtlasPainter>()
        .first;
    final from = map();
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyD);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyD);
    await t.pumpAndSettle();
    final moved = map();
    expect(moved.centerX, greaterThan(from.centerX + 100));
    expect(moved.centerZ, closeTo(from.centerZ, 1));
    await t.sendKeyDownEvent(LogicalKeyboardKey.equal);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.sendKeyUpEvent(LogicalKeyboardKey.equal);
    await t.pumpAndSettle();
    expect(map().metresPerPixel, lessThan(from.metresPerPixel));
    expect(map().centerX, closeTo(moved.centerX, 1));

    // However long it is held, the road stays in the picture.
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyA);
    for (var i = 0; i < 60; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyA);
    await t.pumpAndSettle();
    final far = map(), road = atlas.highwayCoarse;
    final size = t.getSize(
      find.byWidgetPredicate((w) => w is CustomPaint && w.painter == far),
    );
    expect(
      [
        for (var i = 0; i < road.length; i += 3)
          far.worldToScreen(road[i], road[i + 1], size),
      ].any((Offset.zero & size).contains),
      isTrue,
    );
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Going back returns to the line that was chosen', (t) async {
    final m = game()
      ..start(20)
      ..pause();
    await showUi(t, m, const Size(1720, 720));
    await t.pumpAndSettle();
    String now = '';
    for (final (name, screen) in const [
      ('Settings', UiScreen.settings),
      ('Controls', UiScreen.controls),
      ('Saved trips', UiScreen.trips),
      ('Choose a place', UiScreen.places),
      ('Photo mode', UiScreen.photo),
      ('Road atlas', UiScreen.atlas),
    ]) {
      await choose(t, m, name);
      m.onSelected = (v) => now = v;
      await press(t, enter);
      expect(m.screen, screen);
      await press(t, esc);
      expect(m.screen, UiScreen.pause);
      expect(now, name);
    }
    // Backspace too, and a new visit starts at the top.
    await press(t, esc);
    expect(m.screen, UiScreen.driving);
    await press(t, esc);
    expect(now, 'Resume');
    await choose(t, m, 'Settings');
    await press(t, enter);
    await press(t, LogicalKeyboardKey.backspace);
    expect(m.screen, UiScreen.pause);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('A key still held from driving does nothing in a menu', (
    t,
  ) async {
    var restarts = 0;
    final m = game()..onRestart = () => restarts++;
    m.start(1000);
    await showUi(t, m, const Size(1720, 720));
    await t.sendKeyDownEvent(space);
    await t.sendKeyDownEvent(down);
    m.showWreck();
    await t.pumpAndSettle();
    final was = selected();
    for (var i = 0; i < 5; i++) {
      await t.sendKeyRepeatEvent(space);
      await t.sendKeyRepeatEvent(down);
      await t.pump();
    }
    await t.sendKeyUpEvent(space);
    await t.sendKeyUpEvent(down);
    // Reaching for the handbrake as the car is wrecked.
    await press(t, space);
    expect(selected(), was);
    expect(m.screen, UiScreen.wrecked);
    expect(restarts, 0);
    await press(t, enter);
    expect(restarts, 1);

    // Nothing over the road can be selected, so space only brakes.
    expect(m.screen, UiScreen.driving);
    for (var i = 0; i < 6; i++) {
      await press(t, LogicalKeyboardKey.tab);
      await press(t, space);
      await press(t, enter);
      expect(m.screen, UiScreen.driving);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Deleting a trip asks first, with Cancel selected', (t) async {
    final m = game()..open(UiScreen.trips);
    await showUi(t, m, const Size(1720, 720));
    await t.pumpAndSettle();
    String now = '';
    m.onSelected = (v) => now = v;
    await press(t, right);
    await press(t, right);
    expect(now, 'Delete');
    await press(t, enter);
    expect(now, 'Cancel');
    await press(t, enter);
    expect(m.trips.first, isNotNull);
    expect(now, 'Delete');
    await press(t, enter);
    await press(t, esc);
    expect(m.screen, UiScreen.trips);
    expect(now, 'Delete');
    await press(t, enter);
    await press(t, right);
    await press(t, enter);
    expect(m.trips.first, isNull);
    // The button is gone, and something else is selected in its place.
    expect(selected(), isNotNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('The mouse and the keys share one highlight', (t) async {
    final m = game();
    await showUi(t, m, const Size(1720, 720));
    await t.pumpAndSettle();
    String now = '';
    m.onSelected = (v) => now = v;
    void oneLit() => expect(
      find.byWidgetPredicate(
        (w) => w is Material && w.color == const Color(0xffffce56),
      ),
      findsOneWidget,
    );
    oneLit();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1700, 10));
    await mouse.moveTo(t.getCenter(find.text('Settings')));
    await t.pumpAndSettle();
    expect(now, 'Settings');
    oneLit();
    await press(t, down);
    expect(now, 'Credits');
    oneLit();
    // The mouse has not moved, so it has no say.
    await t.pump(const Duration(seconds: 1));
    expect(now, 'Credits');
    await press(t, enter);
    expect(m.screen, UiScreen.credits);
    await mouse.removePointer();

    // A finger leaves no highlight behind.
    await press(t, esc);
    await t.tapAt(const Offset(1700, 10), kind: PointerDeviceKind.touch);
    await t.pumpAndSettle();
    expect(selected(), isNull);
    // Going back to the keyboard shows it first, and presses nothing.
    await press(t, enter);
    expect(m.screen, UiScreen.start);
    expect(selected(), isNotNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Arrow keys turn the photo camera for as long as they are held', (
    t,
  ) async {
    var turn = 0.0, lift = 0.0, zoom = 1.0, saves = 0;
    final m = game()
      ..start(20)
      ..pause()
      ..open(UiScreen.photo)
      ..onSavePicture = (() async => saves++)
      ..onPhotoMove = (a, b, c) {
        turn += a;
        lift += b;
        zoom *= c;
      };
    await showUi(t, m, const Size(1720, 720));
    await t.pumpAndSettle();
    Future<void> hold(LogicalKeyboardKey key) async {
      await t.sendKeyDownEvent(key);
      for (var i = 0; i < 31; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      await t.sendKeyUpEvent(key);
      await t.pumpAndSettle();
    }

    await hold(right);
    expect(turn, closeTo(.65, .06));
    await hold(LogicalKeyboardKey.keyA);
    expect(turn.abs(), lessThan(.06));
    await hold(up);
    expect(lift, greaterThan(.3));
    await hold(LogicalKeyboardKey.equal);
    expect(zoom, lessThan(math.exp(-.5)));
    final still = turn;
    await t.pump(const Duration(seconds: 1));
    expect(turn, still);
    // Hiding the controls while one of them is selected keeps the keys alive.
    await press(t, LogicalKeyboardKey.tab);
    await press(t, LogicalKeyboardKey.keyH);
    await hold(right);
    expect(turn, greaterThan(still + .5));
    await press(t, enter);
    expect(saves, 1);
    await press(t, esc);
    expect(m.screen, UiScreen.pause);
    await t.pumpWidget(const SizedBox());
  });
}
