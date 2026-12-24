import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/map/way.dart';

/// Real roads of Cairo and 6 October.
final Map<String, ({Line line, double meters})> roads = {
  for (final r
      in ((jsonDecode(File('test/fixtures/way_roads.json').readAsStringSync())
                  as Map<String, dynamic>)['roads']
              as List)
          .cast<Map<String, dynamic>>())
    r['name'] as String: (
      line: Line(unpackLine(r['line'] as String)),
      meters: (r['meters'] as num).toDouble(),
    ),
};

double _bell(math.Random r) =>
    math.sqrt(-2 * math.log(1 - r.nextDouble())) *
    math.cos(2 * math.pi * r.nextDouble());

/// A rider goes along [road] at 9 metres a second, stopping at red lights. The
/// phone reads them a second apart, and is wrong the way a phone is: by about
/// [wrong] metres, to one side for a while and then to another.
Iterable<({double gone, Spot read, double speed})> ridden(
  Line road, {
  double wrong = 8,
  int seed = 1,
}) sync* {
  final dice = math.Random(seed);
  var (east, north) = (_bell(dice) * wrong, _bell(dice) * wrong);
  final keep = math.exp(-1 / 20);
  final fresh = wrong * math.sqrt(1 - keep * keep);
  var gone = 0.0;
  var red = 0;
  while (gone < road.length) {
    if (red > 0) {
      red--;
    } else {
      gone += 9;
      if (dice.nextDouble() < .02) red = 30;
    }
    east = east * keep + _bell(dice) * fresh;
    north = north * keep + _bell(dice) * fresh;
    yield (
      gone: math.min(gone, road.length),
      read: shifted(road.spot(gone), east, north),
      speed: red > 0 ? _bell(dice).abs() * .2 : 9,
    );
  }
}

