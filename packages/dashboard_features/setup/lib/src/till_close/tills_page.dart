/// `/settings/tills` Tills (Release D, S13 "Till report after close"): what a
/// till shows the moment the teller closes it. `show` is today's behaviour
/// (the Z report and Print); `hide` shows "Till closed" and the teller's own
/// count only. The business sets the rule here, a branch can set its own in
/// its branch builder, and a person on their card in Users: the person wins
/// over the branch, the branch over the business.
///
/// Built like Printing (`../printing/printing_page.dart`): it refuses in
/// place without `org.settings.read`; without `org.settings.edit` it says so,
/// the choice is disabled and there is no Save. Saving is `PATCH /orgs/{id}`
/// with `till_close_report` alone, then the org is read again.
///
/// Under the choice a read-only summary says what each level ends up doing:
/// the business, every branch (own setting or following) and the people who
/// HAVE their own setting (people who follow are not listed: the users list
/// carries no branch assignments, decision 5).
///
/// The rule is read from the JSON of the org, the branches and the people and
/// written through a one-key patch, so this page does not depend on how the
/// generated types name the field; a server that predates it sends none and
/// every level reads as `show`.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show BranchKind, UpdateOrgRequest, UserPublic;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/scope.dart';
import '../shared/setup_note.dart';
import 'till_close_data.dart';

/// The two values the server knows.
const String tillCloseShow = 'show';
const String tillCloseHide = 'hide';

const List<String> tillCloseRules = [tillCloseShow, tillCloseHide];

/// A wire value as `show` / `hide`; anything else (a server that predates the
/// field, a value this build does not know) is null.
String? tillCloseRule(Object? v) =>
    v == tillCloseShow || v == tillCloseHide ? v as String : null;

/// A rule's name in the sentence "Follow the business: show".
String tillCloseRuleWord(Translator t, String rule) =>
    t(rule == tillCloseHide ? 'tillClose.ruleHide' : 'tillClose.ruleShow');

/// What the till does under [rule], as a sentence ("the till shows ...").
String tillCloseSentence(Translator t, String rule) => t(
  rule == tillCloseHide ? 'tillClose.sentenceHide' : 'tillClose.sentenceShow',
);

/// What the till shows after closing, for the summary's last column.
String tillCloseOutcome(Translator t, String rule) =>
    t(rule == tillCloseHide ? 'tillClose.outcomeHide' : 'tillClose.outcomeShow');

/// The web's `prefetchRoute('/settings/tills')`: the org, its branches and
/// its people, for whoever may read the org's settings.
void prefetchTills(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId == null) return;
  final authz = warm.read(authzProvider);
  if (!authz.ready || !authz.can(Cap.orgSettingsRead)) return;
  // Everything the pane reads on open: the org's rule, its branches and the
  // people with their own rule (the web's `/settings/tills` warms the same).
  warm(currentOrgProvider);
  warm(branchesProvider);
  warm(tillUsersProvider(orgId));
}

/// The PATCH body: `till_close_report` alone.
class _TillClosePatch extends UpdateOrgRequest {
  const _TillClosePatch(this.rule);

  final String rule;

  @override
  Map<String, Object?> toJson() => {'till_close_report': rule};
}

class TillsPage extends ConsumerWidget {
  const TillsPage({super.key});

  static const String path = '/settings/tills';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final title = t('tillClose.nav');
    if (authz.ready && !authz.can(Cap.orgSettingsRead)) {
      return SetupRefusalPane(
        key: const ValueKey('tills-restricted'),
        title: title,
        stateTitle: t('common.restrictedTitle'),
        message: t('servePick.noAccess'),
      );
    }
    if (!authz.ready && authz.error != null) return const AuthzLoadError();
    return DashPageScaffold(
      title: title,
      subtitle: t('tillClose.navDesc'),
      width: DashPageWidth.reading,
      body: const TillsForm(),
    );
  }
}

/// The skeleton's heights.
const double _skeletonTop = Space.xxl * 2;
const double _skeletonBottom = Space.xxl * 5;

class TillsForm extends ConsumerStatefulWidget {
  const TillsForm({super.key});

  @override
  ConsumerState<TillsForm> createState() => _TillsFormState();
}

