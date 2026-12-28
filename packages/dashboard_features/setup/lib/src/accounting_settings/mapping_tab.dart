/// Settings › Accounting › Account mapping (web `mapping-tab.tsx`): which
/// account each posting role (and each payment method, branch, pay-out type…)
/// books to. Rows are grouped; the account list is filtered to the kinds the
/// row accepts. Unset = the default. All changed rows save in one request.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Account, MappingRow, PutAccountMapping, PutMappingRow, Role;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/ruled_list.dart';
import '../shared/rules_read.dart';
import 'accounting_settings_data.dart';
import 'accounting_settings_logic.dart';

/// The account select beside a row's name (the web's `18rem`).
const double _select = 288;

class MappingTab extends ConsumerStatefulWidget {
  const MappingTab({required this.orgId, this.focus, super.key});

  final String orgId;

  /// The row a "not posted" reason pointed at, by its [mappingKey]: scrolled
  /// into view and marked.
  final String? focus;

  @override
  ConsumerState<MappingTab> createState() => _MappingTabState();
}

class _MappingTabState extends ConsumerState<MappingTab> {
  /// [mappingKey] to the chosen account, `''` = back to the default.
  Map<String, String> _edits = const {};
  bool _busy = false;
  final _focused = GlobalKey();
  bool _landed = false;

  void _land() {
    if (_landed || widget.focus == null) return;
    _landed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _focused.currentContext;
      if (row == null || !row.mounted) return;
      Scrollable.ensureVisible(
        row,
        alignment: 0.5,
        duration: DashMotion.of(row, DashMotion.slow),
      );
    });
  }

  List<({String role, String ref, String? accountId})> _changed(
    List<MappingRow> rows,
  ) => changedMappings<MappingRow>(
    rows,
    roleOf: (r) => r.role.value,
    refOf: (r) => r.ref ?? '',
    accountIdOf: (r) => r.accountId,
    edits: _edits,
  );

  Future<void> _save(List<MappingRow> rows) {
    final sent = _edits;
    return saveRules(
      ref,
      busy: (v) => setState(() => _busy = v),
      send: (api) => api.accounting.putAccountMapping(
        orgId: widget.orgId,
        body: PutAccountMapping(
          rows: [
            for (final c in _changed(rows))
              PutMappingRow(
                role: Role.fromJson(c.role),
                ref: c.ref.isEmpty ? null : c.ref,
                accountId: c.accountId,
                explicitNulls: {if (c.accountId == null) 'account_id'},
              ),
          ],
        ),
      ),
      paths: accountingPaths,
      read: accountingMappingProvider(widget.orgId).future,
      // A pick made while it was out stays to be saved.
      saved: () => setState(() {
        if (identical(_edits, sent)) _edits = const {};
      }),
    );
  }

  @override
  Widget build(BuildContext context) => RulesRead<AccountMappingRead>(
    provider: accountingMappingProvider(widget.orgId),
    builder: (context, data) {
      _land();
      final t = ref.watch(tProvider);
      final c = context.madarColors;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xl,
        children: [
          Text(
            t('accounting.mapping.desc'),
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
          for (final g in groupMappingRows<MappingRow>(
            data.rows,
            (r) => r.role.value,
          ))
            DashFormSection(
              key: ValueKey('am-family-${g.family}'),
              title: t('accounting.mapping.groups.${g.family}'),
              children: [
                RuledList(
                  padding: EdgeInsets.zero,
                  children: [for (final r in g.rows) _row(t, r, data.accounts)],
                ),
              ],
            ),
          DashSaveBar(
            dirty: _changed(data.rows).isNotEmpty,
            busy: _busy,
            onSave: () => _save(data.rows),
            onDiscard: () => setState(() => _edits = const {}),
          ),
        ],
      );
    },
  );

  Widget _row(Translator t, MappingRow row, List<Account> accounts) {
    final c = context.madarColors;
    final role = row.role.value;
    final ref = row.ref ?? '';
    final key = mappingKey(role, ref);
    final focused = widget.focus == key;
    final value = mappingValue(row.accountId, _edits[key]);
    // The server words the name in the caller's language.
    String label(Account a) => '${a.code} · ${a.name}';
    // Inside an Arabic sentence it keeps its own order, code first. Its spaces
    // don't break, so the kit reads it as one part, not two ("a · b").
    final rtl = Directionality.of(context) == TextDirection.rtl;
    String within(Account a) => rtl
        ? MadarFormat.isolate(label(a).replaceAll(' · ', '\u00a0·\u00a0'))
        : label(a);
    final byId = {for (final a in accounts) a.id: a};
    final standard = byId[row.defaultAccountId];
    final roleName = t('accounting.roles.$role');
    final refName = refDisplay(
      role: role,
      ref: ref,
      refLabel: row.refLabel,
      exists: t.exists,
      t: (k, {args}) => t(k, args: args),
    );
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: Space.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              roleName,
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            if (ref.isNotEmpty)
              Text(
                refName,
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
            if (row.required_ && value.isEmpty && standard == null)
              DashStatusPill(
                key: ValueKey('am-required-$key'),
                label: t('accounting.mapping.required'),
                tone: DashTone.danger,
                small: true,
              ),
          ],
        ),
        if (value.isEmpty && standard != null)
          RuleNote(
            t(
              'accounting.mapping.defaultHint',
              args: {'account': within(standard)},
            ),
          ),
      ],
    );
    final select = DashSelect<String>(
      key: ValueKey('am-select-$key'),
      semanticLabel: '$roleName · $refName',
      searchable: true,
      searchPlaceholder: t('common.search'),
      value: value,
      options: [
        DashOption(
          value: '',
          label: standard == null
              ? t('accounting.mapping.notSet')
              : t(
                  'accounting.mapping.useDefault',
                  args: {'account': within(standard)},
                ),
        ),
        for (final a in allowedAccounts<Account>(
          accounts,
          allowed: [for (final s in row.allowed) s.value],
          subtypeOf: (a) => a.subtype.value,
          activeOf: (a) => a.isActive,
          idOf: (a) => a.id,
          keepId: value.isEmpty ? null : value,
        ))
          DashOption(value: a.id, label: label(a)),
      ],
      onChanged: (v) => setState(() => _edits = {..._edits, key: v}),
    );
    return Container(
      key: focused ? _focused : ValueKey('am-row-$key'),
      padding: const EdgeInsets.all(Space.md),
      color: focused ? DashTone.warning.wash(c) : null,
      child: DashBreakpoints.isPhone(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [name, select],
            )
          : Row(
              spacing: Space.md,
              children: [
                Expanded(child: name),
                SizedBox(width: _select, child: select),
              ],
            ),
    );
  }
}
