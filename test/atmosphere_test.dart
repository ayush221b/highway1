import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/world/atmosphere.dart';

void main() {
  double bearing(double hour) {
    final sun = sunPosition(hour);
    return (math.atan2(sun.x, -sun.z) * 180 / math.pi) % 360;
  }

  test('late May at Bixby in PDT, compass bearings and height', () {
    expect(bearing(13.07), closeTo(180, .01));
    expect(math.asin(sunPosition(13.07).y) * 180 / math.pi, closeTo(74.7, .01));
    expect(bearing(5.97), closeTo(63.5, 1));
    expect(bearing(20.17), closeTo(296.5, 1));
    expect(sunPosition(5.97).y, closeTo(0, .01));
    expect(sunPosition(20.17).y, closeTo(0, .01));
    for (var h = 0; h < 24; h++) {
      final sun = sunPosition(h.toDouble());
      expect(sun.length, closeTo(1, 1e-10));
      expect((sun - sunPosition(24.0 + h)).length, lessThan(1e-10));
    }
  });

  test('clock takes the short path over midnight in either direction', () {
    for (final (a, b) in [(23.9, .1), (.1, 23.9)]) {
      final c = Conditions()..hour = a;
      final state = SkyState(c);
      c.hour = b;
      state.update(.05, c);
      expect(
        state.hour,
        a < 1 ? inExclusiveRange(0, a) : inExclusiveRange(a, 24),
      );
      expect(state.night, 1);
      state.update(2, c);
      expect(state.hour, closeTo(b, 1e-5));
    }
  });

  test('eye and weather ease and converge independently of frame rate', () {
    SkyState advance(int hz) {
      final c = Conditions()..hour = 14;
      final s = SkyState(c);
      c
        ..hour = 22
        ..weather = Weather.rain
        ..visibility = 800;
      for (var i = 0; i < hz * 2; i++) {
        final old = s.exposure;
        s.update(1 / hz, c);
        expect((old - s.exposure).abs(), lessThan(.04));
      }
      return s;
    }

    final a = advance(30), b = advance(120);
    expect(a.night, 1);
    expect(a.exposure, inExclusiveRange(1.5, 1.96));
    expect(a.exposure, closeTo(b.exposure, .01));
    expect(a.visibility, closeTo(b.visibility, 1e-6));
    expect(a.rain, closeTo(1 - math.exp(-1), 1e-8));
    expect(a.rain, closeTo(b.rain, 1e-8));
  });

  test(
    'a minute of rain wets the pavement, then it drains to the requested floor',
    () {
      final c = Conditions()..weather = Weather.rain;
      final s = SkyState(c);
      s.update(30, c);
      expect(s.wetness, .5);
      s.update(45, c);
      expect(s.wetness, 1);
      c
        ..weather = Weather.highCloud
        ..wetness = .15;
      s.update(90, c);
      expect(s.wetness, .5);
      s.update(180, c);
      expect(s.wetness, closeTo(.15, 1e-8));
      expect(s.cloud, closeTo(1, 1e-8));
      expect(c.hour, 16.5);
    },
  );
}
