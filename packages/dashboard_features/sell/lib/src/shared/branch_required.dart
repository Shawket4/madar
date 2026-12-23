/// What a one-branch page (Floor, Bookings, Orders › In progress) shows while
/// the top bar says "All branches": which branch? The page makes no read in
/// that state.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The selected branch, or null while All branches is selected.
final sellBranchIdProvider = Provider<String?>(
  (ref) => ref.watch(currentScopeProvider.select((s) => s.branchId)),
);

/// The kit's pick-a-branch over the selling branches the top bar offers.
class SellPickBranch extends ConsumerWidget {
  const SellPickBranch({required this.titleKey, super.key});

  /// What picking one shows, as a question (`floor.pickBranch`).
  final String titleKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final q = ref.watch(branchesProvider);
    return DashPickBranch(
      title: t(titleKey),
      choices: DashBranchChoices(
        branches: [
          for (final b in ref.watch(activeBranchesProvider) ?? const [])
            if (isSelling(b)) DashBranch(id: b.id, name: b.name),
        ],
        loading: q.awaitingFirst,
        errorMessage: q.failedFirst ? errorMessage(q.error, t) : null,
        onRetry: () => ref.invalidate(branchesProvider),
        retrying: q.isLoading,
        single: !ref.watch(canPickBranchProvider),
        onPick: ref.pickBranch,
      ),
    );
  }
}
