import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/game/frame_pace.dart';

/// Plays [seconds] on a screen of [hz]; each frame needs [work] seconds and
/// shows at the next refresh the limiter allows.
void play(
  FramePace pace,
  double hz,
  double seconds,
  double Function(math.Random) work,
) {
  final r = math.Random(4), tick = 1 / hz;
  for (var t = 0.0; t < seconds;) {
    final need = math.max(1, (work(r) / tick).ceil());
    final cap = pace.limit == null ? 1 : (hz / pace.limit!).round();
    final gap = math.max(need, cap) * tick;
    pace.frame(gap);
    t += gap;
  }
}

void main() {
  test('keeps the full rate when every frame makes it', () {
    final p = FramePace();
    play(p, 120, 20, (_) => .007);
    expect(p.limit, isNull);
    expect(p.refresh, closeTo(1 / 120, 1e-6));
  });

  test('settles on an even 60 of 120 Hz and 50 of 100 Hz', () {
    for (final (hz, want) in [(120.0, 60.0), (100.0, 50.0), (144.0, 72.0)]) {
      final p = FramePace();
      play(p, hz, 20, (r) => .8 / hz + r.nextDouble() * .5 / hz);
      expect(p.limit, closeTo(want, .1), reason: '$hz Hz');
    }
  });

  test('never drops a 60 Hz screen to 30', () {
    final p = FramePace();
    play(p, 60, 30, (r) => .012 + r.nextDouble() * .012);
    expect(p.limit, isNull);
  });

  test('ignores loading and hidden tabs, and starts over when asked', () {
    final p = FramePace();
    for (var i = 0; i < 40; i++) {
      p.frame(.6);
      p.frame(1 / 120);
    }
    expect(p.limit, isNull);
    play(p, 120, 20, (r) => .006 + r.nextDouble() * .006);
    expect(p.limit, closeTo(60, .1));
    p.reset();
    expect(p.limit, isNull);
  });
}
