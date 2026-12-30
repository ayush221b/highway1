import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/game/frame_pace.dart';
import 'package:highway1/game/graphics_card.dart';

/// Plays [seconds] on a screen of [hz]; each frame needs [work] seconds and
/// shows at the next refresh the limiter allows.
void play(
  FramePace pace,
  double hz,
  double seconds,
  double Function(math.Random) work, {
  bool auto = false,
}) {
  final r = math.Random(4), tick = 1 / hz;
  for (var t = 0.0; t < seconds;) {
    final need = math.max(1, (work(r) / tick).ceil());
    final cap = pace.limit == null ? 1 : (hz / pace.limit!).round();
    final gap = math.max(need, cap) * tick;
    pace.frame(gap, auto: auto);
    t += gap;
  }
}

/// A machine whose graphics chip needs [atFull] seconds for a window of
/// [window] pixels at the best level, and in proportion to the pixels below
/// it, a little less for each level's missing parts.
class Machine {
  Machine(this.pace, this.atFull, {this.hz = 60, this.window = 4550400}) {
    pace.window = window;
  }
  final FramePace pace;
  final double hz, window;
  double atFull;
  final r = math.Random(7);
  var time = 0.0, late = 0, frames = 0;
  final levels = <(double, PictureStep)>[];

  double get need {
    final s = pace.step.scale(window);
    return atFull * s * s * math.pow(.9, pace.step.index);
  }

