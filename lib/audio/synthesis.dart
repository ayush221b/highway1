part of 'game_audio.dart';

// A four-stroke cycle takes two revolutions. Bin 6 gives three firings
// per revolution. Unequal bank amplitudes add half orders either side.
web.PeriodicWave _flatSix(web.BaseAudioContext context) {
  const orders = {
    2: .09,
    3: .19,
    5: -.065,
    6: 1.0,
    7: .08,
    9: .12,
    12: .38,
    15: -.075,
    18: .23,
    24: .14,
    30: .085,
    36: .05,
    48: .025,
  };
  return context.createPeriodicWave(
    List.filled(49, 0.toJS).toJS,
    [for (var i = 0; i <= 48; i++) (orders[i] ?? 0.0).toJS].toJS,
    web.PeriodicWaveConstraints(disableNormalization: true),
  );
}

/// All buffers are built once at the context's native sample rate. Keep the
/// stereo channels independent so the road and weather surround the engine.
class _Samples {
  _Samples(this.context);

  final web.BaseAudioContext context;
  final _random = math.Random(1963);
  late final double _rate = context.sampleRate;
  double _white() => 2 * _random.nextDouble() - 1;

  web.AudioBuffer _generate(
    double seconds,
    void Function(Float32List samples, int channel) fill, {
    int channels = 2,
  }) {
    final data = Float32List((_rate * seconds).round());
    final buffer = context.createBuffer(channels, data.length, _rate);
    for (var ch = 0; ch < channels; ch++) {
      fill(data, ch);
      buffer.copyToChannel(data.toJS, ch);
    }
    return buffer;
  }

  late final noise = _generate(3.1, (data, _) {
    for (var i = 0; i < data.length; i++) {
      data[i] = _white();
    }
  });

  // Random strikes with a fast attack and exponential ring-down. A brief
  // taper at both ends keeps a partially decayed strike off the loop seam.
  web.AudioBuffer strikes(double perSecond, double decay, double seconds) {
    final fall = math.exp(-1 / (_rate * decay));
    return _generate(seconds, (data, _) {
      var envelope = 0.0;
      for (var i = 0; i < data.length; i++) {
        envelope *= fall;
        if (_random.nextDouble() < perSecond / _rate) {
          envelope = .2 + .8 * _random.nextDouble();
        }
        final edge = math.min(i, data.length - 1 - i);
        data[i] = _white() * envelope * math.min(1, edge / (.004 * _rate));
      }
    });
  }

  // Discrete wall reflections, then a dense, exponentially decaying tail.
  late final tunnel = _generate(1.15, (data, ch) {
    final start = ((.024 + ch * .007) * _rate).round();
    final fall = math.exp(-6 / data.length);
    var level = 2 / math.sqrt(.1 * _rate);
    for (var i = start; i < data.length; i++) {
      data[i] = _white() * level;
      level *= fall;
    }
    data[start] = .61;
    data[((.052 - .0035 * ch) * _rate).round()] = -.39;
    data[((.083 + .0045 * ch) * _rate).round()] = .28;
  });

  // Falling chassis resonance, a short metallic knock and loose debris.
  late final impact = _generate(.65, (data, _) {
    var phase = 0.0;
    var rattle = 0.0;
    for (var i = 0; i < data.length; i++) {
      final t = i / _rate;
      phase += 2 * math.pi * (48 + 92 * math.exp(-32 * t)) / _rate;
      rattle += .26 * (_white() - rattle);
      final body = .95 * math.sin(phase) * math.exp(-10 * t);
      final knock = .24 * math.sin(2 * math.pi * 413 * t) * math.exp(-40 * t);
      data[i] =
          math.min(1, 520 * t) * (body + knock + rattle * math.exp(-17 * t));
    }
  }, channels: 1);

  // A slap, then the water that was thrown up coming down again.
  late final splash = _generate(1.5, (data, _) {
    var low = 0.0, soft = 0.0;
    for (var i = 0; i < data.length; i++) {
      final t = i / _rate, w = _white();
      low += .045 * (w - low);
      soft += .34 * (w - soft);
      final slap = 3.4 * low * math.exp(-13 * t);
      final spray = soft * (1 - math.exp(-26 * t)) * math.exp(-3.4 * t) * .62;
      data[i] = math.min(1, 260 * t) * (slap + spray);
    }
  });

  // Two gliding, slightly raspy calls with different lengths and pitches.
  late final gull = _generate(1.34, (data, _) {
    for (final (onset, duration, base) in [(0.0, .68, 760), (.82, .5, 710)]) {
      var phase = 0.0;
      for (var i = 0; i < duration * _rate; i++) {
        final t = i / _rate;
        final u = t / duration;
        final pitch =
            base +
            460 * math.sin(math.pi * math.sqrt(u)) -
            180 * u +
            18 * math.sin(74 * t);
        phase += 2 * math.pi * pitch / _rate;
        data[(onset * _rate).round() + i] =
            math.sin(math.pi * u) *
            (.65 * math.sin(phase) +
                .3 * math.sin(2 * phase) +
                .12 * math.sin(3 * phase) +
                .04 * _white());
      }
    }
  }, channels: 1);
}
