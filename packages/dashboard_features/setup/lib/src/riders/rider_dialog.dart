/// Add a rider by name and number, or change one and what is special to them
/// (web `features/riders/rider-dialog.tsx`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Branch, RiderCreate, RiderRow, RiderRulesInput, RiderUpdate;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'riders_data.dart';
import 'rules_fields.dart';

/// The dialog's values.
class RiderForm {
  const RiderForm({
    this.name = '',
    this.phone = '',
    this.branchIds = const {},
    this.active = true,
    this.rules = const RulesDraft(),
    this.madeId,
    this.busy = false,
  });

  final String name;
  final String phone;
  final Set<String> branchIds;
  final bool active;
  final RulesDraft rules;

  /// Added already, but its own rules were refused: saving again changes
  /// that rider rather than adding a second one.
  final String? madeId;
  final bool busy;

  RiderForm copyWith({
    String? name,
    String? phone,
    Set<String>? branchIds,
    bool? active,
    RulesDraft? rules,
    String? madeId,
    bool? busy,
  }) => RiderForm(
    name: name ?? this.name,
    phone: phone ?? this.phone,
    branchIds: branchIds ?? this.branchIds,
    active: active ?? this.active,
    rules: rules ?? this.rules,
    madeId: madeId ?? this.madeId,
    busy: busy ?? this.busy,
  );
}

typedef _Key = ({String id, RiderRow? rider, String? onlyBranch});

final _formProvider = NotifierProvider.autoDispose
    .family<RidersCell<RiderForm>, RiderForm, _Key>(
      (k) => RidersCell(() {
        final r = k.rider;
        return RiderForm(
          name: r?.name ?? '',
          branchIds: {...?r?.branchIds, ?(r == null ? k.onlyBranch : null)},
          active: r?.isActive ?? true,
          rules: RulesDraft.of(r?.rules),
        );
      }),
    );

Future<void> showRiderDialog(
  BuildContext context, {
  required RiderRow? rider,
  required List<Branch> branches,
}) => showDashDialog<void>(
  context,
  builder: (_) => RiderDialog(rider: rider, branches: branches),
);

class RiderDialog extends ConsumerWidget {
  const RiderDialog({required this.rider, required this.branches, super.key});

  final RiderRow? rider;
  final List<Branch> branches;

  _Key get _key => (
    id: rider?.id ?? 'new',
    rider: rider,
    onlyBranch: branches.length == 1 ? branches.first.id : null,
  );

  bool _ready(RiderForm f) =>
      f.name.trim().isNotEmpty &&
      f.branchIds.isNotEmpty &&
      f.rules.valid &&
      (rider != null || dashCanonicalPhone(f.phone) != null);

  Future<void> _save(BuildContext context, WidgetRef ref) async {
    final cell = ref.read(_formProvider(_key).notifier);
    final f = ref.read(_formProvider(_key));
    if (f.busy || !_ready(f)) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).riders;
    final bus = ref.read(realtimeBusProvider);
    cell.set(f.copyWith(busy: true));
    var id = rider?.id ?? f.madeId;
    try {
      if (id != null) {
        await api.updateRider(
          id: id,
          body: RiderUpdate(
            name: f.name.trim(),
            branchIds: [...f.branchIds],
            isActive: f.active,
          ),
        );
      } else {
        final made = await api.createRider(
          body: RiderCreate(
            name: f.name.trim(),
            phone: dashCanonicalPhone(f.phone)!,
            branchIds: [...f.branchIds],
          ),
        );
        id = made.id;
      }
      if (f.rules != RulesDraft.of(rider?.rules)) {
        await api.putRiderRules(
          body: RiderRulesInput(riderId: id, rules: f.rules.toRules()),
        );
      }
    } on Object catch (e) {
      invalidateRiders(bus);
      if (!context.mounted) return;
      cell.set(f.copyWith(madeId: id, busy: false));
      DashToast.error(context, errorMessage(e, t));
      return;
    }
    invalidateRiders(bus);
    if (!context.mounted) return;
    DashToast.success(
      context,
      t(rider == null ? 'riders.added' : 'riders.saved'),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final f = ref.watch(_formProvider(_key));
    final cell = ref.read(_formProvider(_key).notifier);
    final r = rider;
    return DashSurface(
      title: t(r == null ? 'riders.addTitle' : 'riders.editTitle'),
      description: r == null
          ? t('riders.addHint')
          : dashFormatPhoneDisplay(r.phone),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          DashTextField(
            key: const ValueKey('rid-name'),
            label: t('riders.name'),
            value: f.name,
            maxLength: 120,
            onChanged: (v) => cell.set(f.copyWith(name: v)),
          ),
          if (r == null)
            DashTextField(
              key: const ValueKey('rid-phone'),
              label: t('riders.phone'),
              value: f.phone,
              mono: true,
              enabled: f.madeId == null,
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              onChanged: (v) => cell.set(f.copyWith(phone: v)),
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t('riders.branches'),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              for (final b in branches)
                DashCheckboxField(
                  key: ValueKey('rid-branch-${b.id}'),
                  label: b.name,
                  value: f.branchIds.contains(b.id),
                  onChanged: (on) => cell.set(
                    f.copyWith(
                      branchIds: on
                          ? {...f.branchIds, b.id}
                          : ({...f.branchIds}..remove(b.id)),
                    ),
                  ),
                ),
            ],
          ),
          RulesFields(
            level: RulesLevel.rider,
            value: f.rules,
            onChanged: (v) => cell.set(f.copyWith(rules: v)),
          ),
          if (r != null)
            Row(
              spacing: Space.md,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: DashMetrics.hair,
                    children: [
                      Text(
                        t('riders.active'),
                        style: DashType.bodyMedium.copyWith(
                          color: c.textPrimary,
                        ),
                      ),
                      Text(
                        t('riders.activeHint'),
                        style: DashType.small.copyWith(color: c.textSecondary),
                      ),
                    ],
                  ),
                ),
                DashSwitch(
                  key: const ValueKey('rid-active'),
                  value: f.active,
                  semanticLabel: t('riders.active'),
                  onChanged: (v) => cell.set(f.copyWith(active: v)),
                ),
              ],
            ),
        ],
      ),
      actions: [
        DashButton(
          key: const ValueKey('rid-cancel'),
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        DashButton(
          key: const ValueKey('rid-save'),
          label: t(r == null ? 'riders.add' : 'common.save'),
          loading: f.busy,
          onPressed: _ready(f) ? () => _save(context, ref) : null,
        ),
      ],
    );
  }
}
