/// `/settings/printing` Printing (owner 2026-12-18, kitchen auto-print): the
/// business's rule for when the till prints kitchen chits: automatically
/// after the receipt, or only when the Kitchen button is tapped. A branch
/// can set its own in its branch builder and each till in its own settings
/// (said under the choice).
///
/// Rendered inside the settings shell (`routes.dart`) and built like
/// "Who's serving": it refuses in place without `org.settings.read`; without
/// `org.settings.edit` it says so, the choices are disabled and there is no
/// Save. Saving is `PATCH /orgs/{id}` with `kitchen_chit_print` alone, then
/// the org is read again.
///
/// The rule is read from the org's JSON and written through a one-key patch
/// (`_KitchenChitPatch`), so this page does not depend on how the generated
/// `Org` / `UpdateOrgRequest` type the field. A server that predates it
/// sends none: the page shows `auto_after_receipt` (the rule every existing
/// shop starts with).
library;

import 'package:dashboard_api/dashboard_api.dart' show UpdateOrgRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/scope.dart';
import '../shared/setup_note.dart';

/// The two rules the server knows.
const String kitchenChitAuto = 'auto_after_receipt';
const String kitchenChitOnTap = 'on_tap';

const List<String> kitchenChitRules = [kitchenChitAuto, kitchenChitOnTap];

/// The web's `prefetchRoute('/settings/printing')`: the org, for whoever may
/// read the org's settings.
void prefetchPrinting(DashPrefetcher warm, Scope s) {
  if (s.orgId == null) return;
  final authz = warm.read(authzProvider);
  if (!authz.ready || !authz.can(Cap.orgSettingsRead)) return;
  warm(currentOrgProvider);
}

/// A rule's name.
String kitchenChitLabel(Translator t, String rule) =>
    t(rule == kitchenChitOnTap ? 'printing.onTap' : 'printing.auto');

/// The PATCH body: `kitchen_chit_print` alone.
class _KitchenChitPatch extends UpdateOrgRequest {
  const _KitchenChitPatch(this.rule);

  final String rule;

  @override
  Map<String, Object?> toJson() => {'kitchen_chit_print': rule};
}

class PrintingPage extends ConsumerWidget {
  const PrintingPage({super.key});

  static const String path = '/settings/printing';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final title = t('settings.printing');
    if (authz.ready && !authz.can(Cap.orgSettingsRead)) {
      return SetupRefusalPane(
        key: const ValueKey('prt-restricted'),
        title: title,
        stateTitle: t('common.restrictedTitle'),
        message: t('servePick.noAccess'),
      );
    }
    if (!authz.ready && authz.error != null) return const AuthzLoadError();
    return DashPageScaffold(
      title: title,
      subtitle: t('settings.printingDesc'),
      width: DashPageWidth.reading,
      body: const PrintingForm(),
    );
  }
}

/// The skeleton's heights.
const double _skeletonTop = Space.xxl * 1.25;
const double _skeletonBottom = Space.xxl * 4;

class PrintingForm extends ConsumerStatefulWidget {
  const PrintingForm({super.key});

  @override
  ConsumerState<PrintingForm> createState() => _PrintingFormState();
}

class _PrintingFormState extends ConsumerState<PrintingForm> {
  /// The org's rule as last read; [_choice] is what is on screen. Until the
  /// person changes it, a refreshed answer refills both.
  String? _saved;
  String? _choice;
  bool _saving = false;

  bool get _dirty => _choice != _saved;

  void _follow(String saved) {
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
    // Read before the await: the pane may close mid-save, and the re-read
    // still runs.
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _saving = true);
    try {
      await api.updateOrg(id: orgId, body: _KitchenChitPatch(choice));
    } on Object catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        DashToast.error(context, errorMessage(e, t));
      }
      return;
    }
    container.invalidate(currentOrgProvider);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = choice;
    });
    DashToast.success(context, t('printing.saved'));
  }

  Widget _skeleton(Translator t) => Semantics(
    key: const ValueKey('prt-loading'),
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
        key: const ValueKey('prt-failed'),
        title: t('servePick.loadError'),
        message: q.hasError ? errorMessage(q.error, t) : null,
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(currentOrgProvider),
      );
    }
    // An org read from an older server carries no rule: automatic, as every
    // existing shop starts.
    final wire = org.toJson()['kitchen_chit_print'];
    _follow(wire == kitchenChitOnTap ? kitchenChitOnTap : kitchenChitAuto);
    final choice = _choice!;
    final canEdit = authz.can(Cap.orgSettingsEdit);
    final wide = !DashBreakpoints.isPhone(context);
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        if (!canEdit)
          SetupNote(t('printing.readOnly'), key: const ValueKey('prt-ro')),
        DashCard(
          key: const ValueKey('prt-card'),
          padding: EdgeInsets.all(wide ? Space.card : Space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.lg,
            children: [
              Text(
                t('printing.kitchenChitsHelp'),
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
              DashRadioGroup<String>(
                key: const ValueKey('prt-choice'),
                label: t('printing.kitchenChits'),
                value: choice,
                enabled: canEdit,
                options: [
                  for (final v in kitchenChitRules)
                    DashOption(value: v, label: kitchenChitLabel(t, v)),
                ],
                onChanged: (v) => setState(() => _choice = v),
              ),
              Text(
                t('printing.levelsNote'),
                key: const ValueKey('prt-levels'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
              if (canEdit)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: DashButton(
                    key: const ValueKey('prt-save'),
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
      ],
    );
  }
}