void main() {
  test('a packed line opens as the points it was made of', () {
    // The example of Google's own page on the format.
    expect(unpackLine('_p~iF~ps|U_ulLnnqC_mqNvxq`@'), const [
      (38.5, -120.2),
      (40.7, -120.95),
      (43.252, -126.453),
    ]);
    expect(unpackLine(''), isEmpty);
  });

  test('our metres are the road service’s own, within half a per cent', () {
    for (final MapEntry(:key, :value) in roads.entries) {
      expect(
        value.line.length,
        closeTo(value.meters, value.meters * .005),
        reason: key,
      );
    }
  });

  test('bearings are a compass’s, and turns go the short way round', () {
    const here = (30.0, 31.0);
    expect(bearingBetween(here, (30.01, 31.0)), closeTo(0, .01));
    expect(bearingBetween(here, (30.0, 31.01)), closeTo(90, .01));
    expect(bearingBetween(here, (30.0, 30.99)), closeTo(270, .01));
    expect(metersBetween(here, towards(here, 200, 120)), closeTo(120, .01));
    expect(bearingBetween(here, towards(here, 200, 120)), closeTo(200, .01));
    expect(turnBetween(350, 10), 20);
    expect(turnBetween(10, 350), -20);
  });

  group('following a road that comes back beside itself', () {
    /// How much of the way the place is over 100 metres wrong. [place] tells
    /// where on the road a reading is, for each ride anew.
    double wrong(
      double Function(Spot read, double speed) Function(Line) place,
    ) {
      var (all, bad) = (0, 0);
      for (final name in ['maadi-1', 'maadi-3', 'nasr-4', 'heliopolis-3']) {
        final road = roads[name]!.line;
        for (var seed = 0; seed < 3; seed++) {
          final at = place(road);
          for (final r in ridden(road, seed: seed)) {
            all++;
            if ((at(r.read, r.speed) - r.gone).abs() > 100) bad++;
          }
        }
      }
      return bad / all;
    }

    test('the nearest point alone throws the rider across the avenue', () {
      // The first app's way. It shows that these roads are hard enough.
      expect(
        wrong(
          (road) =>
              (read, _) => road.fit(read)!.at,
        ),
        greaterThan(.03),
      );
    });

    test('the place is kept, on the speed of the phone alone', () {
      final share = wrong((road) {
        final follower = Follower(road);
        final course = Course();
        return (read, speed) {
          course.read(read, speed: speed);
          return follower.follow(read, heading: course.bearing).at;
        };
      });
      expect(share, lessThan(.002));
    });
  });

  test('a real ride never leaves the road it is on', () {
    for (final MapEntry(:key, :value) in roads.entries) {
      final road = Follower(value.line);
      final course = Course();
      for (final r in ridden(value.line, wrong: 5, seed: 4)) {
        course.read(r.read, speed: r.speed);
        final at = road.follow(r.read, heading: course.bearing);
        expect(at.lost, isFalse, reason: '$key at ${r.gone.round()} m');
      }
    }
  });

  group('off the road', () {
    // One long straight street, going north.
    final street = Line(const [(30, 31), (30.02, 31)]);

    test('70 metres from it is another road; 60 is still this one', () {
      final road = Follower(street)..follow(const (30.001, 31));
      final beside = road.follow(shifted(const (30.0015, 31), 60, 0));
      expect(beside.lost, isFalse);
      expect(beside.off, closeTo(60, .5));
      final gone = road.follow(shifted(const (30.0016, 31), 75, 0));
      expect(gone.lost, isTrue);
      // The road left is still counted from where they were last on it.
      expect(gone.at, beside.at);
      expect(road.follow(const (30.002, 31)).lost, isFalse);
    });

    test('riding back along it is noticed too, though it is under them', () {
      final road = Follower(street);
      for (var m = 0; m <= 500; m += 10) {
        road.follow(street.spot(m.toDouble()), heading: 0);
      }
      expect(road.follow(street.spot(450), heading: 180).lost, isFalse);
      final back = road.follow(street.spot(430), heading: 180);
      expect(back.off, lessThan(1));
      expect(back.lost, isTrue);
    });

    test('a short cut is found again where it meets the road', () {
      // North, a long loop to the east, and north again.
      final loop = Line([
        const (30, 31),
        const (30.005, 31),
        shifted(const (30.005, 31), 500, 0),
        shifted(const (30.007, 31), 500, 0),
        const (30.007, 31),
        const (30.012, 31),
      ]);
      final road = Follower(loop);
      for (var m = 0; m <= 550; m += 10) {
        road.follow(loop.spot(m.toDouble()));
      }
      // Straight on instead of round.
      expect(road.follow(const (30.0059, 31)).lost, isTrue);
      final met = road.follow(const (30.0075, 31));
      expect(met.lost, isFalse);
      expect(met.at, closeTo(loop.length - 500, 5));
    });
  });

  group('which way the rider goes', () {
    Course gone({required double speed}) {
      final c = Course();
      for (var i = 0; i < 4; i++) {
        c.read(shifted(const (30, 31), i * 9.0, 0), speed: speed);
      }
      return c;
    }

    test('is read off the last metres, also when the phone tells no speed', () {
      expect(gone(speed: 9).bearing, closeTo(90, .5));
      expect(gone(speed: 0).bearing, closeTo(90, .5));
      expect((Course()..read(const (30, 31), speed: 9)).bearing, isNull);
    });

    test('at a red light the readings wander and the arrow does not turn', () {
      final c = gone(speed: 9);
      for (var i = 0; i < 40; i++) {
        c.read(shifted(const (30, 31), i.isEven ? 20 : -20, i / 2), speed: .1);
      }
      expect(c.bearing, closeTo(90, .5));
    });
  });

  group('the arrow between two readings', () {
    final street = Line(const [(30, 31), (30.02, 31)]);
    double gone(Glide g, double seconds) =>
        metersBetween(const (30, 31), g.shown(seconds).spot);

    test('keeps going at the speed it was read at, with no jump', () {
      var glide = Glide(
        spot: street.spot(100),
        bearing: 0,
        speed: 10,
        line: street,
        at: 100,
      );
      var last = gone(glide, 0);
      // Readings a second apart, each a few metres off.
      for (final off in [4.0, -3.0, 5.0, 0.0]) {
        for (var t = .1; t < 1.01; t += .1) {
          final now = gone(glide, t);
          expect(now - last, inInclusiveRange(.1, 2), reason: 'steady');
          last = now;
        }
        final at = glide.along(1) + off;
        glide = Glide(
          spot: street.spot(at),
          bearing: 0,
          speed: 10,
          line: street,
          at: at,
          shown: glide.shown(1).spot,
        );
        expect(gone(glide, 0), closeTo(last, .1), reason: 'no jump');
      }
    });

    test('does not run away when the readings stop, nor past the end', () {
      final glide = Glide(
        spot: street.spot(100),
        bearing: 0,
        speed: 10,
        line: street,
        at: 100,
      );
      expect(gone(glide, 60), closeTo(120, .1));
      expect(glide.done(60), isTrue);
      final last = Glide(
        spot: street.spot(street.length - 5),
        bearing: 0,
        speed: 10,
        line: street,
        at: street.length - 5,
      );
      expect(gone(last, 2), closeTo(street.length, .1));
    });

    test('a place far from the last one is not glided to', () {
      final glide = Glide(
        spot: const (30.01, 31),
        bearing: 0,
        shown: const (30, 31),
      );
      expect(glide.shown(0).spot, const (30.01, 31));
    });
  });

  group('there', () {
    test('passing the door across the avenue is not being there', () {
      // The far end of a road that runs beside its own beginning.
      final road = roads['maadi-1']!.line;
      final (:passing, :door) = _acrossTheAvenue(road);
      final direct = metersBetween(road.spot(passing), road.spot(door));
      expect(direct, lessThan(40), reason: 'near enough to be fooled');
      expect(door - passing, greaterThan(1000));
      expect(isThere(direct: direct, left: door - passing), isFalse);
    });

    test('near, with only a last bit of road, is', () {
      expect(isThere(direct: 35, left: 60), isTrue);
      expect(isThere(direct: 60, left: 60), isFalse);
      // The road ends, and the door is not on a street.
      expect(isThere(direct: 65, left: 10), isTrue);
      // No road to go by: near is all there is.
      expect(isThere(direct: 35, left: null), isTrue);
    });

    test('a few steps around the door do not take it back', () {
      expect(isThere(direct: 70, left: 150, already: true), isTrue);
      expect(isThere(direct: 120, left: 300, already: true), isFalse);
    });
  });
}

/// Two places of [road] a street's width apart, and a kilometre by road.
({double passing, double door}) _acrossTheAvenue(Line road) {
  for (var a = 0.0; a < road.length - 1100; a += 20) {
    final other = road.fit(road.spot(a), from: a + 1050);
    if (other != null && other.off < 35) return (passing: a, door: other.at);
  }
  throw StateError('this road never comes back beside itself');
}
