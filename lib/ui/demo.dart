import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../core/contracts.dart';
import 'demo_coast.dart';
import 'download_stub.dart' if (dart.library.js_interop) 'download_web.dart';
import 'game_ui.dart';

/// flutter run -d chrome --wasm -t lib/ui/demo.dart
void main() =>
    runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: _Demo()));

class _Demo extends StatefulWidget {
  const _Demo();

  @override
  State<_Demo> createState() => _DemoState();
}

class _DemoState extends State<_Demo> with SingleTickerProviderStateMixin {
  final _model = GameUiModel();
  final _scene = GlobalKey();
  final _camera = TransformationController();
  late final Ticker _ticker;
  double _time = 0;
  DriveInput _touch = const DriveInput();
  bool _photo = false;

  @override
  void initState() {
    super.initState();
    unawaited(_model.loadAtlasAssets());
    _model
      ..onStart = (_) {
        _reset();
      }
      ..onRestart = _reset
      ..onPhoto = (value) {
        setState(() {
          _photo = value;
          _camera.value = Matrix4.identity();
        });
      }
      ..onTouch = (input) {
        _touch = input;
        if (input.shiftUp) _model.gear = math.min(6, _model.gear + 1);
        if (input.shiftDown) {
          _model.gear = math.max(-1, _model.gear - 1);
        }
      }
      ..onSavePicture = _save;
    Duration? last;
    _ticker = createTicker((elapsed) {
      final dt = (elapsed - (last ?? elapsed)).inMicroseconds / 1e6;
      last = elapsed;
      if (_model.screen != UiScreen.driving) return;
      _time += dt;
      final speed = _touch.brake > 0
          ? 0.0
          : 20 + 4 * math.sin(_time * .55) + 8 * _touch.throttle;
      final next = _model.s + dt * speed;
      _model
        ..s = next > _model.length ? 0 : next
        ..speed = speed
        ..gear = _model.settings.automatic ? (speed > 22 ? 5 : 4) : _model.gear
        ..rpm = 900 + speed * 130
        ..speedLimit = 55 * .44704
        ..place = _model.placeAt(_model.s).name
        ..update();
    })..start();
    switch (Uri.base.queryParameters['screen']) {
      case 'loading':
        _model.loading(.68);
      case 'failure':
        _model
          ..onRetry = _model.ready
          ..fail();
    }
  }

  void _reset() {
    _time = 0;
    _model.gear = 4;
  }

  Future<void> _save() async {
    final boundary =
        _scene.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(
      pixelRatio: View.of(context).devicePixelRatio,
    );
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      downloadPicture(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _camera.dispose();
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      RepaintBoundary(
        key: _scene,
        child: InteractiveViewer(
          transformationController: _camera,
          scaleEnabled: _photo,
          panEnabled: _photo,
          child: const CustomPaint(painter: DemoCoast()),
        ),
      ),
      GameUi(model: _model),
    ],
  );
}
