/// The programme's rules for the top bar's branch, as one form: load, check,
/// save, and (a branch with rules of its own) go back to following the
/// business (the web's `use-settings-form.ts`). Programme and Automations
/// each show part of it; a save always sends the whole settings object.
library;

import 'package:dashboard_api/dashboard_api.dart' show LoyaltySettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fields.dart';
import 'rewards_data.dart';

mixin ProgrammeRules<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  /// The top bar's branch; null = the business.
  String? get branchId;

  LoyaltySettings? _from;
  ProgramValues? _seed;
  ProgramValues? _values;
  bool _tried = false;
  bool following = false;

  LoyaltySettings get saved => _from!;
  ProgramValues get values => _values!;
  bool get rulesDirty => _values != _seed;

  /// Seeds the form from [s]; a refresh re-seeds it until the person has
  /// edited it.
  void syncRules(LoyaltySettings s) {
    if (identical(s, _from)) return;
    if (_values == null || !rulesDirty) _seed = _values = programFromWire(s);
    _from = s;
  }

  void setRule(String key, Object value) =>
      setState(() => _values = _values!.set(key, value));

  void discardRules() => setState(() {
    _values = _seed;
    _tried = false;
  });

  /// What is wrong with what is on screen; a value left in a hidden field
  /// never counts.
  Map<String, String> get _errors =>
      _tried ? validateProgram(programVisibleValues(values, saved)) : const {};

  /// Shows what needs fixing; true when nothing does.
  bool checkRules() {
    setState(() => _tried = true);
    return _errors.isEmpty;
  }

  /// Sends the rules as they are on screen. Throws what the server said.
  Future<void> putRules(String orgId) async {
    final sent = values;
    await ref
        .read(apiProvider)
        .loyalty
        .putLoyaltySettings(
          body: programToWire(
            programVisibleValues(sent, saved),
            orgId: orgId,
            branchId: branchId,
            saved: saved,
          ),
        );
    if (!mounted) return;
    // What is on screen is what was saved; the refetch re-seeds it with the
    // server's own copy.
    setState(() {
      _seed = sent;
      _tried = false;
    });
  }

  /// Asks, then drops the branch's own rules.
  Future<void> followBusiness() async {
    final t = ref.read(tProvider);
    final branch = branchId;
    if (branch == null) return;
    final ok = await dashConfirm(
      context,
      title: t('loyalty.revertTitle'),
      text: t('loyalty.revertBody'),
      verb: t('loyalty.revert'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final api = ref.read(apiProvider).loyalty;
    final bus = ref.read(realtimeBusProvider);
    setState(() => following = true);
    try {
      await api.deleteLoyaltySettings(branchId: branch);
      bus.invalidate(const [LoyaltyPaths.settings]);
      if (!mounted) return;
      // The business's programme replaces the branch's: the form follows.
      setState(() => _seed = _values = _from = null);
      DashToast.success(context, t('loyalty.reverted'));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => following = false);
    }
  }

  // ── its rows ──

  Widget textRow(
    String key,
    String label, {
    String? hint,
    String? placeholder,
    bool rtl = false,
    bool number = false,
    bool enabled = true,
    bool labelShown = true,
  }) {
    final error = _errors[key];
    return LoyaltyField(
      key: ValueKey('loyalty-field-$key'),
      label: label,
      labelShown: labelShown,
      value: values.text(key),
      onChanged: (s) => setRule(key, s),
      hint: hint,
      placeholder: placeholder,
      error: error == null ? null : ref.watch(tProvider)(error),
      rtl: rtl,
      mono: number,
      number: number,
      enabled: enabled,
    );
  }

  Widget toggleRow(
    String key,
    String label, {
    String? hint,
    bool subdued = false,
    bool enabled = true,
  }) => LoyaltyToggle(
    key: ValueKey('loyalty-toggle-$key'),
    label: label,
    hint: hint,
    subdued: subdued,
    value: values.flag(key),
    onChanged: enabled ? (v) => setRule(key, v) : null,
  );
}

/// Whom a change on this page reaches, in one sentence.
class ScopeNote extends ConsumerWidget {
  const ScopeNote({
    required this.branchName,
    required this.inherited,
    this.onFollow,
    this.busy = false,
    super.key,
  });

  /// Null: no branch picked.
  final String? branchName;
  final bool inherited;

  /// Offered when the branch has rules of its own and the person may change
  /// them.
  final VoidCallback? onFollow;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final name = branchName;
    return Container(
      key: const ValueKey('rewards-scope-note'),
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        color: c.muted.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Space.md,
        runSpacing: Space.sm,
        children: [
          Text(
            name == null
                ? t('rewards.scope.all')
                : t(
                    inherited ? 'rewards.scope.follows' : 'rewards.scope.own',
                    args: {'branch': name},
                  ),
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
          if (name != null && !inherited && onFollow != null)
            DashButton(
              key: const ValueKey('loyalty-revert'),
              label: t('loyalty.revert'),
              icon: 'rotate-ccw',
              variant: DashButtonVariant.outline,
              size: DashButtonSize.compact,
              loading: busy,
              onPressed: onFollow,
            ),
        ],
      ),
    );
  }
}

/// On one part, with a branch picked: whether it is that branch's own or the
/// business's. Nothing to say with none picked.
class ScopePill extends ConsumerWidget {
  const ScopePill({required this.branchName, required this.own, super.key});

  final String? branchName;
  final bool own;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = branchName;
    if (name == null) return const SizedBox.shrink();
    final t = ref.watch(tProvider);
    return DashStatusPill(
      small: true,
      label: own
          ? t('rewards.scope.only', args: {'branch': name})
          : t('rewards.scope.following'),
    );
  }
}

/// The top bar's branch by name (null: none picked).
final scopedBranchNameProvider = Provider<String?>((ref) {
  final id = ref.watch(scopeProvider.select((s) => s.branchId));
  if (id == null) return null;
  return ref
          .watch(branchesProvider)
          .value
          ?.where((b) => b.id == id)
          .firstOrNull
          ?.name ??
      '…';
});

/// A form while its settings load, or could not.
class RewardsFormLoading extends StatelessWidget {
  const RewardsFormLoading({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.lg,
    children: [DashSkeleton(height: 112), DashSkeleton(height: 256)],
  );
}
