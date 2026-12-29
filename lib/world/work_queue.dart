import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart' show debugPrint;

/// Whether something being loaded is still wanted, remembering if it ever was
/// not. A loader that gave up part way returns nothing, just like one that
/// found no file. Someone who jumped away and straight back must not have the
/// place marked as missing for good.
class Wish {
  Wish(this._wanted);
  final bool Function() _wanted;
  bool _lapsed = false;

  bool call() {
    final now = _wanted();
    if (!now) _lapsed = true;
    return now;
  }

  /// What to make of a loader that returned nothing.
  bool get reallyMissing => !_lapsed;
}

/// Spreads slow building work over many frames so driving never stutters.
/// A job is an iterable that does a small piece of work per step.
class WorkQueue {
  final _jobs = ListQueue<Iterator<void>>();
  final _urgent = ListQueue<Iterator<void>>();

  void add(Iterable<void> job, {bool urgent = false, bool Function()? keep}) {
    final kept = keep == null ? job : _whileKept(job, keep);
    (urgent ? _urgent : _jobs).add(kept.iterator);
  }

  /// [job] with word of its end, also when a step fails: nobody should wait
  /// behind the loading cover for something that will never be built.
  static Iterable<void> reporting(
    Iterable<void> job,
    void Function() ended,
  ) sync* {
    try {
      yield* job;
    } finally {
      ended();
    }
  }

  Iterable<void> _whileKept(Iterable<void> job, bool Function() keep) sync* {
    final steps = job.iterator;
    while (keep() && steps.moveNext()) {
      yield null;
    }
  }

  /// A loader waiting for a job must also wake up if a step fails.
  Future<void> finish(Iterable<void> job, {bool Function()? keep}) {
    final done = Completer<void>();
    add(() sync* {
      try {
        yield* keep == null ? job : _whileKept(job, keep);
        done.complete();
      } catch (e, stack) {
        done.completeError(e, stack);
      }
    }());
    return done.future;
  }

  int get length => _jobs.length + _urgent.length;

  /// Steps done so far. While this grows, the world is still being built.
  int steps = 0;

  /// Runs steps until [milliseconds] have passed.
  void run(double milliseconds) {
    final watch = Stopwatch()..start();
    final limit = (milliseconds * 1000).round();
    while (length > 0 && watch.elapsedMicroseconds < limit) {
      final from = _urgent.isNotEmpty ? _urgent : _jobs;
      try {
        steps++;
        if (from.first.moveNext()) continue;
      } catch (e, stack) {
        debugPrint('World job failed: $e\n$stack');
      }
      from.removeFirst();
    }
  }
}
