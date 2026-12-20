import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:tayar/way.dart';

import 'support.dart';

/// North up one street, then west along another to the branch.
final _road = Road(const [
  LatLng(30.0561, 31.2205),
  LatLng(30.0626, 31.2205),
  LatLng(30.0626, 31.2197),
], const Duration(minutes: 4));

void main() {
  setUpAll(loadFonts);

  Future<Walk> toDirections(
    WidgetTester t,
    FakeRider rider, {
    String lang = 'en',
    Roads? roads,
  }) async {
    final a = Walk(t, lang: lang, map: true, rider: rider, roads: roads);
    await a.start();
    await a.goOnline();
    await a.tap('offer.accept');
    await a.openOrder('1042');
    await a.tapOn(a.say('order.directions').first);
    return a;
  }

  test('the packed line opens to its points', () {
    // The example in Google's own description of the format.
    final points = unpackLine(r'_p~iF~ps|U_ulLnnqC_mqNvxq`@');
    expect(points, const [
      LatLng(38.5, -120.2),
      LatLng(40.7, -120.95),
      LatLng(43.252, -126.453),
    ]);
  });

  test('a reply gives its road; an empty one gives none', () {
    final road = roadFrom(
      r'{"code":"Ok","routes":[{"geometry":"_p~iF~ps|U_ulLnnqC","duration":421.4,"distance":9.5}]}',
    )!;
    expect(road.time, const Duration(seconds: 421));
    expect(road.points, hasLength(2));
    expect(roadFrom('{"code":"NoRoute","routes":[]}'), isNull);
    expect(roadFrom('{}'), isNull);
  });

  for (final lang in ['en', 'ar']) {
    testWidgets('$lang: the rider moves along the road and arrives', (t) async {
      final rider = FakeRider();
      var asked = 0;
      final a = await toDirections(
        t,
        rider,
        lang: lang,
        roads: (_, _, _) async {
          asked++;
          return _road;
        },
      );
      expect(a.links, isEmpty);
      expect(a.say('nav.starting'), findsOneWidget);

      rider.at(30.0561, 31.2205);
      await a.frames();
      expect(a.way!.line, _road.points);
      expect(find.textContaining('4'), findsWidgets);
      expect(find.text(roadCredit), findsOneWidget);
      await a.shot('way-1-$lang-start');

      // Ten metres off the middle of the street is still on it.
      rider.at(30.0594, 31.2206);
      await a.frames();
      expect(a.way!.rider!.at.longitude, closeTo(31.2205, 1e-6));
      expect(a.way!.rider!.bearing, closeTo(0, 1));
      expect(a.way!.line, hasLength(3));
      expect(a.way!.left!.meters, lessThan(_road.meters * 0.6));

      rider.at(30.0626, 31.2199);
      await a.frames();
      expect(a.say('nav.arrived'), findsOneWidget);
      await a.shot('way-2-$lang-arrived');
      expect(asked, 1);
      await a.tap('nav.back_to_order');
      expect(a.say('order.directions'), findsWidgets);
      expect(rider.watched, isFalse);
      await a.finish();
    });
  }

  testWidgets('another way is asked for once, not at every fix', (t) async {
    final rider = FakeRider();
    final asked = <LatLng>[];
    final a = await toDirections(
      t,
      rider,
      roads: (_, from, _) async {
        asked.add(from);
        return asked.length == 1
            ? _road
            : Road([from, const LatLng(30.0626, 31.2197)], Duration.zero);
      },
    );
    rider.at(30.0561, 31.2205);
    await a.frames();
    await t.pump(WayNotifier.askAgain);
    for (var i = 0; i < 4; i++) {
      rider.at(30.0580, 31.2230 + i / 10000);
      await a.frames(2);
    }
    expect(asked, hasLength(2));
    expect(a.way!.line, hasLength(2));
    expect(a.way!.left, isNotNull);
    await a.finish();
  });

  testWidgets('the old road stays until the new one comes', (t) async {
    final rider = FakeRider();
    final next = Completer<Road?>();
    var asked = 0;
    final a = await toDirections(
      t,
      rider,
      roads: (_, _, _) async => ++asked == 1 ? _road : next.future,
    );
    rider.at(30.0561, 31.2205);
    await a.frames();
    final old = a.way!;
    await t.pump(WayNotifier.askAgain);
    rider.at(30.0580, 31.2230);
    await a.frames();
    expect(asked, 2);
    expect(a.way!.rider!.at, const LatLng(30.0580, 31.2230));
    expect(a.way!.line, old.line);
    expect(a.way!.left, old.left);

    // None came: still the old road, but its minutes no longer hold.
    next.complete(null);
    await a.frames();
    expect(a.way!.line, old.line);
    expect(a.say('nav.finding'), findsOneWidget);
    await a.finish();
  });

  testWidgets('without a road there is no line, and it says so', (t) async {
    final rider = FakeRider();
    final a = await toDirections(t, rider, lang: 'ar');
    rider.at(30.0561, 31.2205);
    await a.frames();
    expect(a.way!.line, isEmpty);
    expect(a.say('nav.finding'), findsOneWidget);
    expect(find.text(roadCredit), findsNothing);
    await a.shot('way-3-no-road');
    await a.finish();
  });

  testWidgets('a finger lets go of the rider; one tap follows again', (
    t,
  ) async {
    final rider = FakeRider();
    final a = await toDirections(t, rider);
    rider.at(30.0561, 31.2205);
    await a.frames();
    expect(a.say('nav.recentre'), findsNothing);
    await t.tapAt(t.getCenter(find.byKey(Walk.mapKey).last));
    await a.frames();
    await a.shot('way-4-let-go');
    await a.tap('nav.recentre');
    expect(a.say('nav.recentre'), findsNothing);
    await a.finish();
  });

  testWidgets('a phone that never finds itself says so', (t) async {
    final a = await toDirections(t, FakeRider());
    await t.pump(WayNotifier.firstFix);
    await a.frames();
    expect(a.say('nav.noFix'), findsOneWidget);
    await a.finish();
  });

  for (final problem in [
    WayProblem.locationOff,
    WayProblem.locationDenied,
    WayProblem.locationBlocked,
  ]) {
    testWidgets('${problem.name}: says why, and Google Maps still works', (
      t,
    ) async {
      final rider = FakeRider(problem);
      final a = await toDirections(t, rider, lang: 'ar');
      expect(a.say('nav.${problem.name}'), findsOneWidget);
      await a.shot('way-5-${problem.name}');
      await a.tap('nav.google_maps');
      expect(a.links.single.host, 'www.google.com');
      if (problem != WayProblem.locationBlocked) {
        rider.problem = null;
        await a.tap('nav.retry');
        expect(rider.watched, isTrue);
      }
      await a.finish();
    });
  }
}
