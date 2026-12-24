import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/map/ride.dart';
import 'package:tayar/map/way.dart';
import 'package:tayar/map/whereabouts.dart';
import 'package:tayar/providers.dart';

import 'map_support.dart';

/// A ride to order `one`, with its GPS and its shop in the test's hands.
void ride(
  void Function(FakeAsync time, RideCore core, HeldGps gps, Ride Function() now)
  what, {
  RideCore? core,
  HeldGps? gps,
}) {
  TestWidgetsFlutterBinding.ensureInitialized();
  fakeAsync((time) {
    final shop = core ?? RideCore();
    final held = gps ?? HeldGps();
    final box = ProviderContainer(
      overrides: [
        tayarCoreProvider.overrideWithValue(shop),
        whereaboutsProvider.overrideWith((_, _) => held),
      ],
    );
    final watched = box.listen(rideProvider('one'), (_, _) {});
    time.flushMicrotasks();
    what(time, shop, held, watched.read);
    box.dispose();
    time.flushMicrotasks();
    expect(held.on, isFalse, reason: 'the GPS rests once nobody looks');
    expect(time.nonPeriodicTimerCount, 0, reason: 'and nothing waits');
  });
}

/// Goes along a road, the made-up one unless told, a reading a second.
void go(
  FakeAsync time,
  HeldGps gps,
  double from,
  double to, {
  List<Spot> way = const [shopAt, corner, doorAt],
}) {
  final road = Line(way);
  for (var m = from; m <= to; m += 9) {
    gps.at(road.spot(m));
    time.elapse(const Duration(seconds: 1));
  }
}

