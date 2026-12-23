/// The dashboard's team area: its pages ([teamRoutes]), its mock backend
/// ([registerTeamMocks]) and its i18n supplement, as [teamArea].
library;

import 'package:dashboard_core/dashboard_core.dart';

import 'src/mock/register.dart';
import 'src/routes.dart';

export 'src/employees/add_employee_dialog.dart' show addEmployeeOpener;
export 'src/mock/register.dart' show registerTeamMocks;
export 'src/prefetch.dart' show prefetchRules;
export 'src/routes.dart' show teamRoutes;
export 'src/rules/rules_pane.dart' show StaffRulesPane;

/// The team area as the shell mounts it. Each unit keeps its own supplement
/// tables (`assets/i18n/<unit>.<lang>.json`) so builders never share a file.
const DashArea teamArea = DashArea(
  key: 'team',
  routes: teamRoutes,
  registerMocks: registerTeamMocks,
  i18nSupplements: [
    'packages/dashboard_team/assets/i18n/employees.en.json',
    'packages/dashboard_team/assets/i18n/employees.ar.json',
  ],
);
