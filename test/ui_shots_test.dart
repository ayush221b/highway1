import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/ui/demo_coast.dart';
import 'package:highway1/game/journey.dart';
import 'package:highway1/ui/game_ui.dart';

import 'speed_check_test.dart' show checked;
import 'ui_test.dart' show loadFonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  testWidgets('Capture the standalone interface', (t) async {
    const size = Size(1280, 720);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    final key = GlobalKey();
    final m = GameUiModel()
      ..s = previewRoute.placeNamed('Bixby Creek Bridge').s
      ..speed = 21
      ..gear = 4
      ..speedLimit = 55 * .44704
      ..rpm = 4150
      ..onSavePicture = () async {}
      ..onRetry = () {};
    await t.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: key,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const CustomPaint(painter: DemoCoast()),
              GameUi(model: m),
            ],
          ),
        ),
      ),
    );
    Future<void> shot(String name) async {
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await t.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/ui_shots/$name.png');
        await file.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    t.view.physicalSize = const Size(844, 390);
    await shot('new-drive');
    t.view.physicalSize = size;
    m.checkpoint();
    await shot('start');
    for (final page in [UiScreen.credits, UiScreen.settings, UiScreen.places]) {
      m.open(page);
      await shot(page.name);
      m.back();
    }
    m.speedCheckLeft = 24;
    m.start(m.saved!);
    m.back();
    await shot('speed-check');
    m.showSpeed(checked());
    await shot('speed-result');
    t.view.physicalSize = const Size(844, 390);
    await shot('speed-result-small');
    t.view.physicalSize = size;
    m.start(m.saved!);
    await shot('first-drive');
    m.back();
    await shot('driving');
    m.useTouch(true);
    t.view.physicalSize = const Size(844, 390);
    await t.pump(const Duration(seconds: 5));
    await shot('touch');
    m.changeSettings(
      m.settings.copyWith(units: Units.metric, automatic: false),
    );
    m
      ..place = 'Big Sur'
      ..s = previewRoute.placeNamed('Big Sur Village').s
      ..update();
    await shot('manual');
    t.view.physicalSize = size;
    m.pause();
    await shot('pause');
    m.open(UiScreen.controls);
    await shot('controls');
    m.back();
    m.open(UiScreen.photo);
    await shot('photo');
    m.back();
    m.loading(.68);
    await shot('loading');
    m.fail();
    await shot('failure');
    m.fail('Check your connection and try again.');
    await shot('load-failure');
  }, skip: !const bool.fromEnvironment('UI_SHOTS'));
}
