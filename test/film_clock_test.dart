import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/game/opening.dart';

void main() {
  /// Plays [seconds] of film at [hz] to a clock that moves in [chunk] steps.
  /// Returns the least even frame, as a share of a frame, and the final gap.
  (double, double) play(double hz, double chunk, {double late = 0}) {
    var time = 0.0, worst = 0.0;
    final dt = 1 / hz;
    for (var i = 1; i <= 20 * hz; i++) {
      final now = i * dt - late;
      final clock = math.max(0.0, (now / chunk).floorToDouble() * chunk);
      final next = clock > 0 ? followMusic(time, dt, clock) : time + dt;
      worst = math.max(worst, ((next - time) / dt - 1).abs());
      time = next;
    }
    return (worst, (time - (20 - late)).abs());
  }

  test('an uneven sound clock never shakes the camera', () {
    for (final hz in [30.0, 60.0, 100.0, 144.0]) {
      for (final chunk in [.0029, .0107, .0213, .046]) {
        final (worst, apart) = play(hz, chunk);
        expect(worst, lessThan(.101), reason: '$hz Hz, $chunk s steps');
        expect(apart, lessThan(.05), reason: '$hz Hz, $chunk s steps');
      }
    }
  });

  test('music that starts a little late is caught up with, unseen', () {
    final (worst, apart) = play(100, .0107, late: .12);
    expect(worst, lessThan(.101));
    expect(apart, lessThan(.05));
  });

  test('a page that slept catches up, a stalled sound is waited for', () {
    expect(followMusic(5, .01, 9), 9);
    expect(followMusic(5, .01, 4), 5);
  });
}
