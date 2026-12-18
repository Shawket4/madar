/// `/settings/who-serving` Who's serving (web
/// `features/serve-pick/who-serving-pane.tsx`, owner 2026-12-09): the
/// organisation's rule for when a till asks "Who's serving?" — Off, At
/// Charge or At handover. Every branch follows it unless it keeps its own
/// rule, which is set on the branch (Branches) and listed here so the owner
/// sees where this one does not apply.
///
/// Rendered inside the settings shell (`routes.dart`). It refuses in place
/// without `org.settings.read` and asks nothing; without `org.settings.edit`
/// it says so, the choices are disabled and there is no Save. Saving is
/// `PATCH /orgs/{id}` with `serve_pick` alone, then the org and the branches
/// are read again (every branch that follows the business now resolves to
/// the new rule).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Branch, ServePick, UpdateOrgRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/scope.dart';
import '../shared/setup_note.dart';
import 'channel_prices_card.dart';

/// The web's `prefetchRoute('/settings/who-serving')`: the org and its
/// branches, for whoever may read the org's settings.
void prefetchWhoServing(DashPrefetcher warm, Scope s) {
  if (s.orgId == null) return;
  final authz = warm.read(authzProvider);
  if (!authz.ready || !authz.can(Cap.orgSettingsRead)) return;
  warm(currentOrgProvider);
  warm(branchesProvider);
}

/// A rule's name: Off, At Charge, At handover.
String servePickLabel(Translator t, ServePick v) => switch (v) {
  ServePick.off => t('servePick.off'),
  ServePick.atCharge => t('servePick.atCharge'),
  ServePick.atHandover => t('servePick.atHandover'),
  _ => v.value,
};

/// What a rule does, in one line.
String servePickHintText(Translator t, ServePick v) => switch (v) {
  ServePick.off => t('servePick.offHint'),
  ServePick.atCharge => t('servePick.atChargeHint'),
  ServePick.atHandover => t('servePick.atHandoverHint'),
  _ => '',
};

class WhoServingPage extends ConsumerWidget {
  const WhoServingPage({super.key});

  static const String path = '/settings/who-serving';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final title = t('settings.whoServing');
    if (authz.ready && !authz.can(Cap.orgSettingsRead)) {
      return SetupRefusalPane(
        key: const ValueKey('wsv-restricted'),
        title: title,
        stateTitle: t('common.restrictedTitle'),
        message: t('servePick.noAccess'),
      );
    }
    if (!authz.ready && authz.error != null) return const AuthzLoadError();
    return DashPageScaffold(
      title: title,
      subtitle: t('servePick.paneDesc'),
      width: DashPageWidth.reading,
      body: const WhoServingForm(),
    );
  }
}

/// The skeleton's heights (the web's `h-10` and `h-56`).
const double _skeletonTop = Space.xxl * 1.25;
const double _skeletonBottom = Space.xxl * 7;

class WhoServingForm extends ConsumerStatefulWidget {
  const WhoServingForm({super.key});

  @override
  ConsumerState<WhoServingForm> createState() => _WhoServingFormState();
}

class _WhoServingFormState extends ConsumerState<WhoServingForm> {
  /// The org's rule as last read; [_choice] is what is on screen. Until the
  /// person changes it, a refreshed answer refills both.
  ServePick? _saved;
  ServePick? _choice;
  bool _saving = false;

  bool get _dirty => _choice != _saved;

  void _follow(ServePick saved) {
    if (saved == _saved) return;
    final wasDirty = _choice != null && _dirty;
    _saved = saved;
    if (!wasDirty) _choice = saved;
  }

