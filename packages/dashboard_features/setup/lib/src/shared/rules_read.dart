/// A form over one read, and its one Save, as the settings pages with a form
/// per tab share them.
library;

import 'package:dashboard_api/dashboard_api.dart' show DashboardApi;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

/// The skeleton (the web's `h-72`).
const double _skeleton = Space.xxl * 9;

/// [builder] once the read has answered; the skeleton until then, and its
/// error with Retry when it never did.
class RulesRead<T> extends ConsumerWidget {
  const RulesRead({
    required this.provider,
    required this.builder,
    this.title,
    super.key,
  });

  /// What couldn't be loaded, when it isn't "this setting".
  final String? title;

  final FutureProvider<T> provider;
  final Widget Function(BuildContext context, T data) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final q = ref.watch(provider);
    if (q.failedFirst) {
      return DashErrorState(
        key: const ValueKey('rules-failed'),
        title: title ?? t('servePick.loadError'),
        message: errorMessage(q.error, t),
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(provider),
      );
    }
    return q.hasValue
        ? builder(context, q.requireValue)
        : Semantics(
            label: t('common.loading'),
            child: const DashSkeleton(height: _skeleton, radius: Radii.card),
          );
  }
}

/// Sends a form's one Save: what it changed ([paths]) is read again, [read]
/// comes back before [saved] lets the draft go, and a refusal is said in the
/// server's words with the draft kept.
Future<void> saveRules(
  WidgetRef ref, {
  required ValueChanged<bool> busy,
  required Future<Object?> Function(DashboardApi api) send,
  required List<String> paths,
  required ProviderListenable<Future<Object?>> read,
  required VoidCallback saved,
}) async {
  final context = ref.context;
  final t = ref.read(tProvider);
  final api = ref.read(apiProvider);
  // Read before the await: the page may close mid-save, and the reads still
  // refetch.
  final bus = ref.read(realtimeBusProvider);
  final container = ProviderScope.containerOf(context, listen: false);
  busy(true);
  try {
    await send(api);
  } on Object catch (e) {
    if (!context.mounted) return;
    busy(false);
    DashToast.error(context, errorMessage(e, t));
    return;
  }
  bus.invalidate(paths);
  await container.read(read).then((_) {}, onError: (_) {});
  if (!context.mounted) return;
  busy(false);
  saved();
  DashToast.success(context, t('common.saved'));
}
