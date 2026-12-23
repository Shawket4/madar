/// What every accounting page shares: the page frame that resolves the org
/// and its books (no org, loading, not set up yet, or the page's own view),
/// the "books posted through" line, and status pills.
library;

import 'package:dashboard_api/dashboard_api.dart' show AccountingSettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'accounting_data.dart';
import 'accounting_format.dart';

/// What a page puts in the frame once the books are set up.
class AccountingView {
  const AccountingView({
    required this.child,
    this.description,
    this.primary,
    this.exportButton,
    this.tabs,
    this.search,
    this.filters = const [],
    this.scoped = true,
  });

  final Widget child;
  final String? description;
  final Widget? primary;
  final Widget? exportButton;
  final DashTabs<String>? tabs;
  final DashSearch? search;
  final List<Widget> filters;

  /// Whether the page follows the top bar's branch and period.
  final bool scoped;
}

/// The frame of an accounting page: its title, then, by where the org
/// stands, the "pick an organization" page, a loading or failed read of the
/// settings, the "books not set up" state with a button to Settings, or the
/// page's own [view].
class AccountingPage extends ConsumerWidget {
  const AccountingPage({required this.title, required this.view, super.key});

  final String title;
  final AccountingView Function(
    BuildContext context,
    WidgetRef ref,
    String orgId,
    AccountingSettings settings,
  )
  view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = _view(context, ref);
    return DashPageScope(
      branch: v.scoped,
      dates: v.scoped,
      child: DashListPage(
        title: title,
        description: v.description,
        primary: v.primary,
        exportButton: v.exportButton,
        tabs: v.tabs,
        search: v.search,
        filters: v.filters,
        child: v.child,
      ),
    );
  }

  AccountingView _view(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(currentScopeProvider.select((s) => s.orgId));
    if (orgId == null) {
      return AccountingView(
        child: DashEmptyState(
          key: const ValueKey('accounting-no-org'),
          icon: 'landmark',
          title: t.a(
            'accounting.common.pickOrg',
            'Select an organization to see its books',
          ),
        ),
      );
    }
    final async = ref.watch(accountingSettingsProvider(orgId));
    final settings = async.value;
    if (settings == null) {
      return AccountingView(
        child: ReadOf<AccountingSettings>(
          read: async,
          retry: () => ref.invalidate(accountingSettingsProvider(orgId)),
          builder: (_) => const SizedBox.shrink(),
        ),
      );
    }
    if (!settings.setUp) return const AccountingView(child: NotSetUpState());
    return view(context, ref, orgId, settings);
  }
}

/// A read as a page shows it: a skeleton, the failure with Retry, or what
/// [builder] makes of it.
class ReadOf<T> extends ConsumerWidget {
  const ReadOf({
    required this.read,
    required this.retry,
    required this.builder,
    super.key,
  });

  final AsyncValue<T> read;
  final VoidCallback retry;
  final Widget Function(T value) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = read.value;
    if (v != null) return builder(v);
    if (read.hasError) {
      return DashErrorState(
        message: errorMessage(read.error, ref.watch(tProvider)),
        onRetry: retry,
        retrying: read.isLoading,
      );
    }
    return const DashSkeleton(height: Space.xxl * 6, radius: Radii.card);
  }
}

/// The books have no start date yet: say so and link to the settings page
/// (to someone who may set them up).
class NotSetUpState extends ConsumerWidget {
  const NotSetUpState({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final canSetUp = ref.watch(authzProvider).can(Cap.accountingSettingsEdit);
    return DashEmptyState(
      key: const ValueKey('accounting-not-set-up'),
      icon: 'landmark',
      title: t.a('accounting.common.notSetUp', 'The books are not set up yet.'),
      description: t.a(
        'accounting.common.notSetUpBody',
        'Choose the date the books start from in Settings › Accounting. Documents from that date on are posted automatically.',
      ),
      action: canSetUp
          ? DashButton(
              key: const ValueKey('accounting-go-settings'),
              label: t.a(
                'accounting.common.goToSettings',
                'Open accounting settings',
              ),
              to: '/settings/accounting',
              variant: DashButtonVariant.outline,
              onPressed: () => context.go('/settings/accounting'),
            )
          : null,
    );
  }
}

/// "Books posted through 7 Oct 2026", or null while nothing is posted.
String? postedThrough(Translator t, DashFormat f, String? date) => date == null
    ? null
    : t.a(
        'accounting.common.postedThrough',
        'Books posted through {{date}}',
        args: {'date': f.fmtDate(date)},
      );

/// The figures of a two-sided table: an empty side reads empty, not zero.
String side(DashFormat f, int amount) => amount == 0 ? '' : f.fmtMoney(amount);

/// A status as a pill.
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, this.tone, {super.key});

  final String label;
  final DashTone tone;

  @override
  Widget build(BuildContext context) =>
      DashStatusPill(label: label, tone: tone, small: true);
}
