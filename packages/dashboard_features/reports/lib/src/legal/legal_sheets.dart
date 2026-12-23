/// The audits' files, a column list each.
library;

import 'package:dashboard_api/dashboard_api.dart' show DeductionOverrideEvent;
import 'package:dashboard_core/dashboard_core.dart';

import '../frame/frame.dart';
import 'legal_words.dart';

/// A breakdown's line.
typedef AuditLine = ({String label, int count, int amount});

/// [first] heads the names: "By reason", "By staff member".
List<ReportColumn<AuditLine>> auditColumns(
  Translator t,
  String first,
  AuditAmount amount,
) => [
  ReportColumn('label', first, (r) => r.label, width: 28),
  ReportColumn(
    'count',
    t('reports.legal.eventCount'),
    (r) => r.count,
    type: ExcelColumnType.integer,
    total: true,
  ),
  if (amount != AuditAmount.none)
    ReportColumn(
      'amount',
      amount == AuditAmount.points ? t('reports.legal.eventPoints') : t.nAmount,
      (r) => r.amount,
      type: amount == AuditAmount.points
          ? ExcelColumnType.integer
          : ExcelColumnType.money,
      total: true,
    ),
];

/// The history's file: who, what, when, why and the amounts.
List<ReportColumn<DeductionOverrideEvent>> historyColumns(Translator t) => [
  ReportColumn(
    'at',
    t('reports.legal.historyWhen'),
    (e) => e.at,
    type: ExcelColumnType.dateTime,
  ),
  ReportColumn('employee', t('staff.employee'), (e) => e.employeeName),
  ReportColumn(
    'action',
    t('reports.legal.historyAction'),
    (e) => historyActionText(t, e.action),
    width: 16,
  ),
  ReportColumn('by', t('reports.legal.historyBy'), (e) => e.actorName),
  ReportColumn('reason', t('staff.reason'), (e) => e.reason, width: 30),
  ReportColumn(
    'before',
    t('reports.legal.historyBefore'),
    (e) => e.amountBeforePiastres,
    type: ExcelColumnType.money,
  ),
  ReportColumn(
    'after',
    t('reports.legal.historyAfter'),
    (e) => e.amountAfterPiastres,
    type: ExcelColumnType.money,
  ),
];
