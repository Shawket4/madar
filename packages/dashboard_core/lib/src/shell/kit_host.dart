/// The kit's [DashKitHost], filled by the shell: its links go through the
/// router, and its branch pickers offer what the top bar's own offers.
library;

import 'package:dashboard_core/src/authz/authz_providers.dart';
import 'package:dashboard_core/src/authz/gates.dart' show errorMessage;
import 'package:dashboard_core/src/i18n/i18n_providers.dart';
import 'package:dashboard_core/src/scope/scope.dart';
import 'package:dashboard_core/src/session/session.dart';
import 'package:dashboard_core/src/shell/leave_guard.dart';
import 'package:dashboard_core/src/shell/router.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The branches the top bar offers on this page (`usePickableBranches`).
final branchChoicesProvider = Provider<DashBranchChoices>((ref) {
  if (ref.watch(currentSessionProvider) == null) {
    return const DashBranchChoices(loading: true);
  }
  final ready = ref.watch(authzProvider.select((a) => a.ready));
  final q = ref.watch(branchesProvider);
  final open = ref.watch(activeBranchesProvider);
  final failed = q.hasError && open == null;
  return DashBranchChoices(
    branches: [
      for (final b in open ?? const []) DashBranch(id: b.id, name: b.name),
    ],
    // Before the person's rights are known nothing can be said: that is
    // waiting, not "no branches".
    loading: !failed && (!ready || (q.isLoading && open == null)),
    errorMessage: failed ? errorMessage(q.error!, ref.watch(tProvider)) : null,
    onRetry: () => ref.invalidate(branchesProvider),
    retrying: failed && q.isLoading,
    single: ref.watch(onlyBranchProvider) != null,
  );
});

/// Mounted once, above every page and dialog ([DashApp]).
class DashShellKitHost extends ConsumerWidget {
  const DashShellKitHost({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(branchChoicesProvider);
    return DashKitHost(
      onOpen: (_, location) => ref.read(dashRouterProvider).go(location),
      branches: DashBranchChoices(
        branches: c.branches,
        loading: c.loading,
        errorMessage: c.errorMessage,
        onRetry: c.onRetry,
        retrying: c.retrying,
        single: c.single,
        onPick: ref.pickBranch,
      ),
      child: child,
    );
  }
}