void main() {
  test('the first reading asks for a road, and the rider is put on it', () {
    ride((time, core, gps, now) {
      expect(now().here, isNull);
      gps.at(shifted(shopAt, 12, 30));
      time.flushMicrotasks();
      expect(core.roadsAsked, hasLength(1));
      final r = now();
      expect(r.here!.onRoad, isTrue);
      // On the street itself, not 12 metres beside it.
      expect(r.here!.spot.$2, closeTo(shopAt.$2, 1e-7));
      expect(r.here!.bearing, closeTo(0, .1));
      expect(r.left, closeTo(1008, 5));
      expect(r.there, isFalse);
    });
  });

  test('on the road nothing more is asked, all the way to the door', () {
    ride((time, core, gps, now) {
      go(time, gps, 0, 1010);
      expect(core.roadsAsked, hasLength(1));
      expect(now().there, isTrue, reason: 'there: ${now().left} m left');
    });
  });

  test('off the road another is asked for, once in five seconds at most', () {
    ride((time, core, gps, now) {
      go(time, gps, 0, 200);
      // Fast, away from the road: 70 metres off after four seconds. The answer
      // here is the same road from the shop, so they stay off it.
      for (var i = 1; i <= 24; i++) {
        gps.at(shifted(shopAt, -20.0 * i, 200));
        time.elapse(const Duration(seconds: 1));
      }
      expect(core.roadsAsked.length, inInclusiveRange(5, 6));
      expect(now().here!.onRoad, isFalse, reason: 'drawn where they are');
      expect(now().road, isNotNull, reason: 'the old line stays meanwhile');
    });
  });

  test('a shop far from any street is not asked every five seconds', () {
    ride((time, core, gps, now) {
      core.way = const [corner, doorAt];
      gps.at(shifted(corner, -120, 0), speed: 0);
      time.elapse(const Duration(minutes: 1));
      expect(core.roadsAsked, hasLength(1), reason: 'the answer is the same');
      // They set off, still beside every street.
      for (var i = 1; i <= 6; i++) {
        gps.at(shifted(corner, -120, 10.0 * i));
        time.elapse(const Duration(seconds: 1));
      }
      expect(core.roadsAsked, hasLength(2));
    });
  });

  group('the road ends far from the door', () {
    // A compound whose streets are on no map: 400 metres north of the end.
    final inside = shifted(doorAt, 0, 400);

    test('that is not there; it is said how far is left', () {
      ride((time, core, gps, now) {
        go(time, gps, 0, 1037);
        expect(now().there, isFalse);
        expect(now().beyond, closeTo(400, 10));
        // Into the compound: nothing to ask, less and less left, and there.
        for (var north = 10; north <= 340; north += 10) {
          gps.at(shifted(doorAt, 0, north.toDouble()));
          time.elapse(const Duration(seconds: 1));
        }
        expect(now().there, isFalse);
        expect(now().beyond, closeTo(60, 5));
        expect(core.roadsAsked, hasLength(1));
        gps.at(shifted(doorAt, 0, 375));
        time.flushMicrotasks();
        expect(now().there, isTrue);
        expect(now().beyond, isNull);
      }, core: RideCore(stop: inside));
    });

    test('somebody who rides away from there wants a road again', () {
      ride((time, core, gps, now) {
        go(time, gps, 0, 1037);
        for (var south = 10; south <= 90; south += 10) {
          gps.at(shifted(doorAt, 0, -south.toDouble()));
          time.elapse(const Duration(seconds: 1));
        }
        expect(now().beyond, isNull);
        expect(core.roadsAsked, hasLength(2));
      }, core: RideCore(stop: inside));
    });
  });

  group('a road of no length: they stand where it ends', () {
    void stand(Spot door, void Function(Ride now) sees) {
      final core = RideCore(stop: door)..way = const [doorAt, doorAt];
      ride((time, core, gps, now) {
        for (var i = 0; i < 5; i++) {
          gps.at(shifted(doorAt, i.isEven ? 6 : -6, 4), speed: 0);
          time.elapse(const Duration(seconds: 1));
        }
        expect(core.roadsAsked, hasLength(1));
        expect(now().here!.onRoad, isFalse, reason: 'it has no direction');
        sees(now());
      }, core: core);
    }

    test('the door is here', () {
      stand(doorAt, (now) => expect(now.there, isTrue));
    });

    test('the door is further on, inside', () {
      stand(shifted(doorAt, 0, 300), (now) {
        expect(now.there, isFalse);
        expect(now.beyond, closeTo(300, 10));
      });
    });
  });

  test('cancelled while a road is on its way: that one is not taken', () {
    ride((time, core, gps, now) {
      final answer = core.thinking = Completer();
      gps.at(corner, speed: 0);
      time.flushMicrotasks();
      expect(core.roadsAsked, hasLength(1));
      core
        ..state = StopState.cancelled
        ..way = const [corner, shopAt]
        ..changed();
      time.flushMicrotasks();
      gps.at(corner, speed: 0);
      time.flushMicrotasks();
      expect(core.roadsAsked, hasLength(1), reason: 'one question at a time');
      core.thinking = null;
      answer.complete();
      time.flushMicrotasks();
      expect(core.roadsAsked, hasLength(2), reason: 'asked again at once');
      expect(now().road!.points.last, shopAt);
    });
  });

  test('no signal: it asks again by itself while the rider stands', () {
    ride((time, core, gps, now) {
      core.signal = false;
      gps.at(shopAt, speed: 0);
      time.flushMicrotasks();
      expect(now().noRoad?.lost, isTrue);
      expect(now().road, isNull, reason: 'never a line that is not a road');
      time.elapse(const Duration(seconds: 6));
      expect(core.roadsAsked, hasLength(2));
      core.signal = true;
      time.elapse(const Duration(seconds: 6));
      expect(now().road, isNotNull);
      expect(now().noRoad, isNull);
      time.elapse(const Duration(minutes: 5));
      expect(core.roadsAsked, hasLength(3), reason: 'it has its road');
    });
  });

  test('out of the basement the road is asked for with the list', () {
    ride((time, core, gps, now) {
      core
        ..signal = false
        ..changed();
      gps.at(shopAt, speed: 0);
      // Long enough to be asking twice a minute only.
      time.elapse(const Duration(seconds: 75));
      final before = core.roadsAsked.length;
      core
        ..signal = true
        ..changed();
      time.elapse(const Duration(seconds: 1));
      expect(core.roadsAsked, hasLength(before + 1));
      expect(now().road, isNotNull);
      core
        ..signal = false
        ..changed();
      time.elapse(const Duration(seconds: 1));
      core
        ..signal = true
        ..changed();
      time.elapse(const Duration(seconds: 40));
      expect(core.roadsAsked, hasLength(before + 1), reason: 'it has its road');
    });
  });

  test('a shop with no road to give is not asked every five seconds', () {
    ride((time, core, gps, now) {
      core.way = null;
      gps.at(shopAt, speed: 0);
      time.elapse(const Duration(minutes: 5));
      expect(core.roadsAsked.length, inInclusiveRange(8, 14));
      expect(now().noRoad?.lost, isFalse);
    });
  });

  test('a kilometre by road is not there, though the door is near', () {
    // Down one side of the avenue, round, and back up the other.
    final core = RideCore(stop: shifted(shopAt, 25, 100))
      ..way = [
        shopAt,
        shifted(shopAt, 0, 600),
        shifted(shopAt, 25, 600),
        shifted(shopAt, 25, 100),
      ];
    ride((time, core, gps, now) {
      gps.at(shifted(shopAt, 0, 100));
      time.flushMicrotasks();
      expect(
        metersBetween(now().here!.spot, core.stop!),
        lessThan(40),
        reason: 'the test means to pass the door',
      );
      expect(now().there, isFalse);
      expect(now().left, closeTo(1025, 5));
    }, core: core);
  });

  group('why the rider is not on the map', () {
    test('location switched off, and on again from the shade', () {
      ride((time, core, gps, now) {
        expect(now().blind, Blind.off);
        gps.flip(on: true);
        time.flushMicrotasks();
        expect(now().blind, isNull);
        gps.at(shopAt);
        time.flushMicrotasks();
        expect(now().here, isNotNull);
        gps.flip(on: false);
        time.flushMicrotasks();
        expect(now().blind, Blind.off);
        expect(now().road, isNotNull, reason: 'what is known stays');
      }, gps: HeldGps()..blind = Blind.off);
    });

    test('the question could not be put: it can be put again', () {
      ride((time, core, gps, now) {
        expect(now().blind, Blind.denied);
        gps
          ..mute = false
          ..flip(on: true);
        time.flushMicrotasks();
        expect(now().blind, isNull);
        expect(gps.on, isTrue);
      }, gps: HeldGps()..mute = true);
    });

    test('twenty seconds with no satellites are said, and forgotten', () {
      ride((time, core, gps, now) {
        time.elapse(const Duration(seconds: 19));
        expect(now().blind, isNull);
        time.elapse(const Duration(seconds: 2));
        expect(now().blind, Blind.noFix);
        gps.at(shopAt);
        time.flushMicrotasks();
        expect(now().blind, isNull);
        expect(now().here, isNotNull);
      });
    });

    test('a reading streets away is not drawn over a good one', () {
      ride((time, core, gps, now) {
        go(time, gps, 0, 100);
        final before = now().here!.spot;
        gps.at(shifted(shopAt, 400, 100), accuracy: 120, speed: 0);
        time.flushMicrotasks();
        expect(now().here!.spot, before);
        expect(core.roadsAsked, hasLength(1));
      });
    });
  });

  test('at the door with no road to be had, near is enough', () {
    ride((time, core, gps, now) {
      gps.at(shifted(doorAt, 0, 15), speed: 0);
      time.elapse(const Duration(seconds: 1));
      expect(now().there, isFalse, reason: 'one reading, and no answer yet');
      gps.at(shifted(doorAt, 0, 15), speed: 0);
      time.flushMicrotasks();
      expect(now().there, isTrue);
    }, core: RideCore()..signal = false);
  });

  test('a cancelled order goes back to the shop', () {
    const back = [doorAt, corner, shopAt];
    ride((time, core, gps, now) {
      go(time, gps, 0, 1010, way: back);
      expect(now().there, isTrue);
      expect(metersBetween(now().here!.spot, shopAt), lessThan(40));
    }, core: RideCore(state: StopState.cancelled)..way = back);
  });
}
