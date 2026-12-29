/// Payment methods › By branch (web `availability-tab.tsx`): what one branch
/// may take, then each teller and device inside it; a charge offers the
/// intersection. One form with one Save, for the top bar's branch.
///
/// The tellers and devices reads each have their own skeleton and failure with
/// Retry (SET-PAY-039), so a slow or failed read never says there is nobody.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show AllowList, Device, OrgPaymentMethod, PaymentMethodAvailability;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'allow_list_editor.dart';
import 'pm_data.dart';

/// The skeleton cards' height (`h-28`).
const double _skeletonHeight = Space.xxl * 3 + Space.lg;

class AvailabilityTab extends ConsumerWidget {
  const AvailabilityTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    return branchId == null
        ? DashPickBranch(
            key: const ValueKey('pm-pick-branch'),
            title: t('paymentMethods.availability.pickBranch'),
            hint: t('paymentMethods.availability.pickBranchHint'),
          )
        // Another branch is another form: nothing typed for one may be saved
        // on the other.
        : _BranchForm(key: ValueKey(branchId), branchId: branchId);
  }
}

/// Whose list a draft is.
typedef _Owner = ({PmOwner owner, String id});

class _BranchForm extends ConsumerStatefulWidget {
  const _BranchForm({required this.branchId, super.key});

  final String branchId;

  @override
  ConsumerState<_BranchForm> createState() => _BranchFormState();
}

class _BranchFormState extends ConsumerState<_BranchForm> {
  Map<_Owner, AllowList> _drafts = const {};
  bool _busy = false;

  /// Save was pressed with a restriction that allows nothing.
  bool _refused = false;

  void _discard() => setState(() {
    _drafts = const {};
    _refused = false;
  });

