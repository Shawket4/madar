/// The plan gate (FREEMIUM_SPEC_2026-10-11.md §6): which pages the
/// organisation's plan has at all. Which feature a page belongs to is the web's
/// (`feature` in `config/nav.ts` and `settings-nav.ts`, generated into the
/// nav); the plan's answer is the core's (`entitlements()`, madar-shared's
/// `madar-plan`).
///
/// Unknown means allowed: until the plan is known, and for a feature key this
/// build does not list, nothing is hidden, so a paying shop never loses a page.
/// The server refuses a Free request regardless (`plan_feature`, 403).
library;

import 'package:dashboard_core/src/routes/nav.dart' show featureOfPath;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The features the plan has, or null while unknown (everything shown). Keys
/// are `madar_plan::Feature` words (`inventory`, `loyalty`, `online`,
/// `bookings`, `floor`, `kitchen`, `dawam`, `branding`, `basira`).
class PlanFeaturesNotifier extends Notifier<Set<String>?> {
  @override
  Set<String>? build() => null;

  // A notifier's verb, like every other notifier's `set`; not a setter.
  // ignore: use_setters_to_change_properties
  void set(Set<String>? features) => state = features;
}

final planFeaturesProvider =
    NotifierProvider<PlanFeaturesNotifier, Set<String>?>(
      PlanFeaturesNotifier.new,
    );

/// The plan's name (`free` or `paid`), or null while unknown, which reads as
/// Paid. Only for what a Free shop alone is offered (Settings > Plan): what a
/// plan has is [planFeaturesProvider].
class PlanNameNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  // As above.
  // ignore: use_setters_to_change_properties
  void set(String? plan) => state = plan;
}

final planNameProvider = NotifierProvider<PlanNameNotifier, String?>(
  PlanNameNotifier.new,
);

/// Does the plan have the page at [path]? [features] null = unknown = yes.
bool planHasPath(Set<String>? features, String path) {
  if (features == null) return true;
  final needs = featureOfPath(path);
  return needs == null || features.contains(needs);
}
