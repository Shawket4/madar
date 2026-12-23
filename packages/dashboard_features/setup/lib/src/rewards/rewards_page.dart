/// What every Rewards page stands on: its title (the sidebar's own word), who
/// may open it, and the way to Rewards by Madar, the loyalty programme's own
/// web app, where the card, the stamp tracks and the messages are made.
library;

import 'dart:async';

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart'
    show firstPartyLinkProvider, linkOpenerProvider, rewardsOrigin;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Rights still loading, not held, or could not be read; null = go on.
Widget? rewardsGate(
  WidgetRef ref, {
  required String title,
  required bool canSee,
  String refusal = 'rewards.common.noAccess',
}) {
  final (:ready, :error) = ref.watch(
    authzProvider.select((a) => (ready: a.ready, error: a.error)),
  );
  if (!ready) {
    return error == null ? const SizedBox.shrink() : const AuthzLoadError();
  }
  return canSee
      ? null
      : Restricted(title: title, who: ref.watch(tProvider)(refusal));
}

/// Opens [path] of Rewards by Madar.
void openRewardsApp(WidgetRef ref, [String path = '/']) => unawaited(
  ref.read(linkOpenerProvider)(
    ref.read(firstPartyLinkProvider)(rewardsOrigin, path: path),
  ),
);

/// The ⋮ menu of a Rewards page.
List<DashAct> rewardsActs(WidgetRef ref) => [
  DashAct(
    label: ref.watch(tProvider)('loyalty.openRewards'),
    icon: 'external-link',
    run: () => openRewardsApp(ref),
  ),
];
