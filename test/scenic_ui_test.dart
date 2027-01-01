import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/ui/game_ui.dart';

import 'keyboard_test.dart' show Log, buttons, game, walk;
import 'ui_test.dart' show choose, loadFonts, press, showUi;

const sizes = [
  Size(1720, 720),
  Size(1280, 720),
  Size(844, 390),
  Size(390, 844),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  for (final size in sizes) {
    testWidgets('From the start menu to the next drive by keys at $size', (
      t,
    ) async {
      final log = Log(), m = game(log: log);
      await showUi(t, m, size);
      await choose(t, m, 'Scenic drives');
      await press(t, LogicalKeyboardKey.enter);
      expect(m.screen, UiScreen.scenic);
      expect(find.text('Drive them all').hitTestable(), findsOneWidget);
      for (final d in m.scenic.drives) {
        expect(find.text(d.title), findsOneWidget);
        expect(find.text(d.brief), findsOneWidget);
      }
      expect(find.byIcon(Icons.check_circle), findsNothing);
      final seen = await walk(t, 'scenic at $size', size);
      expect(buttons().difference(seen), isEmpty);

      final second = m.scenic.drives[1];
      await choose(t, m, second.title);
      await press(t, LogicalKeyboardKey.enter);
      expect(m.screen, UiScreen.driving);
      expect(m.s, second.start);
      // What there is to see, once, as when arriving anywhere.
      expect(find.text(second.brief), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(find.text(second.brief), findsNothing);
      expect(find.byIcon(Icons.fast_forward), findsNothing);
      await press(t, LogicalKeyboardKey.keyJ);
      expect(m.scenic.index, 1);

      m
        ..s = second.end
        ..scenicFrame(300, second.end)
        ..update();
      await t.pumpAndSettle();
      final third = m.scenic.drives[2].title;
      expect(find.textContaining(third).hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
      await press(t, LogicalKeyboardKey.keyJ);
      expect(m.scenic.index, 2);

      // The pause menu leads back to the list, where the tick is.
      m.pause();
      await t.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
      await choose(t, m, 'Scenic drives');
      await press(t, LogicalKeyboardKey.enter);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      await press(t, LogicalKeyboardKey.escape);
      expect(m.screen, UiScreen.pause);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('All of them, by touch, to the closing sheet at $size', (
      t,
    ) async {
      final m = game()..useTouch(true);
      await showUi(t, m, size);
      await t.tap(find.text('Scenic drives'));
      await t.pumpAndSettle();
      await t.tap(find.text('Drive them all'));
      await t.pumpAndSettle();
      expect(m.scenic.all, isTrue);
      for (final d in m.scenic.drives) {
        expect(m.scenic.drive, d);
        m
          ..s = d.end
          ..scenicFrame(400, d.end)
          ..update();
        await t.pumpAndSettle();
        if (d == m.scenic.drives.last) break;
        await t.tap(find.byIcon(Icons.fast_forward));
        await t.pumpAndSettle();
      }
      expect(m.screen, UiScreen.scenicEnd);
      expect(find.text('You drove all 9'), findsOneWidget);
      expect(find.textContaining('1 hr'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text('Choose a drive'));
      await t.pumpAndSettle();
      expect(m.screen, UiScreen.scenic);
      expect(m.scenic.drive, isNull);
      expect(find.byIcon(Icons.check_circle), findsNWidgets(9));
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('The closing sheet by keys, and where the road ends', (t) async {
    final m = game()..travelToDrive(8, all: true);
    m
      ..s = m.scenic.drives.last.end
      ..scenicFrame(400, m.s);
    await showUi(t, m, const Size(1280, 720));
    await t.pumpAndSettle();
    final seen = await walk(t, 'closing', const Size(1280, 720));
    expect(buttons().difference(seen), isEmpty);
    // Space is the handbrake of somebody still driving.
    await press(t, LogicalKeyboardKey.space);
    expect(m.screen, UiScreen.scenicEnd);
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.enter);
    expect(m.screen, UiScreen.driving);
    m.showScenicEnd(roadEnd: true);
    await t.pumpAndSettle();
    expect(find.text('Keep driving'), findsNothing);
    await t.tap(find.text('Start menu'));
    await t.pumpAndSettle();
    expect(m.screen, UiScreen.start);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('A gamepad opens the list, drives and goes back', (t) async {
    final log = Log(), m = game(log: log);
    String now = '';
    m.onSelected = (v) => now = v;
    await showUi(t, m, const Size(1280, 720));
    await t.pumpAndSettle();
    Future<void> pad(PadKey key) async {
      m.onPad!(key);
      await t.pumpAndSettle();
    }

    for (var i = 0; now != 'Scenic drives'; i++) {
      expect(i, lessThan(12));
      await pad(PadKey.down);
    }
    await pad(PadKey.press);
    expect(m.screen, UiScreen.scenic);
    expect(now, 'Drive them all');
    await pad(PadKey.back);
    expect(m.screen, UiScreen.start);
    expect(now, 'Scenic drives');
    await pad(PadKey.back);
    expect(m.screen, UiScreen.start);
    await pad(PadKey.press);
    await pad(PadKey.down);
    await pad(PadKey.press);
    expect(m.scenic.drive, m.scenic.drives.first);
    expect(m.screen, UiScreen.driving);
    // The handbrake is the same button as the one that presses. It does
    // nothing on a sheet that has only just come up.
    m
      ..travelToDrive(8, all: true)
      ..s = m.scenic.drives.last.end
      ..scenicFrame(400, m.scenic.drives.last.end);
    await t.pumpAndSettle();
    await pad(PadKey.press);
    expect(m.screen, UiScreen.scenicEnd);
    expect(log.events.where((e) => e.$2['how'] == 'pad'), isNotEmpty);
    // The hint names the button in the driver's hands.
    m
      ..usingPad = true
      ..travelToDrive(1)
      ..s = m.scenic.drives[1].end
      ..scenicFrame(400, m.scenic.drives[1].end)
      ..update();
    await t.pumpAndSettle();
    expect(find.text('X'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('The start menu needs no scrolling on a laptop', (t) async {
    for (final size in const [
      Size(1720, 720),
      Size(1280, 720),
      Size(1366, 657),
      Size(844, 390),
      Size(390, 844),
    ]) {
      final m = game();
      await showUi(t, m, size);
      await t.pumpAndSettle();
      expect(find.text('Credits').hitTestable(), findsOneWidget);
      final page = t.state<ScrollableState>(find.byType(Scrollable).first);
      expect(page.position.maxScrollExtent, 0, reason: '$size');
      await t.pumpWidget(const SizedBox());
    }
  });
}