  Future<void> _save(String orgId) async {
    final choice = _choice;
    if (choice == null) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).orgs;
    // Read before the await: the pane may close mid-save, and the re-reads
    // still run (the web sets the org's cache and invalidates `/branches`).
    final container = ProviderScope.containerOf(context, listen: false);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _saving = true);
    try {
      await api.updateOrg(
        id: orgId,
        body: UpdateOrgRequest(servePick: choice),
      );
    } on Object catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        DashToast.error(context, errorMessage(e, t));
      }
      return;
    }
    container.invalidate(currentOrgProvider);
    bus.invalidate(const ['/branches']);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = choice;
    });
    DashToast.success(context, t('servePick.saved'));
  }

  Widget _skeleton(Translator t) => Semantics(
    key: const ValueKey('wsv-loading'),
    label: t('common.loading'),
    child: const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSkeleton(height: _skeletonTop, radius: Radii.control),
        DashSkeleton(height: _skeletonBottom, radius: Radii.card),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final orgId = ref.watch(orgIdProvider);
    if (!authz.ready) return _skeleton(t);
    final q = ref.watch(currentOrgProvider);
    if (q.awaitingFirst) return _skeleton(t);
    final org = q.value;
    if (q.failedFirst || org == null) {
      return DashErrorState(
        key: const ValueKey('wsv-failed'),
        title: t('servePick.loadError'),
        message: q.hasError ? errorMessage(q.error, t) : null,
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(currentOrgProvider),
      );
    }
    // An org read from an older server carries no rule: nobody is asked.
    _follow(org.servePick ?? ServePick.off);
    final choice = _choice!;
    final canEdit = authz.can(Cap.orgSettingsEdit);
    // Branches with a rule of their own, in the list's order; warehouses
    // never sell.
    final overrides = [
      for (final b in ref.watch(branchesProvider).value ?? const <Branch>[])
        if (isSelling(b) && b.servePick != null) b,
    ];
    final wide = !DashBreakpoints.isPhone(context);
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        if (!canEdit)
          SetupNote(t('servePick.readOnly'), key: const ValueKey('wsv-ro')),
        DashCard(
          key: const ValueKey('wsv-card'),
          padding: EdgeInsets.all(wide ? Space.card : Space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.lg,
            children: [
              DashRadioGroup<ServePick>(
                key: const ValueKey('wsv-choice'),
                label: t('servePick.when'),
                value: choice,
                enabled: canEdit,
                options: [
                  for (final v in ServePick.values)
                    DashOption(
                      value: v,
                      label: servePickLabel(t, v),
                      hint: servePickHintText(t, v),
                    ),
                ],
                onChanged: (v) => setState(() => _choice = v),
              ),
              if (canEdit)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: DashButton(
                    key: const ValueKey('wsv-save'),
                    label: t('common.save'),
                    loading: _saving,
                    onPressed: _dirty && orgId != null
                        ? () => _save(orgId)
                        : null,
                  ),
                ),
            ],
          ),
        ),
        if (overrides.isNotEmpty)
          Column(
            key: const ValueKey('wsv-overrides'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.sm,
            children: [
              Semantics(
                header: true,
                child: Text(
                  t('servePick.overrides'),
                  style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                ),
              ),
              DashCard(
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, b) in overrides.indexed) ...[
                      if (i > 0)
                        Divider(height: 1, thickness: 1, color: c.hairline),
                      Padding(
                        key: ValueKey('wsv-override-${b.id}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: Space.lg,
                          vertical: Space.md,
                        ),
                        child: Row(
                          spacing: Space.md,
                          children: [
                            Expanded(
                              child: MadarClippedText(
                                b.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: DashType.bodyMedium.copyWith(
                                  color: c.textPrimary,
                                ),
                              ),
                            ),
                            Text(
                              servePickLabel(t, b.servePick!),
                              style: DashType.body.copyWith(
                                color: c.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: DashButton(
                  key: const ValueKey('wsv-to-branches'),
                  label: t('servePick.overridesHint'),
                  variant: DashButtonVariant.link,
                  size: DashButtonSize.compact,
                  to: '/branches',
                  onPressed: () => context.go('/branches'),
                ),
              ),
            ],
          ),
        // D7: the org-wide "charge channel prices online" switch.
        ChannelPricesCard(
          orgId: orgId,
          saved: org.chargeChannelPrices == true,
          canEdit: canEdit,
        ),
      ],
    );
  }
}
