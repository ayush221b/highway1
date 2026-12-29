import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/game/starting.dart';
import 'package:highway1/world/work_queue.dart';

/// Seconds to finish [work] seconds of building when drawing alone takes
/// [draw] seconds a frame.
double wait(double work, double draw, double Function(double) budget) {
  var time = 0.0, last = draw;
  while (work > 0 && time < 1000) {
    final build = math.min(work, budget(last) / 1000);
    work -= build;
    last = draw + build;
    time += last;
  }
  return time;
}

void main() {
  test('a slow phone builds the world in seconds, not minutes', () {
    // Four seconds of building, on frames that take a third of a second.
    expect(wait(4, .33, (_) => 11), greaterThan(100));
    expect(wait(4, .33, coveredBudget), lessThan(20));
    // A fast computer is not slowed down.
    expect(
      wait(1, .006, coveredBudget),
      lessThan(wait(1, .006, (_) => 11) + .01),
    );
    expect(coveredBudget(double.infinity), 11);
    expect(coveredBudget(9), 120);
  });

  test('building counts its steps', () {
    final work = WorkQueue()..add(Iterable.generate(5));
    work.run(50);
    expect(work.length, 0);
    expect(work.steps, greaterThanOrEqualTo(5));
  });

  test('the cover hears of the end of a job, finished or failed', () {
    // The tunnel at Devil's Slide was one of the last jobs left when the
    // cover lifted: the drive began under a hill with no tunnel in it.
    final ended = <String>[];
    Iterable<void> broken() sync* {
      yield null;
      throw StateError('bad data');
    }

    final work = WorkQueue()
      ..add(
        WorkQueue.reporting(Iterable.generate(3), () => ended.add('tunnel')),
      )
      ..add(WorkQueue.reporting(broken(), () => ended.add('houses')));
    expect(ended, isEmpty);
    work.run(1000);
    expect(ended, ['tunnel', 'houses']);
    expect(work.length, 0);
  });

  test('jumping away and straight back does not lose the place', () {
    var here = true;
    final wish = Wish(() => here);
    expect(wish(), isTrue);
    expect(wish.reallyMissing, isTrue);
    here = false; // Jumped away: the loader sees this and gives up.
    expect(wish(), isFalse);
    here = true; // And back, before it has returned.
    expect(wish(), isTrue);
    expect(wish.reallyMissing, isFalse);
  });

  test('the reason shown is the real one', () {
    expect(startProblem(TimeoutException('x')), contains('too long'));
    for (final e in [
      'TypeError: Failed to fetch',
      'TypeError: Load failed',
      'AbortError: aborted',
      StateError('road.bin is missing'),
    ]) {
      expect(startProblem(e), contains('connection'));
    }
    expect(startProblem(StateError('shader')), contains('went wrong'));
  });
}