  /// One Save, one request per changed list, the branch's first (the others
  /// narrow it). What a refusal stops stays to be saved.
  Future<void> _save(Map<_Owner, AllowList> changed) async {
    if (changed.values.any(isEmptyList)) {
      setState(() => _refused = true);
      return;
    }
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).paymentMethods;
    final bus = ref.read(realtimeBusProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _busy = true);
    Object? failure;
    try {
      for (final scope in PmOwner.values) {
        for (final MapEntry(:key, :value) in changed.entries) {
          if (key.owner != scope) continue;
          final body = wireList(value);
          await switch (scope) {
            PmOwner.branches => api.putBranchAvailability(
              branchId: key.id,
              body: body,
            ),
            PmOwner.users => api.putUserAvailability(
              userId: key.id,
              body: body,
            ),
            PmOwner.devices => api.putDeviceAvailability(
              deviceId: key.id,
              body: body,
            ),
          };
        }
      }
    } on Object catch (e) {
      failure = e;
    }
    invalidatePaymentMethods(bus);
    await container
        .read(pmAvailabilityProvider(widget.branchId).future)
        .then((_) {}, onError: (_) {});
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (failure == null) {
        // A list changed while the save ran stays, still to be saved.
        _drafts = {
          for (final MapEntry(:key, :value) in _drafts.entries)
            if (!identical(value, changed[key])) key: value,
        };
        _refused = false;
      }
    });
    if (failure == null) {
      DashToast.success(context, t('common.saved'));
    } else {
      DashToast.error(context, errorMessage(failure, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final lang = ref.watch(localeProvider);
    final orgId = ref.watch(orgIdProvider);
    final branchId = widget.branchId;
    final methodsQ = ref.watch(paymentMethodsProvider);
    final usersQ = orgId == null ? null : ref.watch(pmUsersProvider(orgId));
    final availability = ref.watch(pmAvailabilityProvider(branchId));
    final devicesQ = ref.watch(pmDevicesProvider(branchId));

    if (availability.awaitingFirst || methodsQ.awaitingFirst) {
      return Column(
        key: const ValueKey('pm-availability-loading'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          for (var i = 0; i < 3; i++)
            const DashSkeleton(height: _skeletonHeight, radius: Radii.card),
        ],
      );
    }
    // Never during Riverpod's automatic retries; kept while Retry runs.
    final error = availability.hasError && !availability.retrying
        ? availability.error
        : methodsQ.hasError && !methodsQ.retrying
        ? methodsQ.error
        : null;
    if (error != null) {
      return DashErrorState(
        key: const ValueKey('pm-availability-error'),
        title: t('paymentMethods.availability.loadError'),
        message: errorMessage(error, t),
        retrying: availability.isLoading || methodsQ.isLoading,
        onRetry: () {
          ref.invalidate(pmAvailabilityProvider(branchId));
          ref.invalidate(paymentMethodsProvider);
        },
      );
    }

    final PaymentMethodAvailability? av = availability.value;
    final all = [
      for (final OrgPaymentMethod m
          in methodsQ.value ?? const <OrgPaymentMethod>[])
        if (m.isActive) (id: m.id, name: labelOf(m, lang)),
    ];
    AllowList saved(_Owner o) => allowListFor(av, o.owner, o.id);
    AllowList listOf(_Owner o) => _drafts[o] ?? saved(o);
    final changed = {
      for (final MapEntry(:key, :value) in _drafts.entries)
        if (!sameList(value, saved(key))) key: value,
    };
    Widget editor(
      String key,
      _Owner owner, {
      required String title,
      required List<PmChoice> methods,
      bool mono = false,
    }) => AllowListEditor(
      key: ValueKey(key),
      title: title,
      mono: mono,
      methods: methods,
      value: listOf(owner),
      showEmpty: _refused,
      onChange: (v) => setState(() => _drafts = {..._drafts, owner: v}),
    );
    final branchList = listOf((owner: PmOwner.branches, id: branchId));
    // Tellers and devices narrow the branch's set, never widen it.
    final branchMethods = branchList.restricted
        ? [
            for (final m in all)
              if (branchList.paymentMethodIds.contains(m.id)) m,
          ]
        : all;
    final tellers = availabilityTellers(usersQ?.value ?? const [], branchId);
    final devices = [
      for (final Device d in devicesQ.value ?? const <Device>[])
        if (d.retiredAt == null) d,
    ];
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.lg;

    Widget grid(List<Widget> editors) =>
        _Editors(columns: wide ? 2 : 1, children: editors);

    return Column(
      key: const ValueKey('pm-availability'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xxl,
      children: [
        _Section(
          header: DashSectionHeader(
            icon: 'store',
            title: t('paymentMethods.availability.branch'),
            description: t('paymentMethods.availability.branchHint'),
          ),
          child: editor(
            'allow-list-branch',
            (owner: PmOwner.branches, id: branchId),
            title: t('paymentMethods.availability.branch'),
            methods: all,
          ),
        ),
        _Section(
          header: DashSectionHeader(
            icon: 'users',
            title: t('paymentMethods.availability.tellers'),
            count: usersQ?.hasValue == true ? tellers.length : null,
            description: t('paymentMethods.availability.tellersHint'),
          ),
          child:
              _peopleRead(
                'tellers',
                usersQ,
                () => ref.invalidate(pmUsersProvider(orgId!)),
              ) ??
              (tellers.isEmpty
                  ? DashEmptyState(
                      key: const ValueKey('pm-no-tellers'),
                      icon: 'users',
                      title: t('paymentMethods.availability.noTellers'),
                    )
                  : grid([
                      for (final u in tellers)
                        editor(
                          'allow-list-user-${u.id}',
                          (owner: PmOwner.users, id: u.id),
                          title: u.name,
                          methods: branchMethods,
                        ),
                    ])),
        ),
        _Section(
          header: DashSectionHeader(
            icon: 'tablet',
            title: t('paymentMethods.availability.devices'),
            count: devicesQ.hasValue ? devices.length : null,
            description: t('paymentMethods.availability.devicesHint'),
          ),
          child:
              _peopleRead(
                'devices',
                devicesQ,
                () => ref.invalidate(pmDevicesProvider(branchId)),
              ) ??
              (devices.isEmpty
                  ? DashEmptyState(
                      key: const ValueKey('pm-no-devices'),
                      icon: 'tablet',
                      title: t('paymentMethods.availability.noDevices'),
                    )
                  : grid([
                      for (final d in devices)
                        editor(
                          'allow-list-device-${d.id}',
                          (owner: PmOwner.devices, id: d.id),
                          title: (d.label ?? '').isEmpty
                              ? d.code
                              : '${d.code} · ${d.label}',
                          mono: true,
                          methods: branchMethods,
                        ),
                    ])),
        ),
        DashSaveBar(
          dirty: changed.isNotEmpty,
          busy: _busy,
          onSave: () => _save(changed),
          onDiscard: _discard,
          error: _refused && changed.values.any(isEmptyList)
              ? t('paymentMethods.availability.emptyList')
              : null,
        ),
      ],
    );
  }

  /// A secondary read's own state (SET-PAY-039): a skeleton while it loads,
  /// the failure with a Retry for this read only, else null (the content). A
  /// failed refetch keeps what is on screen.
  Widget? _peopleRead(String name, AsyncValue<Object?>? q, VoidCallback retry) {
    if (q == null) return null;
    if (q.awaitingFirst) {
      return DashSkeleton(
        key: ValueKey('pm-$name-loading'),
        height: _skeletonHeight,
        radius: Radii.card,
      );
    }
    if (!q.failedFirst) return null;
    return DashErrorState(
      key: ValueKey('pm-$name-error'),
      message: errorMessage(q.error, ref.read(tProvider)),
      retrying: q.isLoading,
      onRetry: retry,
    );
  }
}

/// A section: its header, then its body (`space-y-3`).
class _Section extends StatelessWidget {
  const _Section({required this.header, required this.child});

  final Widget header;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.md,
    children: [header, child],
  );
}

/// The editors, [columns] a row.
class _Editors extends StatelessWidget {
  const _Editors({required this.columns, required this.children});

  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.md,
    children: [
      for (var i = 0; i < children.length; i += columns)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.md,
          children: [
            for (var j = i; j < i + columns; j++)
              Expanded(
                child: j < children.length
                    ? children[j]
                    : const SizedBox.shrink(),
              ),
          ],
        ),
    ],
  );
}
