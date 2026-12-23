// Shared set-up for the Bookings settings tests: the real app shell on the
// seeded mock server at `/settings/bookings`.
import 'dart:convert';

import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

export 'package:dashboard_setup/src/booking_settings/booking_settings_data.dart';
export 'package:dashboard_setup/src/mock/booking_settings_mock.dart';

export '../support.dart' show pumpSetup;

const String bkgPath = '/settings/bookings';
const String bkgSettings = '/bookings/settings';

/// A fresh seeded backend (core + this area) to edit before pumping.
({MockServer server, MockDb db}) bkgServer({Persona persona = Persona.owner}) =>
    setupMockServer(persona: persona);

/// The pane as [persona]. A platform admin works inside Sabah Coffee
/// unless [pickOrg] is false.
Future<DashHarness> pumpBookingRules(
  WidgetTester tester, {
  String query = '',
  Persona? persona = Persona.owner,
  DashSize size = DashSize.desktop,
  String locale = 'en',
  bool dark = false,
  ({MockServer server, MockDb db})? backend,
  bool pickOrg = true,
}) {
  final b = backend ?? bkgServer(persona: persona ?? Persona.owner);
  return pumpSetup(
    tester,
    path: '$bkgPath$query',
    persona: persona,
    size: size,
    locale: locale,
    dark: dark,
    server: b.server,
    db: b.db,
    prefs: persona == Persona.platform && pickOrg
        ? {
            ScopePrefKeys.org: jsonEncode({'id': SeedIds.sabahOrg}),
          }
        : null,
  );
}

Finder byKey(String k) => find.byKey(ValueKey(k));
