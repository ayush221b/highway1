import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/game/frame_pace.dart';
import 'package:highway1/game/speed_check.dart';
import 'package:highway1/ui/game_ui.dart';

import 'ui_test.dart' show loadFonts;

SpeedReport checked({double drawing = 11, double work = 6}) {
  final c = SpeedCheck();
  while (!c.driven) {
    // Two bad seconds at Medium before Auto settles on Low.
    final settling = c.left > 38;
    c.frame(
      settling ? 1 / 30 : 1 / 60,
      step: settling ? PictureStep.medium : PictureStep.low,
      pixels: 1.9e6,
      work: work,
    );
  }
  while (!c.done) {
    c.drew(drawing);
  }
  return c.report(card: 'Apple M1', window: 4.55e6);
}

void main() {
  setUpAll(loadFonts);

  test('counts new pictures in every second', () {
    final r = checked();
    expect(r.each, hasLength(40));
    expect(r.each.take(2), everyElement(closeTo(30, 1)));
    expect(r.each.skip(3), everyElement(closeTo(60, 1)));
    expect(r.average, closeTo(58.5, .5));
    expect(r.slowest, closeTo(30, 1));
    expect(r.longest, closeTo(33.3, .1));
  });

  test('a picture shown twice is not a new one', () {
    final c = SpeedCheck();
    var i = 0;
    while (!c.driven) {
      c.frame(1 / 60, step: PictureStep.low, pixels: 1, held: i++ % 2);
    }
    expect(c.report(card: '', window: 1).average, closeTo(30, .5));
  });

  test('says what takes the most time', () {
    String part(SpeedReport r) => r.rows.last.$2;
    expect(part(checked()), startsWith('Graphics: 11 ms'));
    expect(part(checked(drawing: 4, work: 12)), startsWith('The game itself'));
  });

  testWidgets('shows the result, and copies all of it', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 790);
    addTearDown(t.view.reset);
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final report = checked();
    final m = GameUiModel()..onRetry = () {};
    await t.pumpWidget(MaterialApp(home: GameUi(model: m)));
    m.showSpeed(report);
    await t.pumpAndSettle();
    for (final (name, value) in report.rows) {
      expect(find.text(name), findsOneWidget);
      expect(find.text(value), findsOneWidget);
    }
    await t.tap(find.text('Copy'));
    await t.pumpAndSettle();
    expect(copied, report.text);
    expect(copied, contains('Low, after trying Medium'));
    expect(copied, contains('Apple M1'));
    expect(find.text('Copied'), findsOneWidget);
  });

  test('never touches the saved trip', () async {
    final m = GameUiModel()..speedChecking = true;
    final before = m.saved;
    m
      ..start(SpeedCheck.start)
      ..checkpoint();
    expect(await m.saveTrip(checkpoint: true), isFalse);
    expect(m.saved, before);
    // Nor does the first-drive help cover the road.
    expect(m.screen, UiScreen.driving);
  });
}
