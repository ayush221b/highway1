import 'dart:js_interop';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

import '../core/contracts.dart';
import '../ui/model.dart' show PadKey;

/// Things a driver can press that are not driving itself.
enum Press { pause, camera, resetCar, photo, lookBack, travel }

/// Keyboard, gamepad and touch, merged into one raw request.
class DriverControls {
  DriveInput _touch = const DriveInput();
  set touch(DriveInput value) {
    _touch = value;
    _up |= value.shiftUp;
    _down |= value.shiftDown;
  }

  final _presses = <Press>{};
  final _padWas = <int, bool>{};
  bool _up = false, _down = false, lookBack = false;

  /// True once a gamepad has been used, so on-screen help can match.
  bool usingPad = false;

  // A key released in another tab may never send us a key-up event.
  final _keys = <LogicalKeyboardKey>{};
  bool _held(LogicalKeyboardKey a, [LogicalKeyboardKey? b]) =>
      _keys.contains(a) || (b != null && _keys.contains(b));

  bool key(KeyEvent e) {
    if (e is KeyUpEvent) _keys.remove(e.logicalKey);
    if (e is! KeyDownEvent || e.synthesized) return false;
    _keys.add(e.logicalKey);
    usingPad = false;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.escape:
        _presses.add(Press.pause);
      case LogicalKeyboardKey.keyC:
        _presses.add(Press.camera);
      case LogicalKeyboardKey.keyR:
        _presses.add(Press.resetCar);
      case LogicalKeyboardKey.keyE || LogicalKeyboardKey.shiftRight:
        _up = true;
      case LogicalKeyboardKey.keyQ || LogicalKeyboardKey.controlRight:
        _down = true;
      default:
        return false;
    }
    return true;
  }

  bool take(Press p) => _presses.remove(p);

  void clear() {
    _presses.clear();
    _keys.clear();
    lookBack = false;
    _touch = const DriveInput();
    _up = _down = false;
  }

  DriveInput read() {
    _drove = true;
    var steer = 0.0, throttle = 0.0, brake = 0.0, hand = 0.0;
    if (_held(LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.keyA)) {
      steer -= 1;
    }
    if (_held(LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.keyD)) {
      steer += 1;
    }
    if (_held(LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.keyW)) {
      throttle = 1;
    }
    if (_held(LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.keyS)) brake = 1;
    if (_held(LogicalKeyboardKey.space)) hand = 1;
    lookBack = _held(LogicalKeyboardKey.keyB);

    for (final pad in _pads()) {
      double axis(int i) =>
          i < pad.axes.length ? (pad.axes.toDart[i]).toDartDouble : 0;
      double button(int i) => i < pad.buttons.length ? pad.buttons[i].value : 0;
      final x = axis(0),
          dead = x.abs() < .08 ? 0.0 : (x.abs() - .08) / .92 * x.sign;
      if (dead != 0 || button(7) > .05 || button(6) > .05) usingPad = true;
      // A gentle curve near the middle makes small corrections easy.
      if (dead.abs() > steer.abs()) steer = dead * (.45 + .55 * dead.abs());
      throttle = math.max(throttle, button(7));
      brake = math.max(brake, button(6));
      hand = math.max(hand, button(0));
      lookBack = lookBack || button(10) > .5;
      _edge(5, button(5), () => _up = true);
      _edge(4, button(4), () => _down = true);
      _edge(3, button(3), () => _presses.add(Press.camera));
      _edge(1, button(1), () => _presses.add(Press.resetCar));
      _edge(9, button(9), () => _presses.add(Press.pause));
      _edge(8, button(8), () => _presses.add(Press.photo));
      _edge(2, button(2), () => _presses.add(Press.travel));
    }

    final touch = _touch;
    final out = DriveInput(
      steer: touch.steer.abs() > steer.abs() ? touch.steer : steer,
      throttle: math.max(throttle, touch.throttle),
      brake: math.max(brake, touch.brake),
      handbrake: math.max(hand, touch.handbrake),
      shiftUp: _up,
      shiftDown: _down,
    );
    _up = _down = false;
    return out;
  }

  /// Whether the road came after the last menu. What is still held then, like
  /// the handbrake, was not meant for the menu.
  bool _drove = false;

  /// The buttons pressed since the last frame, for menus. The left stick
  /// works like the D-pad.
  List<PadKey> menu() {
    final out = <PadKey>[], held = _drove;
    _drove = false;
    for (final pad in _pads()) {
      double axis(int i) =>
          i < pad.axes.length ? (pad.axes.toDart[i]).toDartDouble : 0;
      double button(int i) => i < pad.buttons.length ? pad.buttons[i].value : 0;
      for (final (i, stick, key) in [
        (12, -axis(1), PadKey.up),
        (13, axis(1), PadKey.down),
        (14, -axis(0), PadKey.left),
        (15, axis(0), PadKey.right),
        (0, 0.0, PadKey.press),
        (1, 0.0, PadKey.back),
        (9, 0.0, PadKey.back),
      ]) {
        _edge(i, math.max(button(i), stick), () {
          if (!held) out.add(key);
        });
      }
    }
    if (out.isNotEmpty) usingPad = true;
    return out;
  }

  void _edge(int i, double value, void Function() run) {
    final now = value > .5;
    if (now && !(_padWas[i] ?? false)) run();
    _padWas[i] = now;
  }

  Iterable<web.Gamepad> _pads() sync* {
    try {
      final all = web.window.navigator.getGamepads();
      for (var i = 0; i < all.length; i++) {
        final p = all[i];
        if (p != null && p.connected) yield p;
      }
    } catch (_) {
      // Some embedded pages may not read gamepads.
    }
  }
}
