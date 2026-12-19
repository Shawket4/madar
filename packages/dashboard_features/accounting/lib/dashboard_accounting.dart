/// The dashboard's accounting area: its pages ([accountingRoutes]), its mock
/// backend ([registerAccountingMocks]) and its i18n supplements, as
/// [accountingArea]. The journal, the general ledger and the statements are
/// here; the chart of accounts page and the manual entry dialog sit beside
/// them (`accounts/`, `entry/`).
library;

import 'package:dashboard_core/dashboard_core.dart';

import 'src/mock/register.dart';
import 'src/routes.dart';

export 'src/mock/register.dart' show registerAccountingMocks;
export 'src/routes.dart' show accountingRoutes;
export 'src/shared/account_picker.dart' show AccountPicker;

/// The accounting area as the shell mounts it.
const DashArea accountingArea = DashArea(
  key: 'accounting',
  routes: accountingRoutes,
  registerMocks: registerAccountingMocks,
  i18nSupplements: [
    'packages/dashboard_accounting/assets/i18n/en.json',
    'packages/dashboard_accounting/assets/i18n/ar.json',
    'packages/dashboard_accounting/assets/i18n/settings.en.json',
    'packages/dashboard_accounting/assets/i18n/settings.ar.json',
  ],
);
