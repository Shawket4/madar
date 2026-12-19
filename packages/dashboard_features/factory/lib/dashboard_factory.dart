/// The dashboard's factory area: its pages ([factoryRoutes]), its mock backend
/// ([registerFactoryMocks]) and its i18n supplement, as [factoryArea].
library;

import 'package:dashboard_core/dashboard_core.dart';

import 'src/mock/register.dart';
import 'src/routes.dart';

export 'src/mock/register.dart' show registerFactoryMocks;
export 'src/routes.dart' show factoryRoutes;

/// The factory area as the shell mounts it.
const DashArea factoryArea = DashArea(
  key: 'factory',
  routes: factoryRoutes,
  registerMocks: registerFactoryMocks,
  i18nSupplements: [
    'packages/dashboard_factory/assets/i18n/en.json',
    'packages/dashboard_factory/assets/i18n/ar.json',
  ],
);
