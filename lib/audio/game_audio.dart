import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
// Web-only target. The Flutter project already locks web through flutter_scene.
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../core/contracts.dart';

part 'mixer.dart';
part 'music.dart';
part 'synthesis.dart';

/// One instance per game. Call [start] from the play button, then [update]
/// with the latest frame and elapsed seconds. The frame is never retained.
class GameAudio {
  GameAudio();

  /// Exercise the same graph and frame path with Chrome's offline audio clock.
  GameAudio.offline(web.OfflineAudioContext context) : _mixer = _Mixer(context);

  late final music = Music._(this);

  web.AudioContext? _live;
  _Mixer? _mixer;
  Future<JSAny?>? _resuming;
  bool _disposed = false;

  /// Safe to retry after a pre-gesture call or a browser suspension.
  Future<void> start() async {
    if (_disposed || !web.window.navigator.userActivation.hasBeenActive) return;
    if (_live == null && _mixer != null) return; // Offline render.
    final context = _live ??= web.AudioContext();
    // Request playback synchronously, while we still have user activation.
    final ready = _resume(context);
    _mixer ??= _Mixer(context);
    await ready;
    if (music._bytes != null) await music.load();
  }

  Future<void> _resume(web.AudioContext context) async {
    if (context.state == 'running') return;
    if (_resuming != null) {
      await _resuming;
      return;
    }
    try {
      await (_resuming = context.resume().toDart);
    } catch (_) {
      // Closing the tab or disposing can interrupt an in-flight resume.
      if (!_disposed) rethrow;
    } finally {
      _resuming = null;
    }
  }

  void update(AudioFrame frame, double dt) {
    final context = _live;
    if (context != null && context.state == 'suspended') {
      if (!frame.paused && _resuming == null) unawaited(_resume(context));
      return;
    }
    _mixer?.update(frame, dt);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final context = _live;
    final mixer = _mixer;
    music.stop();
    _live = null;
    _mixer = null;
    if (context != null && context.state == 'running') {
      mixer?.fadeOut();
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    mixer?.output.disconnect();
    if (context != null) await context.close().toDart;
  }
}
