import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/core/contracts.dart';
import 'package:highway1/core/game_log.dart';
import 'package:highway1/game/journey.dart';
import 'package:highway1/world/secret_door.dart';

Journey running(int index) =>
    Journey(times: List.filled(index, 300.0))..start(index);

void frame(
  Journey j, {
  double dt = 1,
  double? at,
  double speed = 0,
  double? hit,
  double damage = 0,
  double? hour,
  bool photo = false,
}) {
  final leg = legs[j.index];
  j.tick(
    dt,
    s: at ?? leg.end,
    speed: speed,
    hit: hit,
    damage: damage,
    hour: hour ?? leg.hourAt(j.seconds + dt),
    photoTaken: photo,
  );
}

final legs = Journey().legs;

void main() {
  test('only the next leg and replays start, and the fastest run wins', () {
    final writes = <double>[];
    final log = LocalLog(() => null, (_) {});
    final j = Journey()
      ..log = log
      ..onBest = (_, seconds) => writes.add(seconds);
    frame(j);
    expect(j.state, LegState.ready);
    expect(j.start(-1), isFalse);
    expect(j.start(legs.length), isFalse);
    expect(j.start(1), isFalse);
    expect(j.start(0), isTrue);
    frame(j, at: legs.first.end - .1);
    expect(j.state, LegState.running);
    frame(j, dt: 200);
    expect(j.state, LegState.done);
    frame(j);
    expect(j.seconds, 201);
    for (final t in [250.0, 180.0]) {
      j.start(0);
      frame(j, dt: t);
    }
    expect(writes, [201, 180]);
    expect(j.best(0), 180);
    expect(j.stamps, 1);
    expect(j.next, 1);
    expect(log.events.first, containsPair('replay', false));
    expect(log.events[2], containsPair('replay', true));
    expect(log.events[3], containsPair('best', 201));
    expect(log.events.last, containsPair('event', 'leg_done'));
    j.leave();
    expect(j.leg, isNull);
    expect(j.next, 1);
  });

  test('even a brush on the last frame costs the tunnel stamp', () {
    final j = running(1)..log = LocalLog(() => null, (_) {});
    frame(j, hit: 0);
    frame(j);
    expect(j.state, LegState.failed);
    expect(j.reason, isNotEmpty);
    expect(j.log, isNotNull);
    expect((j.log as LocalLog).events.single, containsPair('reason', j.reason));
    expect(j.best(1), isNull);
    j.start(1);
    expect(j.reason, isNull);
    expect(j.seconds, 0);
    frame(j);
    expect(j.state, LegState.done);
  });

  test('breakfast clock starts at 8:20 and closes at 8:30 sharp', () {
    expect(legs[2].hour, closeTo(8 + 1 / 3, 1e-6));
    final j = running(2);
    frame(j, hour: 8.5, at: legs[2].start);
    expect(j.state, LegState.failed);
    j.start(2);
    frame(j, dt: 333);
    expect(j.state, LegState.done);
  });

  test('the shutter and a full stop must coincide at Pigeon Point', () {
    final j = running(3);
    frame(j, at: legs[3].end - 1, photo: true);
    frame(j, speed: -2, photo: true);
    frame(j, speed: 1, photo: true);
    frame(j);
    expect(j.state, LegState.running);
    frame(j, photo: true, at: legs[3].photoHere);
    expect(j.state, LegState.done);
    j.start(3);
    frame(j, at: legs[3].photoHere! + 1, photo: true);
    expect(j.state, LegState.failed);
  });

  test('the boards and night drive tolerate a scrape but not a crash', () {
    for (final i in [4, 7]) {
      final j = running(i);
      frame(j, hit: 3, speed: 25);
      expect(j.state, LegState.done);
      j.start(i);
      frame(j, hit: 3.1, at: legs[i].start);
      expect(j.state, LegState.failed);
    }
    expect(legs[5].weather, Weather.marineLayer);
    expect(legs[7].hour, greaterThanOrEqualTo(22));
  });

  test('Bixby accepts moving photos before sunset only', () {
    final j = running(6);
    frame(j, photo: true, hour: legs[6].before);
    expect(j.state, LegState.failed);
    j.start(6);
    frame(j, speed: 20);
    expect(j.state, LegState.running);
    frame(j, speed: 20, photo: true);
    expect(j.state, LegState.done);
  });

  test('Ragged Point counts accumulated driving seconds', () {
    final j = running(8);
    frame(j, at: legs[8].start, dt: 299);
    frame(j, dt: 1.01);
    expect(j.state, LegState.failed);
    j.start(8);
    frame(j, dt: 300);
    expect(j.state, LegState.done);
  });

  test('hand over the car only below a third damage', () {
    final j = running(9);
    frame(j, damage: 1 / 3);
    expect(j.state, LegState.failed);
    j.start(9);
    frame(j, damage: .33);
    expect(j.stamps, 10);
    expect(j.next, legs.length);
    expect(j.start(9), isTrue);
  });

  test('the secret is independent and reported once', () {
    final log = LocalLog(() => null, (_) {});
    var saves = 0;
    final j = Journey()
      ..log = log
      ..onSecret = () => saves++;
    j.findSecret(at: SecretDoor.along + .2);
    j.findSecret();
    expect(j.stamps, 0);
    expect(saves, 1);
    expect(j.secret, isTrue);
    expect(log.events.single['event'], 'secret_found');
    expect(log.events.single['s'], SecretDoor.along);
  });
}
