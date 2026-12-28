// Legal's pure rules over the real word tables: reason wording
// (REP-LEG-022, the web's `audit-tab.test.ts`), discount kinds and percents
// (REP-LEG-023/024), history acts (REP-LEG-025), event counts (REP-LEG-021),
// export columns (REP-LEG-026), and which tabs show (REP-LEG-002…004).
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_api/dashboard_api.dart' show AuditBreakdownEntry;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_reports/src/tabs.dart';
import 'package:dashboard_reports/src/legal/legal_sheets.dart';
import 'package:dashboard_reports/src/legal/legal_words.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, String> _table(String path) =>
    (json.decode(File(path).readAsStringSync()) as Map<String, dynamic>).map(
      (k, v) => MapEntry(k, '$v'),
    );

final Strings _strings = Strings({
  'en': _table('../../dashboard_core/assets/i18n/en.json'),
  'ar': _table('../../dashboard_core/assets/i18n/ar.json'),
});

final Translator en = Translator(_strings, 'en');
final Translator ar = Translator(_strings, 'ar');

AuditBreakdownEntry _r(String label, [String? code]) =>
    AuditBreakdownEntry(label: label, code: code, count: 1, amountMinor: 0);

final RegExp _latin = RegExp('[A-Za-z]');

void main() {
  group('REP-LEG-022 auditReasonText', () {
    test('words server codes and keeps people\'s own words', () {
      expect(
        auditReasonText(
          ar,
          _r('Approved punch correction request', 'correction_request'),
        ),
        isNot(matches(_latin)),
      );
      expect(
        auditReasonText(ar, _r('unspecified', 'unspecified')),
        isNot(contains('unspecified')),
      );
      expect(
        auditReasonText(ar, _r('wrong_order', 'wrong_order')),
        ar('orders.voidReasons.wrong_order'),
      );
      expect(auditReasonText(ar, _r('Broken glassware')), 'Broken glassware');
      expect(
        auditReasonText(ar, _r('some_new_code', 'some_new_code')),
        'some_new_code',
      );
    });

    test('every server code in English', () {
      expect(auditReasonText(en, _r('x', 'unspecified')), 'Not given');
      expect(
        auditReasonText(en, _r('x', 'correction_request')),
        'Approved correction request',
      );
      expect(
        auditReasonText(en, _r('x', 'auto_closed')),
        'Closed automatically: no check-out',
      );
      expect(
        auditReasonText(en, _r('x', 'marked_absent')),
        'Marked absent automatically: no check-in',
      );
      expect(auditReasonText(en, _r('x', 'waived')), 'Waived');
      expect(auditReasonText(en, _r('x', 'overridden')), 'Overridden');
      expect(
        auditReasonText(en, _r('x', 'customer_request')),
        'Customer request',
      );
      expect(auditReasonText(en, _r('x', 'other')), 'Other');
      expect(auditReasonText(en, _r('x', 'quality_issue')), 'Quality issue');
      expect(auditReasonText(en, _r('x', 'wrong_order')), 'Wrong order');
      expect(auditReasonText(en, _r('x', 'preset')), 'Preset');
      expect(auditReasonText(en, _r('x', 'manual_amount')), 'Amount by hand');
      expect(auditReasonText(en, _r('x', 'manual_percent')), 'Percent by hand');
    });

    test('the refund reasons the server sends without a code', () {
      expect(auditReasonText(en, _r('customer_request')), 'Customer request');
      expect(auditReasonText(en, _r('overcharged')), 'Overcharged');
      expect(auditReasonText(ar, _r('goodwill')), isNot(contains('goodwill')));
    });

    test('the deduction-override types the server sends without a code', () {
      expect(auditReasonText(ar, _r('waived')), isNot(contains('waived')));
      expect(
        auditReasonText(ar, _r('overridden')),
        isNot(contains('overridden')),
      );
      expect(auditReasonText(en, _r('waived')), 'Waived');
      expect(auditReasonText(en, _r('overridden', 'overridden')), 'Overridden');
    });

    test('(divergence) a bare discount type and an uncoded "unspecified" '
        'are worded, not shown raw', () {
      expect(auditReasonText(en, _r('percentage', 'percentage')), 'Percentage');
      expect(auditReasonText(en, _r('fixed', 'fixed')), 'Fixed amount');
      expect(auditReasonText(en, _r('unspecified')), 'Not given');
      expect(
        auditReasonText(ar, _r('percentage', 'percentage')),
        isNot(matches(_latin)),
      );
    });
  });

  test('REP-LEG-023 discountKindLabel', () {
    expect(discountKindLabel(en, 'preset'), 'Preset');
    expect(discountKindLabel(en, 'manual_amount'), 'Amount by hand');
    expect(discountKindLabel(en, 'manual_percent'), 'Percent by hand');
    expect(discountKindLabel(en, null), 'Not recorded');
    expect(discountKindLabel(en, 'unattributed'), 'Not recorded');
    expect(discountKindLabel(ar, 'preset'), isNot(matches(_latin)));
  });

  test('REP-LEG-024 bpsLabel', () {
    expect(bpsLabel(null), isNull);
    expect(bpsLabel(1000), '10%');
    expect(bpsLabel(1250), '12.5%');
    expect(bpsLabel(1234), '12.34%');
    expect(bpsLabel(5), '0.05%');
    expect(bpsLabel(0), '0%');
  });

  test('REP-LEG-025 historyActionText', () {
    expect(historyActionText(en, 'waive'), 'Waived');
    expect(historyActionText(en, 'unwaive'), 'Waiver undone');
    expect(historyActionText(en, 'override'), 'Overridden');
    expect(historyActionText(en, 'rename'), 'rename');
    expect(historyActionText(ar, 'unwaive'), isNot(matches(_latin)));
  });

  test('REP-LEG-021 event counts, with the plural forms', () {
    final fEn = const DashFormat();
    final fAr = const DashFormat(lang: 'ar');
    expect(eventsCountText(en, fEn, 1), '1 event');
    expect(eventsCountText(en, fEn, 4), '4 events');
    expect(eventsCountText(en, fEn, 1234), '1,234 events');
    expect(
      ar('reports.legal.eventsCount', count: 3, args: {'n': '3'}),
      '3 أحداث',
    );
    expect(
      ar('reports.legal.eventsCount', count: 1, args: {'n': '1'}),
      'حدث واحد',
    );
    expect(eventsCountText(ar, fAr, 11), isNot(matches(_latin)));
  });

  test('REP-LEG-026 the export columns in the reader\'s language', () {
    final headers = [
      for (final c in auditColumns(
        ar,
        ar('reports.legal.byReason'),
        AuditAmount.money,
      ))
        c.header,
    ];
    expect(headers.join(' '), isNot(matches(RegExp('Label|Events|Amount'))));
    expect(
      [
        for (final c in auditColumns(
          en,
          en('reports.legal.byReason'),
          AuditAmount.money,
        ))
          c.header,
      ],
      ['By reason', 'Events', 'Amount'],
    );
    expect(
      [
        for (final c in auditColumns(
          en,
          en('reports.legal.byReason'),
          AuditAmount.points,
        ))
          c.header,
      ],
      ['By reason', 'Events', 'Points moved'],
    );
    expect(
      [
        for (final c in auditColumns(
          en,
          en('reports.legal.byReason'),
          AuditAmount.none,
        ))
          c.header,
      ],
      ['By reason', 'Events'],
    );
    expect(
      [for (final c in historyColumns(en)) c.header],
      ['When', 'Employee', 'What', 'By', 'Reason', 'Before', 'After'],
    );
  });

  test('an audit for every tab of the report, and Tax', () {
    expect(
      [for (final t in LegalTab.values) t.id],
      [for (final t in Report.legal.tabs) t.id],
    );
  });
}
