@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/audio/game_audio.dart';
import 'package:web/web.dart' as web;

const rate = 48000;

double peak(Float32List samples, double from, double to) {
  var level = 0.0;
  for (var i = (from * rate).round(); i < (to * rate).round(); ++i) {
    level = math.max(level, samples[i].abs());
  }
  return level;
}

// Flutter's browser test server serves files from test/, without the app
// bundle. Put a known transition at the bridge in a mono 8-bit PCM fixture.
// Chrome still decodes, resamples, seeks and mixes the buffer itself.
ByteData cue() {
  const hz = 8000;
  const frames = 32 * hz;
  final data = ByteData(44 + frames);
  final bytes = Uint8List.view(data.buffer);
  bytes.setRange(0, 4, ascii.encode('RIFF'));
  bytes.setRange(8, 16, ascii.encode('WAVEfmt '));
  bytes.setRange(36, 40, ascii.encode('data'));
  data
    ..setUint32(4, frames + 36, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, hz, Endian.little)
    ..setUint32(28, hz, Endian.little)
    ..setUint16(32, 1, Endian.little)
    ..setUint16(34, 8, Endian.little)
    ..setUint32(40, frames, Endian.little);
  bytes.fillRange(44, bytes.length, 128);
  for (var i = 25 * hz; i < frames; i++) {
    bytes[44 + i] += (64 * math.sin(2 * math.pi * 440 * i / hz)).round();
  }
  return data;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (
      message,
    ) async {
      expect(
        utf8.decode(Uint8List.sublistView(message!)),
        'assets/world/music/opening.m4a',
      );
      return cue();
    });
  });

  test('prefetch and play cannot start the clock before a gesture', () async {
    final audio = GameAudio();
    addTearDown(audio.dispose);
    await audio.music.load();
    audio.music.play(from: 7);
    expect(audio.music.position, 0);
    audio.music.fade(.1);
    audio.music.stop();
  });

  test('seek into the break, play on the shared clock, then fade', () async {
    final context = web.OfflineAudioContext(2.toJS, rate, rate);
    final audio = GameAudio.offline(context);
    addTearDown(audio.dispose);
    final music = audio.music;
    await Future.wait([music.load(), music.load()]);
    music.play(from: 24.75);
    expect(music.position, 24.75);
    final suspended = context.suspend(.4).toDart;
    final rendering = context.startRendering().toDart;
    await suspended;
    final at = context.currentTime;
    expect(music.position, closeTo(24.75 + at, 1e-6));
    music.fade(.25);
    music.volume = .8;
    await context.resume().toDart;
    final buffer = await rendering;
    expect(music.position, closeTo(25 + at, 1e-6));
    for (var channel = 0; channel < 2; channel++) {
      final x = buffer.getChannelData(channel).toDart;
      expect(peak(x, 0, .24), lessThan(.001));
      expect(peak(x, .25, .26), greaterThan(.04));
      expect(peak(x, .27, .4), greaterThan(.1));
      expect(peak(x, .66, 1), lessThan(1e-5));
    }
    music.stop();
    expect(music.position, 0);
  });

  test('position freezes at the end of the buffer', () async {
    final context = web.OfflineAudioContext(2.toJS, rate, rate);
    final audio = GameAudio.offline(context);
    addTearDown(audio.dispose);
    await audio.music.load();
    audio.music.play(from: 31.75);
    final output = await context.startRendering().toDart;
    final x = output.getChannelData(0).toDart;
    expect(peak(x, .01, .23), greaterThan(.4));
    expect(peak(x, .26, 1), lessThan(1e-5));
    expect(audio.music.position, closeTo(32, .001));
  });

  test('volume, replay, stop and disposal', () async {
    final context = web.OfflineAudioContext(2.toJS, rate, rate);
    final audio = GameAudio.offline(context);
    final music = audio.music;
    await music.load();
    music.volume = -1;
    music.play(from: -3);
    expect(music.position, 0);
    music.play(from: 30);
    expect(music.position, 30);
    final buffer = await context.startRendering().toDart;
    expect(peak(buffer.getChannelData(0).toDart, 0, 1), lessThan(1e-5));
    expect(music.position, closeTo(31, .003));
    await audio.dispose();
    music.play();
    expect(music.position, 0);
  });
}