  void run(double seconds) {
    final end = time + seconds, tick = 1 / hz;
    late = frames = 0;
    while (time < end) {
      final cap = pace.limit == null ? 1 : (hz / pace.limit!).round();
      final work = need * (.94 + r.nextDouble() * .12);
      final gap = math.max(cap, math.max(1, (work / tick).ceil())) * tick;
      pace.frame(gap, auto: true);
      if (pace.wantsDrawing) pace.drew(work * 1000);
      time += gap;
      frames++;
      if (gap > tick * (cap + .5)) late++;
      if (levels.isEmpty || levels.last.$2 != pace.step) {
        levels.add((time, pace.step));
      }
    }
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

  test('a 60 Hz screen that slips now and then stays at 60', () {
    final p = FramePace();
    play(p, 60, 30, (r) => r.nextDouble() < .2 ? .02 : .012);
    expect(p.limit, isNull);
  });

  test('an even 30 instead of an uneven 40', () {
    final p = FramePace();
    play(p, 60, 12, (r) => .012 + r.nextDouble() * .012);
    expect(p.limit, closeTo(30, .1));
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
    p.begin(PictureStep.full);
    expect(p.limit, isNull);
  });

  group('the first level', () {
    String angle(String name) =>
        'ANGLE (Vendor, ANGLE Metal Renderer: $name, Unspecified Version)';

    test('comes from the graphics chip', () {
      for (final (name, want) in [
        (angle('Apple M1'), CardClass.slow),
        (angle('Apple M2'), CardClass.slow),
        (angle('Apple M1 Pro'), CardClass.middling),
        (angle('Apple M1 Max'), CardClass.fast),
        (angle('Apple M4'), CardClass.middling),
        (angle('Apple M4 Max'), CardClass.fast),
        (
          'ANGLE (Intel, Intel(R) UHD Graphics 620 (0x00003EA0) '
              'Direct3D11 vs_5_0 ps_5_0, D3D11)',
          CardClass.slow,
        ),
        (
          'ANGLE (Intel, Intel(R) Iris(R) Xe Graphics (0x00009A49) '
              'Direct3D11 vs_5_0 ps_5_0, D3D11)',
          CardClass.slow,
        ),
        (
          'ANGLE (AMD, AMD Radeon(TM) Graphics (0x00001638) '
              'Direct3D11 vs_5_0 ps_5_0, D3D11)',
          CardClass.slow,
        ),
        (
          'ANGLE (AMD, AMD Radeon RX 6700 XT (0x000073DF) '
              'Direct3D11 vs_5_0 ps_5_0, D3D11)',
          CardClass.fast,
        ),
        (
          'ANGLE (NVIDIA, NVIDIA GeForce RTX 3060 (0x00002504) '
              'Direct3D11 vs_5_0 ps_5_0, D3D11)',
          CardClass.fast,
        ),
        (
          'ANGLE (NVIDIA, NVIDIA GeForce GTX 1050 (0x00001C81) '
              'Direct3D11 vs_5_0 ps_5_0, D3D11)',
          CardClass.middling,
        ),
        ('Google SwiftShader', CardClass.slow),
        // Safari and Firefox do not say which chip it is.
        ('Apple GPU', CardClass.middling),
        ('Apple M1, or similar', CardClass.middling),
        ('', CardClass.middling),
        (null, CardClass.middling),
      ]) {
        expect(cardClass(name), want, reason: '$name');
      }
    });

    test('is lower on slower machines', () {
      final steps = [
        for (final c in [CardClass.fast, CardClass.middling, CardClass.slow])
          FramePace.firstStep(c).index,
      ];
      expect(steps.first, 0);
      expect(steps, orderedEquals([...steps]..sort()));
      expect(steps.toSet(), hasLength(3));
    });

    test('has a short name for people', () {
      expect(cardName(angle('Apple M1')), 'Apple M1');
      expect(
        cardName(
          'ANGLE (NVIDIA, NVIDIA GeForce RTX 3060 (0x00002504) '
          'Direct3D11 vs_5_0 ps_5_0, D3D11)',
        ),
        'NVIDIA GeForce RTX 3060',
      );
      expect(cardName(null), 'not given by the browser');
    });
  });

  group('the most pixels drawn', () {
    test('does not grow with the window', () {
      for (final step in PictureStep.values.skip(1)) {
        for (final window in [2.3e6, 4.55e6, 8.3e6, 14.7e6]) {
          final s = step.scale(window);
          expect(s, lessThanOrEqualTo(1));
          expect(s * s * window, lessThanOrEqualTo(step.pixels + 1));
        }
      }
    });

    test('is everything at the best level and in small windows', () {
      expect(PictureStep.full.scale(14.7e6), 1);
      expect(PictureStep.least.scale(5e5), 1);
    });

    test('falls with each level', () {
      for (var i = 1; i < PictureStep.values.length; i++) {
        expect(
          PictureStep.values[i].pixels,
          lessThan(PictureStep.values[i - 1].pixels),
        );
      }
    });
  });

  group('Auto', () {
    test('drops within a second when most frames are late', () {
      final p = FramePace(), m = Machine(p, .030)..run(1);
      expect(m.levels[1].$1, lessThan(1));
      // Far from good enough: two levels at once.
      final q = FramePace(), slow = Machine(q, .060)..run(1);
      expect(slow.levels[1].$2.index, greaterThanOrEqualTo(2));
    });

    test('one long frame is not a slow machine', () {
      final p = FramePace();
      play(p, 60, 3, (_) => .01, auto: true);
      for (var i = 0; i < 6; i++) {
        p.frame(.2, auto: true);
        play(p, 60, 2, (_) => .01, auto: true);
      }
      for (var i = 0; i < 3; i++) {
        p.frame(.13, auto: true);
      }
      play(p, 60, .2, (_) => .01, auto: true);
      expect(p.step, PictureStep.full);
    });

    test('holds 60 within two seconds from a sensible guess', () {
      // Four times slower than the window needs at the best level.
      final p = FramePace()..begin(FramePace.firstStep(CardClass.slow));
      final m = Machine(p, .036)..run(2);
      m.run(3);
      expect(m.late, 0);
      expect(p.limit, isNull);
    });

    test('goes up on a machine that was guessed too low', () {
      final p = FramePace()..begin(FramePace.firstStep(CardClass.slow));
      Machine(p, .008).run(30);
      expect(p.step, PictureStep.full);
    });

    test('does not try a level that cannot work', () {
      // An M1 as far as anyone can tell: fine at Low, twice too slow above.
      final p = FramePace()..begin(FramePace.firstStep(CardClass.slow));
      final m = Machine(p, .085)..run(240);
      expect(m.levels.map((l) => l.$2), [PictureStep.low]);
      expect(m.late, 0);
    });

    test('tries a level that might work less and less often', () {
      final p = FramePace()..begin(FramePace.firstStep(CardClass.slow));
      final m = Machine(p, .050)..run(240);
      expect(m.levels.length, inInclusiveRange(3, 9));
      expect(m.late / m.frames, lessThan(.02));
    });

    test('a new place keeps the level', () {
      final p = FramePace();
      final m = Machine(p, .040)..run(6);
      final settled = p.step;
      expect(settled, isNot(PictureStep.full));
      p.reset();
      expect(p.step, settled);
      m.run(2);
      expect(m.late, 0);
    });

    test('a map in front of the road changes neither level nor cap', () {
      final p = FramePace()..begin(FramePace.firstStep(CardClass.slow));
      final m = Machine(p, .220)..run(8);
      expect(p.limit, closeTo(30, .1));
      for (var i = 0; i < 300; i++) {
        p
          ..reset()
          ..frame(.05, auto: true);
      }
      m.run(5);
      expect(p.limit, closeTo(30, .1));
      expect(p.refresh, closeTo(1 / 60, 1e-6));
      p.resized(2e6);
      expect(p.limit, isNull);
      m.run(5);
      expect(p.limit ?? 60, lessThanOrEqualTo(60));
    });

    test('settles for an even 30 when nothing holds 60', () {
      final p = FramePace()..begin(FramePace.firstStep(CardClass.slow));
      final m = Machine(p, .220)..run(8);
      expect(p.limit, closeTo(30, .1));
      m.run(20);
      expect(m.late / m.frames, lessThan(.05));
    });

    test('goes back to 60 when the road gets easier', () {
      final p = FramePace()..begin(FramePace.firstStep(CardClass.slow));
      final m = Machine(p, .220)..run(8);
      expect(p.limit, isNotNull);
      m
        ..atFull = .030
        ..run(60);
      expect(p.limit, isNull);
    });

    test('does not go below Low to pass 60 on a fast screen', () {
      final p = FramePace();
      Machine(p, .050, hz: 120).run(40);
      expect(p.step.index, lessThanOrEqualTo(PictureStep.low.index));
      expect(p.limit, anyOf(isNull, closeTo(60, .1)));
    });

    test('says once what it settled on, and again after a change', () {
      final p = FramePace();
      final m = Machine(p, .008);
      var told = 0;
      void run(double seconds) {
        for (var t = 0.0; t < seconds; t += .1) {
          m.run(.1);
          if (p.settled()) told++;
        }
      }

      run(20);
      expect(told, 1);
      m.atFull = .040;
      run(8);
      expect(told, 2);
    });
  });
}
