import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/drive_surface.dart';
import 'package:highway1/core/features.dart';
import 'package:highway1/core/solids.dart';
import 'package:highway1/game/collisions.dart';
import 'package:highway1/game/journey.dart';
import 'package:highway1/sim/car/car.dart';
import 'package:highway1/ui/game_ui.dart';

import 'collisions_test.dart' show Level, r0;

/// Drives square into a wall at [mph] and lets the car settle.
Car crash(double mph) {
  final spot = r0.at(3500).position;
  final car = Car(DriveSurface([], Level(spot.y)))
    ..reset(spot, 0, speed: mph * .44704);
  final contacts = Collisions(r0, RoadFeatures(), []);
  final wall = V3(spot.x, 0, spot.z - 14);
  contacts.buildings.add(
    'wall',
    Block(
      [
        for (final (x, z) in const [(-20, -4), (20, -4), (20, 4), (-20, 4)])
          V3(wall.x + x, 0, wall.z + z),
      ],
      spot.y - 2,
      spot.y + 20,
    ),
  );
  for (var i = 0; i < 180; i++) {
    contacts.step(car, 3500, 1 / 60, const DriveInput());
    contacts.blows.forEach(car.damage.take);
  }
  return car;
}

void main() {
  test('town speeds dent the car, highway speeds end it', () {
    for (final mph in [10.0, 25.0, 40.0]) {
      expect(crash(mph).damage.wrecked, isFalse, reason: '$mph mph');
    }
    expect(crash(25).damage.total, greaterThan(.05));
    for (final mph in [60.0, 90.0]) {
      expect(crash(mph).damage.wrecked, isTrue, reason: '$mph mph');
    }
  });

  test('a wrecked car does not pull away until it is repaired', () {
    final car = crash(70);
    car.reset(V3.zero, 0);
    car.step(4, const DriveInput(throttle: 1));
    expect(car.state.speed.abs(), lessThan(1.5));
    car.damage.repair();
    car.step(4, const DriveInput(throttle: 1));
    // On dirt.
    expect(car.state.speed, greaterThan(8));
  });

  test('wrecking the car ends a chapter, once', () {
    final j = Journey()..start(0);
    j.fail('You wrecked the car');
    expect(j.state, LegState.failed);
    expect(j.reason, 'You wrecked the car');
    j.fail('again');
    expect(j.reason, 'You wrecked the car');
    expect(j.stamps, 0);
    expect(j.start(0), isTrue);
  });

  testWidgets('outside the story there is one clear way on', (t) async {
    var restarts = 0, quits = 0;
    final m = GameUiModel(store: Store())
      ..onRestart = (() => restarts++)
      ..onQuit = (() => quits++);
    await t.pumpWidget(MaterialApp(home: GameUi(model: m)));
    m.start(1000);
    if (m.firstDrive) m.back();
    m.showWreck();
    await t.pumpAndSettle();
    expect(find.text('The car is wrecked'), findsOneWidget);
    await t.tap(find.text('Repair and carry on'));
    await t.pump();
    expect(m.screen, UiScreen.driving);
    expect(restarts, 1);
    m.showWreck();
    await t.pumpAndSettle();
    await t.tap(find.text('Start menu'));
    await t.pump();
    expect(m.screen, UiScreen.start);
    expect(quits, 1);
    await t.pump(const Duration(seconds: 13));
  });
}
