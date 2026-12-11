// Every refusal code the server can send has words in both languages
// (sweep SEC-F9). The codes and the reasons some are not worded are the web
// dashboard's lists (MadarDashboard src/data/api/server-error-codes.json,
// error-codes-not-worded.json), copied into test/fixtures/ with the strings
// by tool/sync_dashboard_i18n.py. A code with no `errors.codes.<CODE>` in the
// synced tables reads as the server's English on an Arabic screen.
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_api/dashboard_api.dart' show ApiException;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/rig.dart';

Map<String, Object?> _fixture(String name) =>
    json.decode(File('test/fixtures/$name').readAsStringSync())
        as Map<String, Object?>;

void main() {
  final codes = (_fixture('server_error_codes.json')['codes']! as List)
      .cast<String>();
  final notWorded = (_fixture('error_codes_not_worded.json')['codes']! as Map)
      .cast<String, String>();
  final en = Translator(syncedStrings(), 'en');
  final ar = Translator(syncedStrings(), 'ar');
  bool worded(Translator t, String code) =>
      t.exists('errors.codes.$code') &&
      t('errors.codes.$code').trim().isNotEmpty;

  test('the list was read from a server checkout', () {
    expect(codes.length, greaterThan(200));
    expect(codes, contains('ORG_SUSPENDED'));
    expect([...codes]..sort(), codes);
  });

  test('every code the server can send is worded in English and Arabic, '
      'or says why not', () {
    final missing = [
      for (final c in codes)
        if (!notWorded.containsKey(c) && !(worded(en, c) && worded(ar, c))) c,
    ];
    expect(missing, isEmpty);
  });

  test('an exclusion names a code the server still sends', () {
    expect([
      for (final c in notWorded.keys)
        if (!codes.contains(c)) c,
    ], isEmpty);
  });

  test('the nine codes from the security fixes reach a person in their '
      'language', () {
    const nine = [
      'LAST_BRANCH',
      'BRANCHES_REQUIRED',
      'OUTSIDE_YOUR_BRANCHES',
      'OTP_LIMIT',
      'OTP_LOCKED',
      'BOOKING_OVERLAP',
      'BOOKING_LIMIT',
      'DEVICE_OTHER_BRANCH',
      'LOYALTY_SALE_REFUNDED',
    ];
    for (final code in nine) {
      const english = "Conflict: The server's English sentence";
      String said(Translator t) => wordRefusal(
        ApiException(
          status: 409,
          code: code,
          message: english,
          details: {'error': english, 'code': code},
        ),
        t,
      ).message;
      expect(said(en), en('errors.codes.$code'), reason: code);
      expect(said(ar), ar('errors.codes.$code'), reason: code);
      expect(said(ar), isNot(matches(RegExp('[A-Za-z]{3,}'))), reason: code);
    }
  });
}