class _TillsFormState extends ConsumerState<TillsForm> {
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
      await api.updateOrg(id: orgId, body: _TillClosePatch(choice));
    } on Object catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        DashToast.error(context, errorMessage(e, t));
      }
      return;
    }
    container
      ..invalidate(currentOrgProvider)
      // Every branch without its own setting follows the new rule.
      ..invalidate(branchesProvider);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = choice;
    });
    DashToast.success(context, t('tillClose.saved'));
  }

  Widget _skeleton(Translator t) => Semantics(
    key: const ValueKey('tills-loading'),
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
        key: const ValueKey('tills-failed'),
        title: t('servePick.loadError'),
        message: q.hasError ? errorMessage(q.error, t) : null,
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(currentOrgProvider),
      );
    }
    // An org read from an older server carries no rule: show, as today.
    _follow(tillCloseRule(org.toJson()['till_close_report']) ?? tillCloseShow);
    final saved = _saved!;
    final choice = _choice!;
    final canEdit = authz.can(Cap.orgSettingsEdit);
    final wide = !DashBreakpoints.isPhone(context);
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        if (!canEdit)
          SetupNote(
            t('tillClose.readOnly'),
            key: const ValueKey('tills-ro'),
          ),
        DashCard(
          key: const ValueKey('tills-card'),
          padding: EdgeInsets.all(wide ? Space.card : Space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.lg,
            children: [
              Text(
                t('tillClose.paneDesc'),
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
              DashRadioGroup<String>(
                key: const ValueKey('tills-choice'),
                label: t('tillClose.title'),
                value: choice,
                enabled: canEdit,
                options: [
                  DashOption(value: tillCloseShow, label: t('tillClose.show')),
                  DashOption(value: tillCloseHide, label: t('tillClose.hide')),
                ],
                onChanged: (v) => setState(() => _choice = v),
              ),
              Text(
                t('tillClose.versionNote'),
                key: const ValueKey('tills-version'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
              if (canEdit)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: DashButton(
                    key: const ValueKey('tills-save'),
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
        _Summary(orgRule: saved, orgId: orgId, wide: wide),
      ],
    );
  }
}

/// One line of the summary: who, what they are set to, what the till does.
class _Row extends StatelessWidget {
  const _Row({
    required this.who,
    required this.setting,
    required this.outcome,
    this.strong = false,
    super.key,
  });

  final String who;
  final String setting;
  final String outcome;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final style = (strong ? DashType.bodyMedium : DashType.body).copyWith(
      color: c.textPrimary,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Wrap(
        spacing: Space.md,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(width: 200, child: Text(who, style: style)),
          SizedBox(
            width: 190,
            child: Text(
              setting,
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
          ),
          Text(
            outcome,
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _Summary extends ConsumerWidget {
  const _Summary({
    required this.orgRule,
    required this.orgId,
    required this.wide,
  });

  final String orgRule;
  final String? orgId;
  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final branches = [
      // Selling branches only: a warehouse or a factory (Release D, its own
      // kind) has no till.
      ...?ref
          .watch(branchesProvider)
          .value
          ?.where((b) => b.kind == BranchKind.branch),
    ];
    final people = orgId == null ? null : ref.watch(tillUsersProvider(orgId!));
    // People with their own setting; a failed read (no `staff.users.read`)
    // leaves the section out rather than claiming nobody has one.
    final own = <(String, String)>[
      for (final u in people?.value ?? const <UserPublic>[])
        if (tillCloseRule(u.toJson()['till_close_report']) case final r?)
          (u.name, r),
    ];
    Widget heading(String s) => Padding(
      padding: const EdgeInsets.only(top: Space.sm),
      child: Text(
        s,
        style: DashType.bodyMedium.copyWith(color: c.textSecondary),
      ),
    );
    return DashCard(
      key: const ValueKey('tills-summary'),
      padding: EdgeInsets.all(wide ? Space.card : Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Row(
            key: const ValueKey('tills-row-business'),
            who: t('tillClose.businessRow'),
            setting: t('tillClose.allBranches'),
            outcome: tillCloseOutcome(t, orgRule),
            strong: true,
          ),
          if (branches.isNotEmpty) heading(t('tillClose.branches')),
          for (final b in branches)
            () {
              final j = b.toJson();
              final mine = tillCloseRule(j['till_close_report']);
              final effective =
                  mine ??
                  tillCloseRule(j['till_close_report_effective']) ??
                  orgRule;
              return _Row(
                key: ValueKey('tills-row-branch-${b.id}'),
                who: b.name,
                setting: mine != null
                    ? t(
                        mine == tillCloseHide
                            ? 'tillClose.hide'
                            : 'tillClose.show',
                      )
                    : t(
                        'tillClose.followBusiness',
                        args: {'rule': tillCloseRuleWord(t, orgRule)},
                      ),
                outcome: tillCloseOutcome(t, effective),
              );
            }(),
          if (!(people?.hasError ?? false)) ...[
            heading(t('tillClose.tellers')),
            if (people?.hasValue ?? false) ...[
              if (own.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Space.xs),
                  child: Text(
                    t('tillClose.noTellers'),
                    key: const ValueKey('tills-no-tellers'),
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
                ),
              for (final (name, rule) in own)
                _Row(
                  key: ValueKey('tills-row-user-$name'),
                  who: name,
                  setting: t(
                    rule == tillCloseHide ? 'tillClose.hide' : 'tillClose.show',
                  ),
                  outcome: tillCloseOutcome(t, rule),
                ),
            ],
          ],
        ],
      ),
    );
  }
}
